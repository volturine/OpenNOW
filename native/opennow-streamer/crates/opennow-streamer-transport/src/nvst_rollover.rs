//! Finds the SRTP rollover counter again after a long outage. RFC 3711 guesses it from the
//! highest authenticated index and is wrong once 32,768 or more packets are missed; every later
//! packet then fails authentication. Only a packet whose tag authenticates moves the counter.

use std::time::{Duration, Instant};

use super::{NvstDropReason, RtpHeader, RtpPacket, SrtpReceiver};

/// Ordinary loss, reordering and stray datagrams do not fail this often in a row.
const FAILURES_BEFORE_SEARCH: u32 = 16;
/// Counter values tried in turn. Together they reach 32,768 + 4 * 65,536 = 294,912 packets ahead,
/// 19.6 s at 15,000 packets/s. The engine gives up after 16 s without video (240,000 packets).
const CANDIDATES: u64 = 4;
/// Caps the extra work at 1,000 authentications per second, however many packets fail.
const ATTEMPT_INTERVAL: Duration = Duration::from_millis(1);
/// The nearest index the ordinary guess cannot reach.
const FIRST_UNREACHABLE: u64 = 32_768;

#[derive(Default)]
pub(super) struct RolloverSearch {
    pub(super) failures: u32,
    pub(super) attempts: u64,
    next_attempt: Option<Instant>,
}

impl RolloverSearch {
    pub(super) fn authenticated(&mut self) {
        self.failures = 0;
    }

    /// Counts a packet the ordinary guess rejected and, when due, tries one later counter value.
    pub(super) fn recover(
        &mut self,
        srtp: &mut SrtpReceiver,
        datagram: &[u8],
        reason: &NvstDropReason,
        stream_ssrc: Option<u32>,
        now: Instant,
    ) -> Option<RtpPacket> {
        let highest = srtp.replay.highest_index?;
        let header = RtpHeader::parse(datagram).ok()?;
        if stream_ssrc != Some(header.ssrc) {
            return None;
        }
        let wrong_guess = match reason {
            NvstDropReason::AuthenticationFailed => true,
            // Before the first rollover a guess can fall below zero. Any other replay rejection
            // authenticated, so the counter is right.
            NvstDropReason::ReplayRejected => srtp
                .replay
                .guess_packet_index(header.sequence_number)
                .is_err(),
            _ => false,
        };
        if !wrong_guess {
            return None;
        }
        self.failures = self.failures.saturating_add(1);
        if self.failures == FAILURES_BEFORE_SEARCH + 1 {
            opennow_streamer_protocol::log::log_async(
                "INFO",
                "nvst-video",
                &format!("SRTP rollover search started highest={highest}"),
            );
        }
        if self.failures <= FAILURES_BEFORE_SEARCH || self.next_attempt.is_some_and(|at| now < at) {
            return None;
        }
        self.next_attempt = Some(now + ATTEMPT_INTERVAL);
        let nearest = highest + FIRST_UNREACHABLE;
        let nearest = nearest + u64::from(header.sequence_number.wrapping_sub(nearest as u16));
        let index = nearest + (self.attempts % CANDIDATES) * 65_536;
        self.attempts = self.attempts.wrapping_add(1);
        let packet = srtp.unprotect_at(datagram, header, index).ok()?;
        *self = Self::default();
        opennow_streamer_protocol::log::log_async(
            "INFO",
            "nvst-video",
            &format!("SRTP rollover recovered previous={highest} current={index}"),
        );
        Some(packet)
    }
}
