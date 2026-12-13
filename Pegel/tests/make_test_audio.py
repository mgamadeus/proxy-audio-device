#!/usr/bin/python3
"""Writes the test signals into a folder: raw PCM as the sender takes it (s16le, 44.1 kHz, stereo).

  noise.s16le.raw    3 s of white noise at about -20 dBFS; every sample differs, so two streams
                     can be compared sample by sample
  silence.s16le.raw  1 s of silence, for runs against real speakers that must not be heard
  tone.s16le.raw     4 s of 440 Hz at -30 dBFS
  tone.wav           the same tone, to play through the system (afplay) when the capture is checked
"""
import os
import math
import random
import struct
import sys
import wave

folder = sys.argv[1] if len(sys.argv) > 1 else "."
rate = 44100

generator = random.Random(1)
os.makedirs(folder, exist_ok=True)

noise = bytearray()
for _ in range(3 * rate):
    left = int(generator.uniform(-1, 1) * 5600)
    right = int(generator.uniform(-1, 1) * 5600)
    noise += struct.pack("<hh", left, right)
open(f"{folder}/noise.s16le.raw", "wb").write(noise)

open(f"{folder}/silence.s16le.raw", "wb").write(bytes(rate * 4))

amplitude = 32767 * 10 ** (-30 / 20)
tone = bytearray()
for n in range(4 * rate):
    value = int(amplitude * math.sin(2 * math.pi * 440 * n / rate))
    tone += struct.pack("<hh", value, value)
open(f"{folder}/tone.s16le.raw", "wb").write(tone)
with wave.open(f"{folder}/tone.wav", "wb") as file:
    file.setnchannels(2)
    file.setsampwidth(2)
    file.setframerate(rate)
    file.writeframes(bytes(tone))
