use std::cell::UnsafeCell;
use std::sync::atomic::{AtomicUsize, Ordering};

pub(crate) struct PcmRing {
    samples: Box<[UnsafeCell<f32>]>,
    read: AtomicUsize,
    write: AtomicUsize,
    discard_before: AtomicUsize,
}

// Exactly one Opus worker calls push and exactly one CoreAudio callback calls the consumer methods
// (pop_into, queued, discard_queued, remove_front_crossfaded). Acquire and release publication
// prevents either side from accessing a slot while the other side owns it; clear only publishes a
// discard point that the consumer applies.
unsafe impl Send for PcmRing {}
unsafe impl Sync for PcmRing {}

impl PcmRing {
    pub(crate) fn new(capacity: usize) -> Self {
        assert!(capacity > 0 && capacity < usize::MAX / 2);
        Self {
            samples: (0..capacity).map(|_| UnsafeCell::new(0.0)).collect(),
            read: AtomicUsize::new(0),
            write: AtomicUsize::new(0),
            discard_before: AtomicUsize::new(0),
        }
    }

    pub(crate) fn push(&self, input: &[f32]) -> usize {
        let write = self.write.load(Ordering::Relaxed);
        let read = self.read.load(Ordering::Acquire);
        let available = self.samples.len().saturating_sub(write.wrapping_sub(read));
        let count = input.len().min(available);
        for (offset, sample) in input[..count].iter().enumerate() {
            let index = write.wrapping_add(offset) % self.samples.len();
            unsafe { *self.samples[index].get() = *sample };
        }
        self.write
            .store(write.wrapping_add(count), Ordering::Release);
        count
    }

    /// The consumer's view of the queue with any pending `clear` applied: where reading starts and
    /// how far the producer has published. Only the consumer calls this.
    fn consumer_bounds(&self) -> (usize, usize) {
        let mut read = self.read.load(Ordering::Relaxed);
        let discard_before = self.discard_before.load(Ordering::Acquire);
        let write = self.write.load(Ordering::Acquire);
        if discard_before.wrapping_sub(read) <= write.wrapping_sub(read) {
            read = discard_before;
        }
        (read, write)
    }

    /// Samples the consumer could read now. Only the consumer calls this.
    pub(crate) fn queued(&self) -> usize {
        let (read, write) = self.consumer_bounds();
        write.wrapping_sub(read)
    }

    pub(crate) fn pop_into(&self, output: &mut [f32]) -> usize {
        let (read, write) = self.consumer_bounds();
        let count = output.len().min(write.wrapping_sub(read));
        for (offset, sample) in output[..count].iter_mut().enumerate() {
            let index = read.wrapping_add(offset) % self.samples.len();
            unsafe { *sample = *self.samples[index].get() };
        }
        self.read.store(read.wrapping_add(count), Ordering::Release);
        count
    }

    /// Drops everything published so far, from the consumer's side. Samples the producer publishes
    /// after this call are kept. Only the consumer calls this. Returns the samples dropped.
    pub(crate) fn discard_queued(&self) -> usize {
        let (read, write) = self.consumer_bounds();
        self.read.store(write, Ordering::Release);
        write.wrapping_sub(read)
    }

    /// Removes `frames` interleaved frames from the front of the queue, crossfading the first
    /// `fade_frames` of them into the frames that follow so the cut does not click. Nothing is
    /// removed unless the queue holds the removed frames plus the fade. Only the consumer calls
    /// this; it rewrites only published slots the producer cannot reuse before `read` moves past
    /// them. Returns the frames removed.
    pub(crate) fn remove_front_crossfaded(
        &self,
        frames: usize,
        fade_frames: usize,
        channels: usize,
    ) -> usize {
        let (read, write) = self.consumer_bounds();
        let removed = frames * channels;
        if frames == 0
            || channels == 0
            || removed + fade_frames * channels > write.wrapping_sub(read)
        {
            return 0;
        }
        let capacity = self.samples.len();
        for frame in 0..fade_frames {
            let incoming = (frame + 1) as f32 / (fade_frames + 1) as f32;
            for channel in 0..channels {
                let offset = frame * channels + channel;
                let outgoing = read.wrapping_add(offset) % capacity;
                let kept = read.wrapping_add(removed + offset) % capacity;
                unsafe {
                    let outgoing = *self.samples[outgoing].get();
                    let kept = self.samples[kept].get();
                    *kept = outgoing * (1.0 - incoming) + *kept * incoming;
                }
            }
        }
        self.read
            .store(read.wrapping_add(removed), Ordering::Release);
        frames
    }

    pub(crate) fn clear(&self) {
        let write = self.write.load(Ordering::Acquire);
        self.discard_before.store(write, Ordering::Release);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;
    use std::thread;

    #[test]
    fn wraps_and_preserves_pcm_order() {
        let ring = PcmRing::new(4);
        assert_eq!(ring.push(&[1.0, 2.0, 3.0]), 3);
        let mut first = [0.0; 2];
        assert_eq!(ring.pop_into(&mut first), 2);
        assert_eq!(first, [1.0, 2.0]);
        assert_eq!(ring.push(&[4.0, 5.0, 6.0]), 3);
        let mut second = [0.0; 4];
        assert_eq!(ring.pop_into(&mut second), 4);
        assert_eq!(second, [3.0, 4.0, 5.0, 6.0]);
    }

    #[test]
    fn producer_and_consumer_can_run_concurrently() {
        const COUNT: usize = 20_000;
        let ring = Arc::new(PcmRing::new(256));
        let producer = {
            let ring = Arc::clone(&ring);
            thread::spawn(move || {
                for value in 0..COUNT {
                    let sample = value as f32;
                    while ring.push(&[sample]) == 0 {
                        thread::yield_now();
                    }
                }
            })
        };
        let mut expected = 0usize;
        let mut sample = [0.0];
        while expected < COUNT {
            if ring.pop_into(&mut sample) == 0 {
                thread::yield_now();
                continue;
            }
            assert_eq!(sample[0], expected as f32);
            expected += 1;
        }
        producer.join().unwrap();
    }

    #[test]
    fn clear_defers_slot_reuse_until_the_consumer_releases_samples() {
        let ring = PcmRing::new(4);
        assert_eq!(ring.push(&[1.0, 2.0, 3.0, 4.0]), 4);
        ring.clear();
        assert_eq!(ring.read.load(Ordering::Relaxed), 0);
        assert_eq!(ring.push(&[5.0, 6.0]), 0);
        assert_eq!(ring.pop_into(&mut [0.0; 4]), 0);
        assert_eq!(ring.push(&[5.0, 6.0]), 2);
        let mut output = [0.0; 2];
        assert_eq!(ring.pop_into(&mut output), 2);
        assert_eq!(output, [5.0, 6.0]);
    }

    #[test]
    fn discard_queued_keeps_samples_published_afterwards_and_frees_their_slots() {
        let ring = PcmRing::new(4);
        assert_eq!(ring.push(&[1.0, 2.0, 3.0, 4.0]), 4);
        assert_eq!(ring.discard_queued(), 4);
        assert_eq!(ring.queued(), 0);
        assert_eq!(ring.push(&[5.0, 6.0, 7.0]), 3);
        let mut output = [0.0; 4];
        assert_eq!(ring.pop_into(&mut output), 3);
        assert_eq!(&output[..3], &[5.0, 6.0, 7.0]);
    }

    #[test]
    fn consumer_operations_honor_a_pending_clear() {
        let ring = PcmRing::new(8);
        assert_eq!(ring.push(&[1.0, 2.0]), 2);
        ring.clear();
        assert_eq!(ring.push(&[3.0, 4.0, 5.0, 6.0]), 4);
        assert_eq!(ring.queued(), 4);
        // Mono: remove one frame with a one-frame fade into the next.
        assert_eq!(ring.remove_front_crossfaded(1, 1, 1), 1);
        let mut output = [0.0; 3];
        assert_eq!(ring.pop_into(&mut output), 3);
        assert_eq!(output, [3.0 * 0.5 + 4.0 * 0.5, 5.0, 6.0]);
        assert_eq!(ring.push(&[7.0, 8.0]), 2);
        ring.clear();
        assert_eq!(ring.discard_queued(), 0);
    }

    #[test]
    fn remove_front_crossfaded_needs_the_fade_after_the_cut() {
        let ring = PcmRing::new(8);
        assert_eq!(ring.push(&[1.0, 1.0, 2.0, 2.0, 3.0, 3.0]), 6);
        // Stereo: removing two frames leaves one, too few for a two-frame fade.
        assert_eq!(ring.remove_front_crossfaded(2, 2, 2), 0);
        assert_eq!(ring.queued(), 6);
        assert_eq!(ring.remove_front_crossfaded(2, 1, 2), 2);
        let mut output = [0.0; 2];
        assert_eq!(ring.pop_into(&mut output), 2);
        assert_eq!(output, [2.0, 2.0]);
    }

    #[test]
    fn clear_keeps_samples_published_after_the_request() {
        let ring = PcmRing::new(4);
        assert_eq!(ring.push(&[1.0, 2.0]), 2);
        ring.clear();
        assert_eq!(ring.push(&[3.0, 4.0]), 2);
        let mut output = [0.0; 4];
        assert_eq!(ring.pop_into(&mut output), 2);
        assert_eq!(&output[..2], &[3.0, 4.0]);
        assert_eq!(ring.push(&[5.0, 6.0]), 2);
        assert_eq!(ring.pop_into(&mut output), 2);
        assert_eq!(&output[..2], &[5.0, 6.0]);
    }
}
