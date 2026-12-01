use crate::ring::PcmRing;

/// Keeps the audio's delay at what the network actually needs.
///
/// Nothing downstream plays faster than real time, so audio that arrives late plays late: a
/// network pause renders as silence, and the burst that follows it waits behind the device. That
/// queue is worth keeping only while it absorbs the pauses that follow. This records, for each
/// one-second window, the least audio left over after any render. Whatever none of the last five
/// windows needed is removed: pauses that keep coming keep their cushion, while one that does not
/// recur stops costing delay five seconds later. Anything beyond 150 ms goes at the render it
/// appears. Ported from the iOS client's `NvstAudioPlayoutLevel`; it never allocates.
#[derive(Clone, Debug)]
pub(crate) struct PlayoutLevel {
    window_frames: usize,
    margin_frames: usize,
    maximum_cushion_frames: usize,
    minimum_trim_frames: usize,
    rendered_frames: usize,
    least_spare_frames: usize,
    /// Each completed window's least spare, oldest first.
    recent_least_spare: [usize; Self::WINDOWS_REMEMBERED],
    recent_windows: usize,
}

impl PlayoutLevel {
    const WINDOWS_REMEMBERED: usize = 5;

    pub(crate) fn new(sample_rate: u32) -> Self {
        let frames_per_ms = sample_rate as usize / 1_000;
        Self {
            // One second.
            window_frames: sample_rate as usize,
            // What a trim leaves beyond the least spare the remembered windows saw.
            margin_frames: 5 * frames_per_ms,
            maximum_cushion_frames: 150 * frames_per_ms,
            // Smaller excess is left alone, so slow clock drift does not splice constantly.
            minimum_trim_frames: 5 * frames_per_ms,
            rendered_frames: 0,
            least_spare_frames: usize::MAX,
            recent_least_spare: [0; Self::WINDOWS_REMEMBERED],
            recent_windows: 0,
        }
    }

    /// 2.5 ms crossfade across each cut.
    pub(crate) fn crossfade_frames(sample_rate: u32) -> usize {
        sample_rate as usize / 400
    }

    pub(crate) fn reset(&mut self) {
        self.rendered_frames = 0;
        self.least_spare_frames = usize::MAX;
        self.recent_windows = 0;
    }

    /// Called after each render with the frames still queued behind it. Returns how many frames to
    /// remove: anything beyond the ceiling at once, and what no remembered window needed at the
    /// end of each window.
    pub(crate) fn observe(&mut self, rendered_frames: usize, spare_frames: usize) -> usize {
        let mut removed = 0;
        let beyond_ceiling = spare_frames
            .saturating_sub(self.margin_frames)
            .saturating_sub(self.maximum_cushion_frames);
        if beyond_ceiling >= self.minimum_trim_frames {
            removed = self.shorten(beyond_ceiling);
        }
        self.least_spare_frames = self.least_spare_frames.min(spare_frames - removed);
        self.rendered_frames += rendered_frames;
        if self.rendered_frames >= self.window_frames {
            if self.recent_windows == Self::WINDOWS_REMEMBERED {
                self.recent_least_spare.copy_within(1.., 0);
                self.recent_windows -= 1;
            }
            self.recent_least_spare[self.recent_windows] = self.least_spare_frames;
            self.recent_windows += 1;
            self.rendered_frames = 0;
            self.least_spare_frames = usize::MAX;
            let least = self.recent_least_spare[..self.recent_windows]
                .iter()
                .copied()
                .min()
                .unwrap_or(0);
            let unneeded = least.saturating_sub(self.margin_frames);
            if unneeded >= self.minimum_trim_frames {
                removed += self.shorten(unneeded);
            }
        }
        removed
    }

    /// The queue is shorter by `frames` from now on, in what each remembered window left over too.
    fn shorten(&mut self, frames: usize) -> usize {
        for least in &mut self.recent_least_spare[..self.recent_windows] {
            *least = least.saturating_sub(frames);
        }
        if self.least_spare_frames != usize::MAX {
            self.least_spare_frames = self.least_spare_frames.saturating_sub(frames);
        }
        frames
    }
}

/// What the output unit's timestamp says about one render, with invalid fields left out.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub(crate) struct RenderTiming {
    pub(crate) sample_time: Option<f64>,
    pub(crate) host_time: Option<u64>,
}

/// Notices renders that resume after the output stopped asking for audio, for example while the
/// default output unit follows a switch of the system's default device. Everything queued during
/// such a stall is behind real time by however long it lasted.
#[derive(Clone, Debug)]
pub(crate) struct OutputStallDetector {
    sample_rate: f64,
    host_ticks_per_second: f64,
    expected_sample_time: Option<f64>,
    previous_host_render: Option<(u64, usize)>,
}

impl OutputStallDetector {
    /// Lateness beyond the render period that counts as a stall.
    const TOLERANCE_SECONDS: f64 = 0.05;

    pub(crate) fn new(sample_rate: u32, host_ticks_per_second: f64) -> Self {
        Self {
            sample_rate: f64::from(sample_rate),
            host_ticks_per_second,
            expected_sample_time: None,
            previous_host_render: None,
        }
    }

    pub(crate) fn reset(&mut self) {
        self.expected_sample_time = None;
        self.previous_host_render = None;
    }

    /// Called at the start of each render of `frames` frames. Returns whether the output stalled
    /// since the previous render. An invalid field drops that field's baseline.
    pub(crate) fn observe(&mut self, timing: RenderTiming, frames: usize) -> bool {
        let tolerance_frames = Self::TOLERANCE_SECONDS * self.sample_rate;
        let sample_gap = match (timing.sample_time, self.expected_sample_time) {
            (Some(now), Some(expected)) => now - expected > tolerance_frames,
            _ => false,
        };
        let host_gap = match (timing.host_time, self.previous_host_render) {
            (Some(now), Some((previous, previous_frames)))
                if now > previous && self.host_ticks_per_second > 0.0 =>
            {
                let elapsed = (now - previous) as f64 / self.host_ticks_per_second;
                elapsed > previous_frames as f64 / self.sample_rate + Self::TOLERANCE_SECONDS
            }
            _ => false,
        };
        self.expected_sample_time = timing.sample_time.map(|now| now + frames as f64);
        self.previous_host_render = timing.host_time.map(|now| (now, frames));
        sample_gap || host_gap
    }
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub(crate) struct RenderOutcome {
    /// Samples written to the output from the ring.
    pub(crate) read: usize,
    /// Frames removed because no recent window needed them.
    pub(crate) trimmed_frames: usize,
    /// Frames dropped because they queued up while the output was stalled.
    pub(crate) stall_discarded_frames: usize,
    pub(crate) stalled: bool,
}

/// The CoreAudio render callback's work on the PCM ring, free of CoreAudio so it can be tested.
/// It holds only fixed-size state and never allocates or locks.
pub(crate) struct Playout {
    channels: usize,
    crossfade_frames: usize,
    level: PlayoutLevel,
    stall: OutputStallDetector,
}

impl Playout {
    pub(crate) fn new(sample_rate: u32, channels: usize, host_ticks_per_second: f64) -> Self {
        Self {
            channels,
            crossfade_frames: PlayoutLevel::crossfade_frames(sample_rate),
            level: PlayoutLevel::new(sample_rate),
            stall: OutputStallDetector::new(sample_rate, host_ticks_per_second),
        }
    }

    /// Forgets the timing and level history, after a pause or a restart of the output.
    pub(crate) fn reset(&mut self) {
        self.level.reset();
        self.stall.reset();
    }

    pub(crate) fn render(
        &mut self,
        ring: &PcmRing,
        output: &mut [f32],
        timing: RenderTiming,
    ) -> RenderOutcome {
        let mut outcome = RenderOutcome::default();
        let frames = output.len() / self.channels;
        // The first render after a stall drops what queued up behind it. A property listener would
        // run before the output resumes and the producer would refill the ring in between.
        if self.stall.observe(timing, frames) {
            outcome.stalled = true;
            outcome.stall_discarded_frames = ring.discard_queued() / self.channels;
            self.level.reset();
        }
        outcome.read = ring.pop_into(output);
        let excess = self.level.observe(frames, ring.queued() / self.channels);
        if excess > 0 {
            outcome.trimmed_frames =
                ring.remove_front_crossfaded(excess, self.crossfade_frames, self.channels);
        }
        outcome
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: u32 = 48_000;
    const CHANNELS: usize = 2;
    /// One Opus packet: 10 ms.
    const PACKET_FRAMES: usize = 480;
    /// `QueueLimits::default().pcm_milliseconds`: 120 ms.
    const RING_FRAMES: usize = 5_760;
    const HOST_TICKS_PER_SECOND: u64 = 1_000_000_000;
    const MARGIN_FRAMES: usize = 240;
    const QUANTA: [usize; 3] = [480, 512, 4_096];

    /// A real-time producer delivering one packet every 10 ms and a device rendering `quantum`
    /// frames at a time, both on one frame clock.
    struct Sim {
        ring: PcmRing,
        playout: Playout,
        quantum: usize,
        output: Vec<f32>,
        packet: Vec<f32>,
        clock: u64,
        next_packet: u64,
        /// Packets due inside `[pause_start, pause_end)` are held until `pause_end`.
        pause_start: u64,
        pause_end: u64,
        audio_started: bool,
        starved_frames: u64,
    }

    impl Sim {
        fn new(quantum: usize) -> Self {
            Self {
                ring: PcmRing::new(RING_FRAMES * CHANNELS),
                playout: Playout::new(RATE, CHANNELS, HOST_TICKS_PER_SECOND as f64),
                quantum,
                output: vec![0.0; quantum * CHANNELS],
                packet: vec![0.25; PACKET_FRAMES * CHANNELS],
                clock: 0,
                next_packet: 0,
                pause_start: 0,
                pause_end: 0,
                audio_started: false,
                starved_frames: 0,
            }
        }

        fn prefill(&mut self, frames: usize) {
            let burst = vec![0.25; frames * CHANNELS];
            assert_eq!(self.ring.push(&burst), burst.len());
            self.audio_started = true;
        }

        fn pause(&mut self, frames: u64) {
            self.pause_start = self.clock;
            self.pause_end = self.clock + frames;
        }

        fn deliver(&mut self) {
            loop {
                let due = self.next_packet * PACKET_FRAMES as u64;
                let held = due >= self.pause_start && due < self.pause_end;
                if due > self.clock || (held && self.clock < self.pause_end) {
                    break;
                }
                self.ring.push(&self.packet);
                self.audio_started = true;
                self.next_packet += 1;
            }
        }

        fn timing(&self) -> RenderTiming {
            RenderTiming {
                sample_time: Some(self.clock as f64),
                host_time: Some(self.clock * HOST_TICKS_PER_SECOND / u64::from(RATE)),
            }
        }

        /// Delivers what is due, renders one quantum and returns the outcome.
        fn render(&mut self) -> RenderOutcome {
            self.deliver();
            let timing = self.timing();
            let outcome = self.playout.render(&self.ring, &mut self.output, timing);
            if self.audio_started {
                self.starved_frames += ((self.output.len() - outcome.read) / CHANNELS) as u64;
            }
            self.clock += self.quantum as u64;
            outcome
        }

        fn spare_frames(&self) -> usize {
            self.ring.queued() / CHANNELS
        }

        /// The device stops asking for audio while the producer keeps delivering.
        fn stall(&mut self, frames: u64) {
            self.clock += frames;
        }
    }

    fn seconds(value: f64) -> u64 {
        (value * f64::from(RATE)) as u64
    }

    #[test]
    fn a_burst_left_behind_a_pause_drains_back_to_the_margin() {
        let mut failures = Vec::new();
        for quantum in QUANTA {
            let mut sim = Sim::new(quantum);
            sim.prefill(RING_FRAMES);
            let mut worst_late_spare = 0;
            let mut worst_late_level = 0;
            while sim.clock < seconds(10.0) {
                sim.deliver();
                if sim.clock > seconds(6.0) {
                    worst_late_level = worst_late_level.max(sim.ring.queued());
                }
                sim.render();
                if sim.clock > seconds(6.0) {
                    worst_late_spare = worst_late_spare.max(sim.spare_frames());
                }
            }
            if worst_late_spare > MARGIN_FRAMES + PACKET_FRAMES {
                failures.push(format!(
                    "quantum {quantum}: {worst_late_spare} frames still queued after each render \
                     6 s on ({worst_late_level} samples queued before it)"
                ));
            }
        }
        assert!(failures.is_empty(), "{failures:#?}");
    }

    #[test]
    fn audio_queued_while_the_output_stalled_is_not_played_late() {
        let mut failures = Vec::new();
        for quantum in QUANTA {
            let mut sim = Sim::new(quantum);
            while sim.clock < seconds(2.0) {
                sim.render();
            }
            sim.stall(seconds(0.5));
            sim.render();
            let resumed = sim.clock;
            let mut worst_spare = 0;
            while sim.clock < resumed + seconds(1.0) {
                sim.render();
                worst_spare = worst_spare.max(sim.spare_frames());
            }
            if worst_spare > MARGIN_FRAMES + PACKET_FRAMES {
                failures.push(format!(
                    "quantum {quantum}: {worst_spare} stale frames still queued after each render \
                     in the second after the stall"
                ));
            }
        }
        assert!(failures.is_empty(), "{failures:#?}");
    }

    #[test]
    fn draining_a_burst_does_not_starve_the_output() {
        for quantum in QUANTA {
            let mut sim = Sim::new(quantum);
            sim.prefill(RING_FRAMES);
            let mut trimmed = 0;
            while sim.clock < seconds(10.0) {
                trimmed += sim.render().trimmed_frames;
            }
            assert!(trimmed > 0, "quantum {quantum}: nothing was trimmed");
            assert!(
                sim.starved_frames <= quantum as u64,
                "quantum {quantum}: {} frames starved",
                sim.starved_frames
            );
        }
    }

    #[test]
    fn pauses_that_keep_coming_keep_their_cushion() {
        const PAUSE_FRAMES: u64 = 960;
        for quantum in QUANTA {
            let mut sim = Sim::new(quantum);
            let mut trimmed_after_settling = 0;
            let mut worst_starved_per_pause = 0;
            for period in 0..15u64 {
                while sim.clock < seconds(1.0) + period * seconds(2.0) {
                    let outcome = sim.render();
                    if period >= 3 {
                        trimmed_after_settling += outcome.trimmed_frames;
                    }
                }
                sim.pause(PAUSE_FRAMES);
                let starved_before = sim.starved_frames;
                while sim.clock < seconds(2.0) + period * seconds(2.0) {
                    let outcome = sim.render();
                    if period >= 3 {
                        trimmed_after_settling += outcome.trimmed_frames;
                    }
                }
                if period >= 3 {
                    worst_starved_per_pause =
                        worst_starved_per_pause.max(sim.starved_frames - starved_before);
                }
            }
            assert_eq!(
                trimmed_after_settling, 0,
                "quantum {quantum}: the cushion recurring pauses need was trimmed"
            );
            assert!(
                worst_starved_per_pause <= quantum as u64,
                "quantum {quantum}: a pause starved {worst_starved_per_pause} frames"
            );
        }
    }

    #[test]
    fn a_render_after_a_gap_discards_only_what_was_queued_before_it() {
        let ring = PcmRing::new(RING_FRAMES * CHANNELS);
        let mut playout = Playout::new(RATE, CHANNELS, HOST_TICKS_PER_SECOND as f64);
        let mut output = [0.0; 512 * CHANNELS];
        let at = |frame: u64| RenderTiming {
            sample_time: Some(frame as f64),
            host_time: Some(frame * HOST_TICKS_PER_SECOND / u64::from(RATE)),
        };
        ring.push(&[1.0; 1_024 * CHANNELS]);
        let outcome = playout.render(&ring, &mut output, at(0));
        assert!(!outcome.stalled);
        assert_eq!(outcome.read, output.len());

        // The output stops for 200 ms while stale audio keeps arriving.
        ring.push(&[2.0; 2_000 * CHANNELS]);
        let outcome = playout.render(&ring, &mut output, at(512 + 9_600));
        assert!(outcome.stalled);
        assert_eq!(outcome.stall_discarded_frames, 512 + 2_000);
        assert_eq!(outcome.read, 0);

        // Audio pushed after that render is played on time and in full.
        ring.push(&[3.0; 512 * CHANNELS]);
        let outcome = playout.render(&ring, &mut output, at(512 + 9_600 + 512));
        assert!(!outcome.stalled);
        assert_eq!(outcome.read, output.len());
        assert!(output.iter().all(|sample| *sample == 3.0));
    }

    #[test]
    fn stall_detection_uses_either_clock_and_forgets_invalid_or_reset_baselines() {
        let frames = 512;
        let at = |sample: Option<f64>, host_seconds: Option<f64>| RenderTiming {
            sample_time: sample,
            host_time: host_seconds.map(|seconds| (seconds * HOST_TICKS_PER_SECOND as f64) as u64),
        };
        let period = frames as f64 / f64::from(RATE);
        let mut detector = OutputStallDetector::new(RATE, HOST_TICKS_PER_SECOND as f64);
        assert!(!detector.observe(at(Some(0.0), Some(1.0)), frames));
        // Back-to-back renders and a little jitter are not a stall.
        assert!(!detector.observe(at(Some(512.0), Some(1.0 + period + 0.04)), frames));
        // The sample clock alone ran on by 100 ms.
        assert!(detector.observe(at(Some(1_024.0 + 4_800.0), None), frames));
        // The host clock alone shows a 100 ms gap (the device timeline restarted at zero).
        assert!(!detector.observe(at(Some(0.0), Some(5.0)), frames));
        assert!(detector.observe(at(Some(512.0), Some(5.0 + period + 0.1)), frames));
        // An invalid timestamp drops the baseline, so the next gap is not measured against it.
        assert!(!detector.observe(at(None, None), frames));
        assert!(!detector.observe(at(Some(100_000.0), Some(50.0)), frames));
        // So does a reset after a pause.
        detector.reset();
        assert!(!detector.observe(at(Some(200_000.0), Some(90.0)), frames));
    }

    #[test]
    fn resuming_after_a_reset_keeps_audio_pushed_since() {
        let ring = PcmRing::new(RING_FRAMES * CHANNELS);
        let mut playout = Playout::new(RATE, CHANNELS, HOST_TICKS_PER_SECOND as f64);
        let mut output = [0.0; 512 * CHANNELS];
        let at = |frame: u64| RenderTiming {
            sample_time: Some(frame as f64),
            host_time: Some(frame * HOST_TICKS_PER_SECOND / u64::from(RATE)),
        };
        playout.render(&ring, &mut output, at(0));
        // Paused for a second: the ring is cleared and the baseline forgotten.
        ring.clear();
        playout.reset();
        ring.push(&[1.0; 512 * CHANNELS]);
        let outcome = playout.render(&ring, &mut output, at(48_000));
        assert!(!outcome.stalled);
        assert_eq!(outcome.read, output.len());
    }

    /// The largest change between consecutive frames of one channel.
    fn largest_step(samples: &[f32], channel: usize) -> f32 {
        samples
            .iter()
            .skip(channel)
            .step_by(CHANNELS)
            .zip(samples.iter().skip(channel + CHANNELS).step_by(CHANNELS))
            .map(|(a, b)| (b - a).abs())
            .fold(0.0, f32::max)
    }

    #[test]
    fn a_trim_crossfades_instead_of_jumping() {
        let fade = PlayoutLevel::crossfade_frames(RATE);
        for quantum in [512, 4_096] {
            // 250 ms of a 1 kHz tone (opposite phase on the right) in a ring large enough to pass
            // the 150 ms ceiling, so the first render trims.
            let total = 12_000;
            let tone: Vec<f32> = (0..total)
                .flat_map(|frame| {
                    let value =
                        (frame as f32 * 1_000.0 * std::f32::consts::TAU / RATE as f32).sin() * 0.5;
                    [value, -value]
                })
                .collect();
            let ring = PcmRing::new(tone.len());
            assert_eq!(ring.push(&tone), tone.len());
            let mut playout = Playout::new(RATE, CHANNELS, HOST_TICKS_PER_SECOND as f64);
            let mut output = vec![0.0; quantum * CHANNELS];
            let mut played = Vec::new();
            let mut trimmed = 0;
            let mut clock = 0u64;
            while ring.queued() > 0 {
                let outcome = playout.render(
                    &ring,
                    &mut output,
                    RenderTiming {
                        sample_time: Some(clock as f64),
                        host_time: None,
                    },
                );
                if trimmed == 0 {
                    trimmed = outcome.trimmed_frames;
                    assert!(
                        trimmed > 0,
                        "quantum {quantum}: the first render did not trim"
                    );
                }
                played.extend_from_slice(&output[..outcome.read]);
                clock += quantum as u64;
            }
            assert_eq!(played.len(), (total - trimmed) * CHANNELS);
            for channel in 0..CHANNELS {
                let input_step = largest_step(&tone, channel);
                // A hard cut would join frame `quantum - 1` straight to frame `quantum + trimmed`.
                let hard_cut = (tone[(quantum + trimmed) * CHANNELS + channel]
                    - tone[(quantum - 1) * CHANNELS + channel])
                    .abs();
                // Each crossfade frame moves at most one input step plus 1/(fade + 1) of the
                // difference between the two signals it blends, which is at most 1.0 here.
                let bound = input_step + 1.0 / (fade + 1) as f32;
                let output_step = largest_step(&played, channel);
                assert!(
                    output_step <= bound,
                    "quantum {quantum} channel {channel}: step {output_step} exceeds {bound}"
                );
                assert!(
                    hard_cut > 4.0 * bound,
                    "quantum {quantum}: the test tone does not exercise the cut ({hard_cut})"
                );
            }
        }
    }

    #[test]
    fn the_level_controller_matches_the_ios_constants_at_48_khz() {
        assert_eq!(PlayoutLevel::crossfade_frames(RATE), 120);
        let mut level = PlayoutLevel::new(RATE);
        // 160 ms spare: everything beyond 150 ms plus the 5 ms margin goes at once.
        assert_eq!(level.observe(480, 7_680), 240);
        // Less than the 5 ms minimum beyond the ceiling is left alone.
        assert_eq!(level.observe(480, 7_200 + 240 + 239), 0);
        // One second later, what no window needed beyond the margin goes.
        let mut level = PlayoutLevel::new(RATE);
        for _ in 0..99 {
            assert_eq!(level.observe(480, 1_000), 0);
        }
        assert_eq!(level.observe(480, 1_000), 1_000 - 240);
        // The remembered minimum shifted with the trim, so the next window removes nothing more.
        for _ in 0..100 {
            assert_eq!(level.observe(480, 240), 0);
        }
    }
}
