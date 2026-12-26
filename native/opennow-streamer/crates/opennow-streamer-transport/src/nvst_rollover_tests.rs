use super::recovery_tests::reference_fec_block;
use super::*;

const SSRC: u32 = 0x1122_3344;

/// One complete single-packet keyframe at the sender's 48-bit packet index.
fn keyframe(crypto: &SrtpReceiver, index: u64, frame: u32) -> Vec<u8> {
    let packet = build_plaintext_rtp(
        index as u16,
        FLAG_SOF | FLAG_EOF | FLAG_CONTAINS_PIC_DATA,
        frame,
        &[0, 0, 0, 1, 0x65, 0x88],
    );
    protect_for_test(crypto, packet, (index >> 16) as u32)
}

/// A receiver whose highest authenticated index is `index`.
fn receiver_at(index: u64, now: Instant) -> (NvstVideoReceiver, SrtpReceiver) {
    let config = config();
    let crypto = test_srtp(&config);
    let mut receiver = NvstVideoReceiver::new(config);
    receiver.bound_ssrc = Some(SSRC);
    receiver.srtp.replay.commit(index);
    let _ = receiver.process_datagram(peer(), &keyframe(&crypto, index + 1, 1), now);
    assert_eq!(receiver.srtp.replay.highest_index, Some(index + 1));
    (receiver, crypto)
}

fn is_frame(events: &[NvstReceiveEvent]) -> bool {
    events
        .iter()
        .any(|event| matches!(event, NvstReceiveEvent::Frame(_)))
}

/// Runs the receiver with the engine's timers and its limit of one recovery. Returns the time
/// from the end of the outage to the first frame, or the time at which the engine gives up.
fn resume_after_outage(rate: u64, outage_ms: u64) -> Result<Duration, Duration> {
    let mut config = config();
    config.timeout = Duration::from_secs(8);
    let policy = NvstFrameProgressPolicy {
        stall: config.timeout,
        keyframe_grace: config.timeout,
    };
    let crypto = test_srtp(&config);
    let mut receiver = NvstVideoReceiver::new(config);
    let start = Instant::now();
    let outage = Duration::from_millis(outage_ms);
    let sent_at = |ms: u64| 1_001 + rate * ms / 1_000;
    assert!(is_frame(&receiver.process_datagram(
        peer(),
        &keyframe(&crypto, 1_000, 1),
        start
    )));
    let mut recoveries = 0;
    for ms in 0..30_000 {
        let now = start + Duration::from_millis(ms);
        let mut frame = false;
        if ms >= outage_ms {
            for index in sent_at(ms)..sent_at(ms + 1) {
                let packet = keyframe(&crypto, index, index as u32);
                frame |= is_frame(&receiver.process_datagram(peer(), &packet, now));
            }
        }
        frame |= is_frame(&receiver.poll_recovery(now));
        if frame {
            return Ok(now - start - outage);
        }
        let needs_recovery = receiver.poll_timeout(now).is_some()
            || matches!(
                receiver.poll_frame_progress(now, policy),
                Some(NvstFrameProgressEvent::RecoveryNeeded { .. })
            );
        if needs_recovery {
            if recoveries == 1 {
                return Err(now - start);
            }
            recoveries += 1;
            receiver.recover().expect("recover the receiver");
            // `recover` reads the real clock; this test runs on a simulated one.
            receiver.timeout_origin = now;
        }
    }
    panic!("neither a frame nor a terminal timeout");
}

#[test]
fn video_resumes_after_an_outage_longer_than_half_a_sequence_cycle() {
    for rate in [7_500, 15_000] {
        for outage_ms in [500, 2_100, 2_300, 7_500, 15_000] {
            let result = resume_after_outage(rate, outage_ms);
            assert!(
                result.is_ok_and(|after| after <= Duration::from_millis(10)),
                "rate={rate} outage={outage_ms}ms result={result:?}"
            );
        }
    }
}

#[test]
fn every_gap_within_reach_recovers_the_exact_index() {
    let reach = 32_768 + 4 * 65_536;
    for highest in [1_000, 32_767, 32_768, 65_535, 3 * 65_536 + 40_000] {
        for gap in [
            32_767, 32_768, 32_769, 65_535, 65_536, 65_537, 98_304, 200_000, 262_144,
            reach - 100,
        ] {
            let start = Instant::now();
            let (mut receiver, crypto) = receiver_at(highest - 1, start);
            let mut resumed = None;
            for step in 0..40 {
                let index = highest + gap + step;
                let now = start + Duration::from_millis(step);
                let _ = receiver.process_datagram(peer(), &keyframe(&crypto, index, 9), now);
                if receiver.srtp.replay.highest_index != Some(highest) {
                    assert_eq!(receiver.srtp.replay.highest_index, Some(index));
                    resumed = Some(step);
                    break;
                }
            }
            assert!(
                resumed.is_some_and(|step| step <= 20),
                "highest={highest} gap={gap} resumed={resumed:?}"
            );
        }
    }
}

#[test]
fn a_gap_beyond_reach_leaves_the_counter_alone() {
    let start = Instant::now();
    let (mut receiver, crypto) = receiver_at(1_000, start);
    for step in 0..200 {
        let now = start + Duration::from_millis(step);
        let packet = keyframe(&crypto, 1_001 + 32_768 + 4 * 65_536 + step, 9);
        let _ = receiver.process_datagram(peer(), &packet, now);
    }
    assert_eq!(receiver.srtp.replay.highest_index, Some(1_001));
}

#[test]
fn hmac_profiles_recover_too() {
    let mut handoff = legacy_handoff();
    handoff["srtpProfile"] = json!("AES_CM_128_HMAC_SHA1_80");
    handoff["srtpAesKeyHex"] = json!("000102030405060708090A0B0C0D0E0F");
    handoff["srtpSaltHex"] = json!(TEST_SALT);
    let config = NvstVideoConfig::from_legacy_handoff(&handoff, None).unwrap();
    let crypto = test_srtp(&config);
    let mut receiver = NvstVideoReceiver::new(config);
    let start = Instant::now();
    let _ = receiver.process_datagram(peer(), &keyframe(&crypto, 1, 1), start);
    let resumed = (0..40).any(|step| {
        let now = start + Duration::from_millis(step);
        let packet = keyframe(&crypto, 100_000 + step, 2);
        is_frame(&receiver.process_datagram(peer(), &packet, now))
    });
    assert!(resumed);
}

#[test]
fn loss_and_reordering_near_a_wrap_never_start_a_search() {
    let start = Instant::now();
    let (mut receiver, crypto) = receiver_at(65_400, start);
    let mut order: Vec<u64> = (65_402..65_800).filter(|index| index % 7 != 0).collect();
    for window in order.chunks_mut(40) {
        window.reverse();
    }
    for (step, index) in order.iter().enumerate() {
        let now = start + Duration::from_micros(step as u64 * 100);
        let _ = receiver.process_datagram(peer(), &keyframe(&crypto, *index, 9), now);
        assert_eq!(receiver.rollover.failures, 0);
    }
    assert_eq!(receiver.rollover.attempts, 0);
    assert_eq!(receiver.authenticated_packets, order.len() as u64 + 1);
}

#[test]
fn replayed_packets_never_move_the_counter() {
    let start = Instant::now();
    let highest = 5 * 65_536 + 10;
    let (mut receiver, crypto) = receiver_at(highest - 1, start);
    // Older than the guess can reach, so authentication fails and the search runs.
    for step in 0..10_000 {
        let now = start + Duration::from_micros(step * 100);
        let packet = keyframe(&crypto, 100 + step, 1);
        let events = receiver.process_datagram(peer(), &packet, now);
        assert!(matches!(events[..], [NvstReceiveEvent::Dropped(_)]));
    }
    assert_eq!(receiver.srtp.replay.highest_index, Some(highest));
    assert!((900..=1_000).contains(&receiver.rollover.attempts));

    // Recent replays authenticate under the ordinary guess and never start a search.
    let packet = keyframe(&crypto, highest, 1);
    let (failures, attempts) = (receiver.rollover.failures, receiver.rollover.attempts);
    for step in 0..100 {
        let events =
            receiver.process_datagram(peer(), &packet, start + Duration::from_millis(2_000 + step));
        assert!(matches!(
            events[..],
            [NvstReceiveEvent::Dropped(NvstDropReason::ReplayRejected)]
        ));
    }
    assert_eq!(receiver.rollover.failures, failures);
    assert_eq!(receiver.rollover.attempts, attempts);

    let now = start + Duration::from_secs(3);
    let _ = receiver.process_datagram(peer(), &keyframe(&crypto, highest + 1, 2), now);
    assert_eq!(receiver.srtp.replay.highest_index, Some(highest + 1));
    assert_eq!(receiver.rollover.failures, 0);
}

#[test]
fn packets_from_before_a_recovered_gap_stay_rejected() {
    let start = Instant::now();
    let (mut receiver, crypto) = receiver_at(1_000, start);
    let packets: Vec<_> = (0..40)
        .map(|step| keyframe(&crypto, 80_000 + step, 9))
        .collect();
    for (step, packet) in packets.iter().enumerate() {
        let now = start + Duration::from_millis(step as u64);
        let _ = receiver.process_datagram(peer(), packet, now);
    }
    assert_eq!(receiver.srtp.replay.highest_index, Some(80_039));
    let now = start + Duration::from_millis(60);
    for packet in [&packets[39], &keyframe(&crypto, 1_001, 1)] {
        let authenticated = receiver.authenticated_packets;
        let _ = receiver.process_datagram(peer(), packet, now);
        assert_eq!(receiver.authenticated_packets, authenticated);
    }
    assert_eq!(receiver.srtp.replay.highest_index, Some(80_039));
}

#[test]
fn another_stream_cannot_move_the_counter() {
    let start = Instant::now();
    let (mut receiver, crypto) = receiver_at(1_000, start);
    for step in 0..100_u64 {
        let index = 2 * 65_536 + step;
        let mut packet = build_plaintext_rtp(index as u16, FLAG_CONTAINS_PIC_DATA, 1, &[1; 32]);
        packet[8..12].copy_from_slice(&0x5566_7788_u32.to_be_bytes());
        let packet = protect_for_test(&crypto, packet, 2);
        let now = start + Duration::from_millis(step);
        let _ = receiver.process_datagram(peer(), &packet, now);
    }
    assert_eq!(receiver.srtp.replay.highest_index, Some(1_001));
    assert_eq!(receiver.rollover.failures, 0);
}

#[test]
fn a_key_change_during_the_outage_needs_the_new_receiver() {
    let mut handoff = legacy_handoff();
    handoff["srtpAesKeyHex"] =
        json!("1F1E1D1C1B1A191817161514131211100F0E0D0C0B0A09080706050403020100");
    let config = NvstVideoConfig::from_legacy_handoff(&handoff, None).unwrap();
    let rekeyed = test_srtp(&config);
    let start = Instant::now();
    let (mut old, _) = receiver_at(1_000, start);
    for step in 0..200 {
        let now = start + Duration::from_millis(step);
        let events = old.process_datagram(peer(), &keyframe(&rekeyed, 70_000 + step, 9), now);
        assert!(matches!(events[..], [NvstReceiveEvent::Dropped(_)]));
    }
    assert_eq!(old.srtp.replay.highest_index, Some(1_001));
    let mut new = NvstVideoReceiver::new(config);
    assert!(is_frame(&new.process_datagram(
        peer(),
        &keyframe(&rekeyed, 7, 1),
        start
    )));
}

#[test]
fn a_junk_flood_is_capped_and_does_not_block_recovery() {
    let start = Instant::now();
    let (mut receiver, crypto) = receiver_at(1_000, start);
    let mut rng = fastrand::Rng::with_seed(1);
    let mut junk = || {
        let mut packet = keyframe(&crypto, rng.u64(0..65_536), 1);
        let last = packet.len() - 1;
        packet[last] ^= 0x55;
        packet
    };
    for step in 0..20_000 {
        let now = start + Duration::from_micros(step * 50);
        let _ = receiver.process_datagram(peer(), &junk(), now);
    }
    assert_eq!(receiver.srtp.replay.highest_index, Some(1_001));
    assert!((900..=1_000).contains(&receiver.rollover.attempts));

    // Ten junk packets for each real one after a long gap.
    let resumed = (0..20_000).find(|step| {
        let now = start + Duration::from_secs(1) + Duration::from_micros(step * 10);
        let packet = if step % 11 == 0 {
            keyframe(&crypto, 80_000 + step / 11, 9)
        } else {
            junk()
        };
        is_frame(&receiver.process_datagram(peer(), &packet, now))
    });
    assert!(resumed.is_some());
}

#[test]
fn a_recovered_gap_asks_for_a_new_picture_without_a_nack_storm() {
    let mut config = config();
    config.reorder_window_packets = DEFAULT_REORDER_WINDOW;
    config.max_access_unit_bytes = 1 << 20;
    let crypto = test_srtp(&config);
    let feedback = config.feedback();
    let mut receiver = NvstVideoReceiver::new(config);
    let start = Instant::now();
    let mut frames = Vec::new();
    let mut nacked = 0;
    let mut requested = false;
    let mut index = 0_u64;
    for number in 0..40_u32 {
        let now = start + Duration::from_millis(u64::from(number) * 8);
        if number == 5 {
            index += 34_500;
        }
        // The server answers with a keyframe two frames after the request, not sooner.
        let key = number == 0 || number == 30;
        let sender_frame = if number < 5 { number } else { number + 276 };
        let block = reference_fec_block(index as u16, sender_frame, 10, 20, key);
        for (offset, packet) in block.into_iter().enumerate() {
            let packet_index = index + offset as u64;
            let packet = protect_for_test(&crypto, packet, (packet_index >> 16) as u32);
            let at = now + Duration::from_micros(offset as u64 * 80);
            for event in receiver.process_datagram(peer(), &packet, at) {
                if let NvstReceiveEvent::Frame(frame) = event {
                    frames.push((frame.frame_index, frame.keyframe, frame.contiguous));
                }
            }
        }
        index += 12;
        while let Some((first, last)) = feedback.take_nack(now, None) {
            nacked += last - first + 1;
        }
        if number == 29 {
            requested = feedback.keyframe_request_pending();
        }
    }
    assert!(receiver.srtp.replay.highest_index > Some(34_500));
    assert!(requested, "a keyframe must be requested");
    assert!(nacked <= 64, "nacked={nacked}");
    assert_eq!(frames.iter().filter(|frame| frame.0 < 5).count(), 5);
    let after: Vec<_> = frames.iter().filter(|frame| frame.0 >= 281).collect();
    // The decoder drops non-contiguous pictures until the keyframe arrives.
    assert!(!after[0].2, "the first picture must be marked as following loss");
    let key = after.iter().position(|frame| frame.1).expect("keyframe");
    assert_eq!(after[key].0, 306);
    assert!(after[key + 1..].iter().all(|frame| frame.2));
}
