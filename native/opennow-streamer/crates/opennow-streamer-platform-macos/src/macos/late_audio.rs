use std::mem;
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread;
use std::time::{Duration, Instant};

use crate::format::AudioFormat;
use crate::queue::PushResult;

use super::{BackendError, SubmitOutcome};

/// How long CoreAudio may take to start before audio is reported as unavailable. Matches the wait
/// the video submitters allow for the whole backend.
const START_TIMEOUT: Duration = Duration::from_secs(10);

/// Audio output that [`LateAudio`] starts, feeds, and silences by dropping it.
pub(super) trait AudioEngine: Send + 'static {
    fn submit(&self, packet: Vec<u8>) -> PushResult<Vec<u8>>;
    fn set_paused(&mut self, paused: bool) -> Result<(), BackendError>;
}

type StartEngine<E> = Box<dyn Fn(AudioFormat) -> Result<E, BackendError> + Send + Sync>;

/// Starts CoreAudio on its own thread, so a slow output device never holds up video.
///
/// The thread installs what it started only while that is still wanted; after a stop, a timeout or
/// a change of format it drops it instead. At most one start runs at a time. Nothing waits for that
/// thread: a start that CoreAudio never finishes cannot block shutdown, and it owns no video.
pub(super) struct LateAudio<E> {
    slot: Mutex<Slot<E>>,
    start: StartEngine<E>,
    start_timeout: Duration,
}

struct Slot<E> {
    state: State<E>,
    paused: bool,
    starter_running: bool,
}

enum State<E> {
    Starting { format: AudioFormat, since: Instant },
    Running(E),
    Failed(String),
    Stopped,
}

impl<E: AudioEngine> LateAudio<E> {
    /// Uses an engine that is already running, or none until [`Self::begin`].
    pub(super) fn new(
        engine: Option<E>,
        start: impl Fn(AudioFormat) -> Result<E, BackendError> + Send + Sync + 'static,
    ) -> Self {
        Self {
            slot: Mutex::new(Slot {
                state: engine.map_or(State::Stopped, State::Running),
                paused: false,
                starter_running: false,
            }),
            start: Box::new(start),
            start_timeout: START_TIMEOUT,
        }
    }

    pub(super) fn begin(self: &Arc<Self>, format: AudioFormat) -> Result<(), BackendError> {
        self.begin_locked(&mut self.lock(), format)
    }

    /// Replaces the engine. Packets are dropped until the new one is installed. Audio that failed to
    /// start stays off, because the user was told it is gone for the rest of the session.
    pub(super) fn reconfigure(self: &Arc<Self>, format: AudioFormat) -> Result<(), BackendError> {
        let mut slot = self.lock();
        if matches!(slot.state, State::Stopped) {
            return Err(BackendError::Stopped);
        }
        if matches!(slot.state, State::Failed(_)) {
            // The next submit reports why.
            return Ok(());
        }
        self.begin_locked(&mut slot, format)
    }

    fn begin_locked(
        self: &Arc<Self>,
        slot: &mut Slot<E>,
        format: AudioFormat,
    ) -> Result<(), BackendError> {
        // Dropping the previous engine silences it before the next one can start.
        slot.state = State::Starting {
            format,
            since: Instant::now(),
        };
        if slot.starter_running {
            // That thread notices the new request once its current start returns.
            return Ok(());
        }
        let audio = Arc::clone(self);
        if thread::Builder::new()
            .name("opennow-coreaudio-start".into())
            .spawn(move || audio.run_starter())
            .is_err()
        {
            let error = BackendError::Thread("CoreAudio start");
            slot.state = State::Failed(error.to_string());
            return Err(error);
        }
        slot.starter_running = true;
        Ok(())
    }

    fn run_starter(&self) {
        loop {
            let format = {
                let mut slot = self.lock();
                let State::Starting { format, .. } = slot.state else {
                    slot.starter_running = false;
                    return;
                };
                format
            };
            let started = (self.start)(format);
            let mut slot = self.lock();
            if matches!(slot.state, State::Starting { format: wanted, .. } if wanted == format) {
                let paused = slot.paused;
                slot.state = match started.and_then(|mut engine| {
                    if paused {
                        engine.set_paused(true)?;
                    }
                    Ok(engine)
                }) {
                    Ok(engine) => State::Running(engine),
                    Err(error) => State::Failed(error.to_string()),
                };
                slot.starter_running = false;
                return;
            }
            // Superseded. Release the lock first: disposing an audio unit can be slow too.
            drop(slot);
            drop(started);
        }
    }

    /// Returns [`SubmitOutcome::Backpressured`] for a packet dropped because audio is starting.
    pub(super) fn submit(&self, packet: Vec<u8>) -> Result<SubmitOutcome, BackendError> {
        let mut slot = self.lock();
        if let State::Starting { since, .. } = slot.state
            && since.elapsed() >= self.start_timeout
        {
            slot.state = State::Failed(format!(
                "CoreAudio did not start within {} seconds",
                self.start_timeout.as_secs()
            ));
        }
        match &slot.state {
            State::Stopped => Err(BackendError::Stopped),
            State::Failed(reason) => Err(BackendError::AudioUnavailable(reason.clone())),
            _ if slot.paused => Ok(SubmitOutcome::Paused),
            State::Starting { .. } => Ok(SubmitOutcome::Backpressured),
            State::Running(engine) => match engine.submit(packet) {
                PushResult::Pushed => Ok(SubmitOutcome::Accepted),
                PushResult::Replaced(_) => Ok(SubmitOutcome::ReplacedOldest),
                PushResult::Closed(_) => Err(BackendError::Stopped),
            },
        }
    }

    /// Applies to the running engine, or to the starting one when it is installed.
    pub(super) fn set_paused(&self, paused: bool) -> Result<(), BackendError> {
        let mut slot = self.lock();
        slot.paused |= paused;
        if let State::Running(engine) = &mut slot.state {
            engine.set_paused(paused)?;
        }
        slot.paused = paused;
        Ok(())
    }

    /// Silences audio before returning. Does not wait for a start in progress.
    pub(super) fn stop(&self) {
        let previous = mem::replace(&mut self.lock().state, State::Stopped);
        drop(previous);
    }

    fn lock(&self) -> MutexGuard<'_, Slot<E>> {
        self.slot
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

#[cfg(test)]
#[path = "late_audio_tests.rs"]
mod tests;
