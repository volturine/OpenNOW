use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};

use super::*;

const STEREO: AudioFormat = AudioFormat::OPUS_STEREO_48KHZ;
const MONO: AudioFormat = AudioFormat::new(48_000, 1);
/// Only bounds a failing test; nothing waits this long when the behavior is right.
const GUARD: Duration = Duration::from_secs(10);

#[derive(Default)]
struct Observed {
    live: AtomicUsize,
    most_live: AtomicUsize,
    submitted: AtomicUsize,
    paused: AtomicBool,
    fail_pause: AtomicBool,
}

struct FakeEngine(Arc<Observed>);

impl FakeEngine {
    fn new(observed: &Arc<Observed>) -> Self {
        let live = observed.live.fetch_add(1, Ordering::SeqCst) + 1;
        observed.most_live.fetch_max(live, Ordering::SeqCst);
        observed.paused.store(false, Ordering::SeqCst);
        Self(Arc::clone(observed))
    }
}

impl Drop for FakeEngine {
    fn drop(&mut self) {
        self.0.live.fetch_sub(1, Ordering::SeqCst);
    }
}

impl AudioEngine for FakeEngine {
    fn submit(&self, _packet: Vec<u8>) -> PushResult<Vec<u8>> {
        self.0.submitted.fetch_add(1, Ordering::SeqCst);
        PushResult::Pushed
    }

    fn set_paused(&mut self, paused: bool) -> Result<(), BackendError> {
        if self.0.fail_pause.load(Ordering::SeqCst) {
            return Err(BackendError::AppleApi {
                api: "AudioOutputUnitStop",
                status: -1,
            });
        }
        self.0.paused.store(paused, Ordering::SeqCst);
        Ok(())
    }
}

/// Audio whose every start waits until the test says how it ends.
struct Harness {
    audio: Arc<LateAudio<FakeEngine>>,
    observed: Arc<Observed>,
    entered: Receiver<AudioFormat>,
    finish: Sender<Result<(), BackendError>>,
}

impl Harness {
    fn new() -> Self {
        Self::with_timeout(START_TIMEOUT)
    }

    fn with_timeout(start_timeout: Duration) -> Self {
        let observed = Arc::new(Observed::default());
        let (enter, entered) = channel();
        let (finish, finished) = channel();
        let (enter, finished) = (Mutex::new(enter), Mutex::new(finished));
        let started = Arc::clone(&observed);
        let mut audio = LateAudio::new(None, move |format| {
            enter.lock().unwrap().send(format).unwrap();
            let result: Result<(), BackendError> =
                finished.lock().unwrap().recv_timeout(GUARD).unwrap();
            result.map(|()| FakeEngine::new(&started))
        });
        audio.start_timeout = start_timeout;
        Self {
            audio: Arc::new(audio),
            observed,
            entered,
            finish,
        }
    }

    /// Begins a start and returns once it is blocked inside the injected CoreAudio call.
    fn blocked() -> Self {
        let harness = Self::new();
        harness.audio.begin(STEREO).unwrap();
        assert_eq!(harness.entered.recv_timeout(GUARD), Ok(STEREO));
        harness
    }

    /// Waits for the starter thread to end, which also proves it is not leaked.
    fn join_starter(&self) {
        let deadline = Instant::now() + GUARD;
        while Arc::strong_count(&self.audio) > 1 {
            assert!(Instant::now() < deadline, "the start thread is still alive");
            thread::yield_now();
        }
        assert!(!self.audio.lock().starter_running);
    }

    fn submit(&self) -> Result<SubmitOutcome, BackendError> {
        self.audio.submit(vec![0xf8])
    }

    fn live(&self) -> usize {
        self.observed.live.load(Ordering::SeqCst)
    }
}

#[test]
fn packets_are_dropped_until_the_blocked_start_finishes() {
    let harness = Harness::blocked();
    for _ in 0..500 {
        assert_eq!(harness.submit().unwrap(), SubmitOutcome::Backpressured);
    }
    harness.finish.send(Ok(())).unwrap();
    harness.join_starter();
    assert_eq!(harness.submit().unwrap(), SubmitOutcome::Accepted);
    // Nothing from before the install is played late.
    assert_eq!(harness.observed.submitted.load(Ordering::SeqCst), 1);
}

#[test]
fn stop_does_not_wait_for_a_blocked_start_and_nothing_plays_afterwards() {
    let harness = Harness::blocked();
    harness.audio.stop();
    assert!(matches!(harness.submit(), Err(BackendError::Stopped)));
    harness.finish.send(Ok(())).unwrap();
    harness.join_starter();
    assert_eq!(harness.observed.most_live.load(Ordering::SeqCst), 1);
    assert_eq!(harness.live(), 0);
    assert!(matches!(harness.submit(), Err(BackendError::Stopped)));
    assert!(matches!(
        harness.audio.reconfigure(MONO),
        Err(BackendError::Stopped)
    ));
}

#[test]
fn stop_silences_running_audio_before_it_returns() {
    let harness = Harness::blocked();
    harness.finish.send(Ok(())).unwrap();
    harness.join_starter();
    assert_eq!(harness.live(), 1);
    harness.audio.stop();
    assert_eq!(harness.live(), 0);
}

#[test]
fn stop_racing_the_install_never_leaves_audio_running() {
    for _ in 0..200 {
        let harness = Harness::blocked();
        thread::scope(|scope| {
            scope.spawn(|| harness.finish.send(Ok(())).unwrap());
            scope.spawn(|| harness.audio.stop());
        });
        harness.join_starter();
        assert_eq!(harness.live(), 0);
    }
}

#[test]
fn pausing_during_the_start_installs_paused_audio() {
    let harness = Harness::blocked();
    harness.audio.set_paused(true).unwrap();
    harness.finish.send(Ok(())).unwrap();
    harness.join_starter();
    assert!(harness.observed.paused.load(Ordering::SeqCst));
    assert_eq!(harness.submit().unwrap(), SubmitOutcome::Paused);

    harness.audio.set_paused(false).unwrap();
    assert!(!harness.observed.paused.load(Ordering::SeqCst));
    assert_eq!(harness.submit().unwrap(), SubmitOutcome::Accepted);
}

#[test]
fn pausing_and_resuming_during_the_start_installs_playing_audio() {
    let harness = Harness::blocked();
    harness.audio.set_paused(true).unwrap();
    harness.audio.set_paused(false).unwrap();
    harness.finish.send(Ok(())).unwrap();
    harness.join_starter();
    assert!(!harness.observed.paused.load(Ordering::SeqCst));
    assert_eq!(harness.submit().unwrap(), SubmitOutcome::Accepted);
}

#[test]
fn resume_racing_the_install_never_leaves_audio_paused() {
    for _ in 0..200 {
        let harness = Harness::blocked();
        harness.audio.set_paused(true).unwrap();
        thread::scope(|scope| {
            scope.spawn(|| harness.finish.send(Ok(())).unwrap());
            scope.spawn(|| harness.audio.set_paused(false).unwrap());
        });
        harness.join_starter();
        assert!(!harness.observed.paused.load(Ordering::SeqCst));
        assert_eq!(harness.submit().unwrap(), SubmitOutcome::Accepted);
    }
}

#[test]
fn a_failed_pause_at_install_is_reported_and_drops_the_engine() {
    let harness = Harness::blocked();
    harness.observed.fail_pause.store(true, Ordering::SeqCst);
    harness.audio.set_paused(true).unwrap();
    harness.finish.send(Ok(())).unwrap();
    harness.join_starter();
    assert_eq!(harness.live(), 0);
    assert!(matches!(
        harness.submit(),
        Err(BackendError::AudioUnavailable(_))
    ));
}

#[test]
fn a_failed_start_keeps_its_reason() {
    let harness = Harness::blocked();
    harness
        .finish
        .send(Err(BackendError::AudioOutputDeviceUnavailable(
            "coreaudio:gone".into(),
        )))
        .unwrap();
    harness.join_starter();
    for _ in 0..2 {
        let error = harness.submit().unwrap_err();
        assert!(matches!(error, BackendError::AudioUnavailable(_)));
        assert_eq!(
            error.to_string(),
            "CoreAudio output device is unavailable: coreaudio:gone"
        );
    }
    harness.audio.stop();
    assert!(matches!(harness.submit(), Err(BackendError::Stopped)));
}

#[test]
fn a_start_that_hangs_is_reported_and_its_late_result_is_discarded() {
    let harness = Harness::with_timeout(Duration::ZERO);
    harness.audio.begin(STEREO).unwrap();
    harness.entered.recv_timeout(GUARD).unwrap();
    assert!(matches!(
        harness.submit(),
        Err(BackendError::AudioUnavailable(_))
    ));
    harness.finish.send(Ok(())).unwrap();
    harness.join_starter();
    assert_eq!(harness.live(), 0);
    assert!(matches!(
        harness.submit(),
        Err(BackendError::AudioUnavailable(_))
    ));
}

#[test]
fn reconfiguring_during_a_start_uses_only_the_newest_format_and_one_thread() {
    let harness = Harness::blocked();
    harness.audio.reconfigure(MONO).unwrap();
    harness.audio.reconfigure(STEREO).unwrap();
    harness.audio.reconfigure(MONO).unwrap();
    // The first start still blocks, so a second thread would have entered by itself.
    assert_eq!(Arc::strong_count(&harness.audio), 2);
    assert!(harness.entered.try_recv().is_err());
    harness.finish.send(Ok(())).unwrap();
    assert_eq!(harness.entered.recv_timeout(GUARD), Ok(MONO));
    assert_eq!(harness.live(), 0, "the superseded engine must be gone");
    assert_eq!(harness.submit().unwrap(), SubmitOutcome::Backpressured);
    harness.finish.send(Ok(())).unwrap();
    harness.join_starter();
    assert_eq!(harness.submit().unwrap(), SubmitOutcome::Accepted);
    assert_eq!(harness.observed.most_live.load(Ordering::SeqCst), 1);
}

#[test]
fn reconfiguring_running_audio_silences_it_before_the_next_start() {
    let harness = Harness::blocked();
    harness.finish.send(Ok(())).unwrap();
    harness.join_starter();
    harness.audio.reconfigure(MONO).unwrap();
    assert_eq!(harness.live(), 0);
    assert_eq!(harness.entered.recv_timeout(GUARD), Ok(MONO));
    harness.finish.send(Ok(())).unwrap();
    harness.join_starter();
    assert_eq!(harness.live(), 1);
    assert_eq!(harness.observed.most_live.load(Ordering::SeqCst), 1);
}

#[test]
fn reconfiguring_recovers_audio_that_failed_to_start() {
    let harness = Harness::blocked();
    harness.finish.send(Err(BackendError::Stopped)).unwrap();
    harness.join_starter();
    assert!(harness.submit().is_err());
    harness.audio.reconfigure(MONO).unwrap();
    assert_eq!(harness.entered.recv_timeout(GUARD), Ok(MONO));
    harness.finish.send(Ok(())).unwrap();
    harness.join_starter();
    assert_eq!(harness.submit().unwrap(), SubmitOutcome::Accepted);
}
