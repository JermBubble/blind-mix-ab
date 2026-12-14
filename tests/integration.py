"""Exercise the compiled app's exact preparation and playback renderer offline."""
from array import array
import hashlib
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
BINARY = os.environ.get('BLIND_MIX_BINARY', str(ROOT / 'Blind Mix AB.app/Contents/MacOS/BlindMixAB'))
FFMPEG = os.environ.get('BLIND_MIX_TEST_FFMPEG')


def wav(path, rate=48000, channels=2, seconds=1, amplitude=0.1, impulse=False):
    samples = array('f')
    for i in range(round(rate * seconds)):
        value = (0.5 if i == rate else 0) if impulse else amplitude * math.sin(2 * math.pi * 997 * i / rate)
        samples.extend([value] * channels)
    fmt = struct.pack('<HHIIHH', 3, channels, rate, rate * channels * 4, channels * 4, 32)
    body = b'WAVEfmt ' + struct.pack('<I', 16) + fmt + b'data' + struct.pack('<I', len(samples) * 4) + samples.tobytes()
    path.write_bytes(b'RIFF' + struct.pack('<I', len(body)) + body)


class IntegrationTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.folder = Path(self.temporary.name)
        self.a = self.folder / "Mix A ' original.wav"
        self.b = self.folder / 'Mix B.wav'

    def prepare(self, path):
        result = subprocess.run([BINARY, '--prepare', str(path)], capture_output=True, text=True, timeout=45)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def render(self, mode, match='off', start=0, duration=0.2):
        path = self.folder / ('render-%s-%s.wav' % (mode, match))
        result = subprocess.run([BINARY, '--render', str(self.a), str(self.b), str(mode), match, str(start), str(duration), str(path)], capture_output=True, text=True, timeout=45)
        self.assertEqual(result.returncode, 0, result.stderr)
        data = path.read_bytes()
        self.assertEqual(data[:4], b'RIFF')
        samples = array('f'); samples.frombytes(data[44:])
        return samples

    def test_48k_preparation_and_immutable_input(self):
        wav(self.a, seconds=2)
        before = hashlib.sha256(self.a.read_bytes()).hexdigest()
        result = self.prepare(self.a)
        self.assertEqual(result['frames'], 96000)
        self.assertEqual(result['rate'], 48000)
        self.assertEqual(result['waveform_points'], 600)
        self.assertEqual(hashlib.sha256(self.a.read_bytes()).hexdigest(), before)

    def test_high_quality_resampling_frames(self):
        for rate in [44100, 96000, 192000]:
            with self.subTest(rate=rate):
                wav(self.a, rate=rate, channels=1, seconds=2)
                result = self.prepare(self.a)
                self.assertEqual(result['frames'], 96000)
                self.assertAlmostEqual(result['peak'], 0.1, delta=0.0002)

    def test_mono_stereo_matching_uses_playback_loudness(self):
        wav(self.a, channels=1, seconds=2)
        wav(self.b, channels=2, seconds=2)
        mono = self.prepare(self.a)
        stereo = self.prepare(self.b)
        self.assertAlmostEqual(mono['lufs'], stereo['lufs'], delta=0.01)

    def test_actual_matched_audio_levels(self):
        wav(self.a, seconds=2, amplitude=0.2)
        wav(self.b, seconds=2, amplitude=0.1)
        a = self.render(0, match='on', start=0.5)
        b = self.render(1, match='on', start=0.5)
        self.assertLess(max(abs(x - y) for x, y in zip(a[2000:], b[2000:])), 0.00001)

    def test_both_is_half_weight_sum(self):
        wav(self.a, amplitude=0.2)
        wav(self.b, amplitude=0.1)
        a, b, both = self.render(0), self.render(1), self.render(2)
        self.assertLess(max(abs(z - (x + y) / 2) for x, y, z in zip(a[2000:], b[2000:], both[2000:])), 0.00001)

    def test_cross_sample_rate_impulses_are_time_aligned(self):
        wav(self.a, rate=44100, channels=1, seconds=2, impulse=True)
        wav(self.b, rate=48000, channels=2, seconds=2, impulse=True)
        a = self.render(0, start=0.98, duration=0.05)
        b = self.render(1, start=0.98, duration=0.05)
        ia = max(range(len(a) // 2), key=lambda i: abs(a[2 * i]))
        ib = max(range(len(b) // 2), key=lambda i: abs(b[2 * i]))
        self.assertLessEqual(abs(ia - ib), 1)
        self.assertLessEqual(abs(ia - 960), 1)

    def test_output_headroom_with_float_overs(self):
        wav(self.a, amplitude=2)
        wav(self.b, amplitude=2)
        for mode in [0, 1, 2, 3]:
            with self.subTest(mode=mode):
                result = self.render(mode)
                self.assertLessEqual(max(map(abs, result)), 0.89126)

    def test_invalid_and_empty_audio_fail_cleanly(self):
        for data in [b'not audio', None]:
            if data is None: wav(self.a, seconds=0)
            else: self.a.write_bytes(data)
            result = subprocess.run([BINARY, '--prepare', str(self.a)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 1)
            self.assertNotIn('Traceback', result.stderr)

    def test_mp3_gapless_preparation(self):
        if not FFMPEG: self.skipTest('Set BLIND_MIX_TEST_FFMPEG for MP3 encoding fixtures')
        wav(self.a, rate=44100, channels=1, seconds=2)
        mp3 = self.folder / 'Encoded mix.mp3'
        result = subprocess.run([FFMPEG, '-hide_banner', '-nostdin', '-loglevel', 'error', '-y', '-i', str(self.a), '-codec:a', 'libmp3lame', '-q:a', '2', str(mp3)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        prepared = self.prepare(mp3)
        self.assertEqual(prepared['frames'], 96000)
        self.assertIsNotNone(prepared['lufs'])


if __name__ == '__main__': unittest.main(verbosity=2)
