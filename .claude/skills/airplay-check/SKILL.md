---
name: airplay-check
description: Check Pegel's own AirPlay sending without ears - the stand-in tests (no speaker, no sound), runs against real speakers with silence, injected faults (a halted sender, a halted Pegel), the system audio capture in the signed app, and how to read the engine's log. Use after any change to AirPlayEngine, AirPlaySender, AirPlayPairing, SystemAudioTap or the test modes, when a speaker drops out, plays late or out of step, when asked "teste AirPlay", "prüf den Gleichlauf", "warum setzt der Lautsprecher aus", or before telling the owner that AirPlay sending works.
---

# Checking the AirPlay path

Background: `docs/airplay.md` (how it works), `docs/testing.md` (every option, the recipes, what was found
so far). Read the rules there before anything touches a real speaker.

## 1. Always first: the stand-in tests

    Pegel/tests/run-standin-tests.sh

About a minute, no network traffic to any speaker, no sound. Eleven `PASS` lines and "All stand-in checks
passed." On a failure the folder with Pegel's and the stand-ins' logs is kept and named. This proves the
engine's arithmetic (same sample at the same time on every speaker, also after a late start or a halted
process) and the pairing flow. It proves nothing about a real receiver.

## 2. Real speakers, with silence

Only the speakers `CLAUDE.local.md` names for tests. Silence at level 5: nothing is heard, but the speaker
is taken for that time (it wakes, a session shows on it) and keeps that AirPlay level.

    P=$PWD/Pegel; B=$P/.build/out/Products/Release/Pegel
    python3 Pegel/tests/make_test_audio.py /tmp/pegel-audio
    PEGEL_CLIAIRPLAY=$P/vendor/cliairplay $B --airplay-test 1 --list
    PEGEL_CLIAIRPLAY=$P/vendor/cliairplay $B --airplay-test 40 --receiver "<A>" --receiver "<B>" \
        --stagger 3 --volume 5 --file /tmp/pegel-audio/silence.s16le.raw > /tmp/pegel-audio/run.log 2>&1
    grep -vE "playing elapsed|^found|capabilities|clock_ready|mrp path|latency lead|route protocol|^state" /tmp/pegel-audio/run.log

Use the bare binary: it has the terminal's Local Network access. If `--list` finds nothing, the terminal
lacks that permission (System Settings › Privacy & Security › Local Network): the owner's step.

| Line | Means |
|---|---|
| `started requested_unix_ms=X at_unix_ms=X` | the start was accepted for the planned time |
| `start moved by N ms` | the start was acknowledged late; that sender is started afresh (up to twice) |
| `REANCHOR shifted_frames=N` while playing, then "skipping as much" | the sender fell behind by N/44.1 ms and was put back: one gap on that speaker |
| `REANCHOR` in the last line before `stopped` | from shutting down, harmless |
| several `REANCHOR` in a row on one speaker | a correction that feeds on itself: a bug, stop and read `distribute` and `fillSilence` |
| `timeline corrected by +12 ms` once | first alignment. Repeated or large negative values: the source or the process stalls |
| `error code=connect_failed` | not reachable: network permission, wrong interface (`via <address>` in the "sender started" line), speaker asleep |
| `error code=auth_required` / `auth_failed` | wants pairing / the stored keys are not accepted |

For a long run start it in the background and do something else; twenty minutes found what forty seconds did not.

## 3. Inject a fault

During such a run:

    pid=$(pgrep -f "vendor/cliairplay.*<address of A>" | head -1); kill -STOP $pid; sleep 1; kill -CONT $pid   # one sender
    pid=$(pgrep -f "Release/Pegel --airplay-test" | head -1);      kill -STOP $pid; sleep 0.4; kill -CONT $pid # Pegel itself

Expected: one `REANCHOR` per halted sender, corrected, then quiet. A halt of Pegel below about 150 ms: nothing.
Signal only processes of your own run.

## 4. The capture, in the signed app

The bundle has the System Audio Recording permission, the bare binary does not. A stand-in takes the audio.
`make-app.sh` builds a bundle for this next to the installed app (same ID and signature, so the same
permission); remove it afterwards.

    (cd Pegel && ./make-app.sh)
    mkdir -p /tmp/pegel-cap; ip=<an unused address in the Mac's subnet>
    osascript -e 'get volume settings'                           # know level and mute before a tone plays
    open -n $P/build/Pegel.app --env PEGEL_CLIAIRPLAY=$P/tests/standin_sender.py --env STANDIN_DIR=/tmp/pegel-cap \
        --stdout /tmp/pegel-cap/pegel.log --stderr /tmp/pegel-cap/pegel.log \
        --args --airplay-test 9 --manual "StandIn@$ip:7000" --volume 10
    sleep 5; afplay /tmp/pegel-audio/tone.wav
    until ! pgrep -f "Pegel.app/Contents/MacOS/Pegel --airplay-test" >/dev/null; do sleep 1; done
    rm -rf Pegel/build/Pegel.app

`/tmp/pegel-cap/<ip>.raw` must then hold four seconds of 440 Hz (s16le stereo 44.1 kHz) with silence around
it and no jump between neighbouring samples above about 70; analyse it with a few lines of Python. No audio
at all: the permission is missing or was reset by a changed signature.

## 5. What you cannot conclude

Not that it sounds right, not that two rooms are in step by ear, not that the Mac itself is silent while
sending. Report those as "not checked, needs the owner" and ask for the one observation you need.

## Afterwards

No leftover processes (`pgrep -lf "cliairplay|standin_sender|airplay-test"`), the default output and level
as before, one Pegel running. Add what was found to "What was checked" in `docs/testing.md`, with the date
and how it was shown.
