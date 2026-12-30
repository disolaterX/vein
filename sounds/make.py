"""Makes the three sounds: start rises, stop falls, fail repeats one low note. Usage: python3 make.py"""
import math
import pathlib
import struct
import wave

RATE = 48000
LOW, HIGH, DEEP = 293.66, 440.0, 220.0
GAP, LENGTH = 0.09, 0.36


def knock(hz, t):
    if t < 0:
        return 0
    partials = ((1, 1, 15), (2, 0.3, 22), (4, 0.2, 60))
    return min(t / 0.004, 1) * sum(size * math.exp(-t * fade) * math.sin(2 * math.pi * hz * n * t) for n, size, fade in partials)


for name, first, second in (("start", LOW, HIGH), ("stop", HIGH, LOW), ("fail", DEEP, DEEP)):
    times = [i / RATE for i in range(int(RATE * LENGTH))]
    sound = [(0.75 * knock(first, t) + knock(second, t - GAP)) * min((LENGTH - t) / 0.05, 1) for t in times]
    top = max(map(abs, sound))
    with wave.open(str(pathlib.Path(__file__).with_name(f"{name}.wav")), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(b"".join(struct.pack("<h", round(x / top * 0.7 * 32767)) for x in sound))
