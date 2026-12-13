#!/usr/bin/python3
"""Compares what two stand-in senders received: do the two speakers play the same audio at the same time?

  check_sync.py <folder> <address A> <address B> [--expect-shift]

A started first. Frame i of a stream is audible at its requested start + i / 44.1 ms, so B's
stream must equal A's from the frame that lies (start B - start A) later. Exit 0 when every
overlapping frame is identical. With --expect-shift A must also have reported a REANCHOR.
"""
import re
import sys

folder, first, second = sys.argv[1:4]
expect_shift = "--expect-shift" in sys.argv


def load(address):
    log = open(f"{folder}/{address}.log").read()
    start = int(re.search(r"started requested_unix_ms=(\d+)", log).group(1))
    shift = re.search(r"REANCHOR shifted_frames=(\d+)", log)
    return start, int(shift.group(1)) if shift else 0, open(f"{folder}/{address}.raw", "rb").read()


start_a, shift_a, a = load(first)
start_b, shift_b, b = load(second)
offset = (start_b - start_a) * 44.1
print(f"A: start {start_a}, shift {shift_a} frames, {len(a) // 4} frames")
print(f"B: start {start_b}, shift {shift_b} frames, {len(b) // 4} frames; {start_b - start_a} ms = {offset:.1f} frames after A")
if abs(offset - round(offset)) > 0.01:
    sys.exit("FAIL: the starts are not a whole number of frames apart")
offset = int(round(offset))
frames = min(len(a) // 4 - offset, len(b) // 4)
if frames < 44100:
    sys.exit("FAIL: less than a second of overlap")
if a[offset * 4:(offset + frames) * 4] != b[:frames * 4]:
    differing = sum(1 for i in range(frames) if a[(offset + i) * 4:(offset + i) * 4 + 4] != b[i * 4:i * 4 + 4])
    sys.exit(f"FAIL: {differing} of {frames} overlapping frames differ")
if expect_shift and shift_a == 0:
    sys.exit("FAIL: the late sender reported no shift")
print(f"PASS: all {frames} overlapping frames identical")
