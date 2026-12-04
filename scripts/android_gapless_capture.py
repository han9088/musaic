"""Measure silent samples where the two Android test tones meet."""
from array import array
import math
from pathlib import Path
import subprocess
import threading


class GaplessCapture:
    def __init__(self, device: str, directory: Path):
        self.device = device
        self.recording = directory / 'gapless.wav'
        self.process = None
        self.timer = None
        self.lock = threading.Lock()

    def start(self):
        with self.lock:
            if self.process is None:
                self.process = subprocess.Popen([
                    'scrcpy', '-s', self.device, '--no-window', '--no-video', '--no-control',
                    '--no-playback', '--audio-source=playback', '--audio-dup',
                    '--audio-codec=raw',
                    f'--record={self.recording}',
                ])
                self.timer = threading.Timer(8, self.stop)
                self.timer.start()

    def stop(self):
        with self.lock:
            if self.process is not None and self.process.poll() is None:
                self.process.terminate()
                try:
                    self.process.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    self.process.kill()
                    self.process.wait()

    def close(self):
        if self.timer is not None:
            self.timer.cancel()
        self.stop()
        if self.process is not None:
            self.process.wait(timeout=10)

    def verify(self):
        if self.process is None:
            raise RuntimeError('Android playback capture did not start')
        self.process.wait(timeout=15)
        if not self.recording.is_file() or self.recording.stat().st_size <= 44:
            raise RuntimeError('Android playback capture contained no samples')
        data = subprocess.check_output(['ffmpeg', '-v', 'error', '-i', str(self.recording), '-t', '8',
                                       '-f', 's16le', '-ar', '48000', '-ac', '1', '-'])
        samples = array('h', data)
        # Ten milliseconds contain exactly 6 or 12 cycles of the fixture tones.
        size = 480
        tones = []
        for hz in (600, 1200):
            phase = [2 * math.pi * hz * i / 48000 for i in range(size)]
            tones.append(([math.sin(v) for v in phase], [math.cos(v) for v in phase]))
        labels = []
        for start in range(0, len(samples) - size + 1, size):
            block = samples[start:start + size]
            energy = sum(s * s for s in block)
            label = None
            if energy:
                for hz, (sine, cosine) in zip((600, 1200), tones):
                    re = sum(s * c for s, c in zip(block, cosine))
                    im = sum(s * v for s, v in zip(block, sine))
                    if 2 * (re * re + im * im) > 0.85 * size * energy:
                        label = hz
                        break
            labels.append(label)
        # Require 300 ms of each tone to distinguish the fixture from other sounds.
        def first_run(hz, start):
            for i in range(start, len(labels) - 29):
                if all(v == hz for v in labels[i:i + 30]):
                    return i
            raise RuntimeError(f'Could not identify the {hz} Hz tone in Android playback capture')

        first = first_run(600, 0)
        right = first_run(1200, first + 30)
        left = max(i for i in range(first, right) if labels[i] == 600)
        peak = min(max(map(abs, samples[i * size:(i + 1) * size])) for i in (left, right))
        run = longest = 0
        for sample in samples[left * size:(right + 1) * size]:
            run = run + 1 if abs(sample) <= 0.03 * peak else 0
            longest = max(run, longest)
        ms = longest / 48
        print(f'Android PCM 600 -> 1200 Hz: longest near-silent run {ms:.3f} ms '
              f'({longest} samples at 48 kHz).', flush=True)
        if right - left > 2 or ms >= 1:
            raise RuntimeError('Discontinuity at the Android PCM track boundary')
