#!/usr/bin/python3
"""Stands in for cliairplay in checks that need no speaker and make no sound.

Pegel starts this instead of the real sender when PEGEL_CLIAIRPLAY points here. It speaks the
sender's status protocol and writes the PCM it is fed to a file, so a check can compare what
each "speaker" would have played.

Environment:
  STANDIN_DIR        where to write <receiver address>.raw (the stream as heard: frame i is
                     audible at the requested start + i / 44.1 ms), <address>.log (status lines)
                     and <address>.args (the command lines it was started with)
  STANDIN_LATE_MS    with STANDIN_LATE_IP=<receiver address>: this receiver handles START that
                     much too late and then does what cliairplay does: pad silence up to
                     now + 600 ms and report REANCHOR
  STANDIN_AUTH_FAIL  set: turn down the keys given with --auth, as a receiver that was reset

With --pair-setup it plays the pairing dialogue; the right code is 1234.
"""
import os
import sys
import threading
import time

args = sys.argv[1:]
directory = os.environ.get("STANDIN_DIR", "/tmp")
address = args[-1] if args else "unknown"


def path(suffix):
    return os.path.join(directory, address + suffix)


if "--pair-setup" in args:
    print("[HAP] Starting HomeKit pair-setup (PIN)...", file=sys.stderr, flush=True)
    time.sleep(0.3)
    print("Enter the PIN shown on the device:", file=sys.stderr, flush=True)
    code = sys.stdin.readline().strip()
    if code == "1234":
        print("CREDENTIALS: " + "AB" * 96, flush=True)
        sys.exit(0)
    print("Pairing failed.", file=sys.stderr, flush=True)
    sys.exit(1)

with open(path(".args"), "a") as record:
    record.write(" ".join(args) + "\n")
log = open(path(".log"), "a")


def say(text):
    line = "[STATUS] " + text
    print(line, file=sys.stderr, flush=True)
    log.write(line + "\n")
    log.flush()


if os.environ.get("STANDIN_AUTH_FAIL") and "--auth" in args:
    say('error code=auth_failed http=470 detail="pair-verify failed"')
    sys.exit(1)

fifo = args[args.index("--cmdpipe") + 1]
out = open(path(".raw"), "wb")
late = int(os.environ.get("STANDIN_LATE_MS", "0")) if os.environ.get("STANDIN_LATE_IP") == address else 0
lock = threading.Lock()
written = 0
say("connected")


def commands():
    global written
    fd = os.open(fifo, os.O_RDONLY)
    pending = b""
    requested = 0
    while True:
        data = os.read(fd, 4096)
        if not data:
            time.sleep(0.02)
            continue
        pending += data
        while b"\n" in pending:
            raw, pending = pending.split(b"\n", 1)
            line = raw.decode()
            if line.startswith("START_UNIX_MS="):
                requested = int(line.split("=")[1])
            elif line == "ACTION=START":
                if late:
                    time.sleep(late / 1000)
                now = int(time.time() * 1000)
                say(f"started requested_unix_ms={requested} at_unix_ms={requested} now_ms={now}")
                with lock:
                    head = requested + written / 4 / 44.1  # when the next frame would be heard
                    if late and head < now + 600:
                        pad = int((now + 600 - head) * 44.1)
                        out.write(bytes(pad * 4))
                        written += pad * 4
                        say(f"REANCHOR shifted_frames={pad} total_shifted_frames={pad} sample_rate=44100")
            elif line.startswith("VOLUME="):
                say("volume_command " + line)
            elif line == "ACTION=STOP":
                with lock:
                    out.flush()
                say("stopped")
                os._exit(0)


threading.Thread(target=commands, daemon=True).start()
first = True
while True:
    data = sys.stdin.buffer.read1(65536)
    if not data:
        break
    with lock:
        out.write(data)
        written += len(data)
    if first:
        first = False
        say("audio buffered_ms=10")
