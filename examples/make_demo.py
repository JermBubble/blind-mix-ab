"""Create an original 12-second pair: dry/punchy A and compressed/reverberant B."""
from array import array
import math
from pathlib import Path
import random
import wave

RATE = 48000
SECONDS = 12
random.seed(20261214)
dry = array('f')
chords = [(196, 246.94, 293.66), (164.81, 196, 246.94), (174.61, 220, 261.63), (146.83, 185, 220)]
for i in range(RATE * SECONDS):
    t = i / RATE
    chord = chords[min(3, int(t / 3))]
    beat = t % 0.5
    kick = 0.34 * math.exp(-beat * 28) * math.sin(2 * math.pi * (44 * beat + 2.8 * (1 - math.exp(-beat * 24))))
    hat_time = t % 0.25
    hat = random.uniform(-1, 1) * math.exp(-hat_time * 160) * 0.055
    pluck = math.exp(-(t % 0.375) * 5)
    pad = sum(math.sin(2 * math.pi * f * t) + 0.18 * math.sin(4 * math.pi * f * t) for f in chord) / 3
    side = math.sin(2 * math.pi * chord[1] * t + 0.35) * 0.025
    fade = min(1, t / 0.05, (SECONDS - t) / 0.15)
    value = (pad * 0.22 * pluck + kick + hat) * fade
    dry.extend([value + side * fade, value - side * fade])
wet = array('f', [0]) * len(dry)
for i, sample in enumerate(dry):
    value = sample
    for delay, amount in [(0.071, 0.21), (0.137, 0.16), (0.239, 0.1)]:
        n = i - int(delay * RATE) * 2
        if n >= 0:
            value += dry[n ^ 1] * amount
    wet[i] = math.tanh(value * 3.2) * 0.42
for name, samples in [('demo_mix_A.wav', dry), ('demo_mix_B.wav', wet)]:
    destination = Path(__file__).with_name(name)
    with wave.open(str(destination), 'wb') as audio:
        audio.setnchannels(2); audio.setsampwidth(3); audio.setframerate(RATE)
        data = bytearray()
        for sample in samples:
            n = max(-8388608, min(8388607, round(sample * 8388607)))
            data.extend(n.to_bytes(3, 'little', signed=True))
        audio.writeframes(data)
    print(destination)
