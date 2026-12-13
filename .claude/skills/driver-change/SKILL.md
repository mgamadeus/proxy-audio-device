---
name: driver-change
description: Change the Proxy Audio Device driver (proxyAudioDevice/, shared/) safely - build it signed, run the regression tests, hand the root install to the owner, verify the installed driver and measure load before and after. Use for any edit to the driver or padctl, for taking in an upstream pull request, when the volume jumps, the target device is wrong or sound stays away after a device change, and when asked "Treiber-Korrekturen", "Treiber bauen", "installier den Treiber", "miss die CPU-Last".
---

# Changing the driver

Background and the list of open corrections with places in the code: `docs/driver.md`. The driver runs
inside the audio system of the owner's Mac: a mistake is silence, noise at full level, or a crashing
`coreaudiod`. Small steps, one correction per commit, each with its proof.

## Before

    build/padctl status                                   # target and buffer now
    osascript -e 'output volume of (get volume settings)'
    top -l 12 -s 1 -stats pid,command,cpu | grep -E "coreaudiod|usbaudiod"   # if the change is about load: a minute, with a named source

`build/padctl` missing: the build line is in `docs/driver.md`.

## Change, build, test

    ./build-local.sh                          # BUILD SUCCEEDED twice, signatures verified
    bash tests/run-audio-wake-tests.sh        # "Audio wake recovery regression tests passed"
    bash tests/run-audio-latency-tests.sh     # "Audio latency regression tests passed"

- The IO path (`ProxyAudioDevice.cpp`, the two IOProcs and what they call) must not gain a lock, an
  allocation, a log call or a dispatch. The analysis lists the ones that are there already.
- Anything stored goes through `gPlugIn_Host->WriteToStorage`, never while `stateMutex` is held.
- The tests compile the driver's source with a test file; a new behaviour gets a test there if it can be
  simulated with callbacks.

## Install: the owner's step

You cannot install. Tell the owner what will happen (sound stops for a few seconds, twice with `--verify`;
every app loses its audio session for that moment) and give them the line to run in the session:

    ! sudo tools/install-local.sh --verify

Then check yourself, since the script's output may not reach you:

    cmp build/Build/Products/Release/ProxyAudioDevice.driver/Contents/MacOS/ProxyAudioDevice \
        /Library/Audio/Plug-Ins/HAL/ProxyAudioDevice.driver/Contents/MacOS/ProxyAudioDevice && echo "installed = built"
    build/padctl status
    osascript -e 'output volume of (get volume settings)'
    /usr/bin/log show --last 3m --predicate 'process == "coreaudiod"' --style compact | grep -i "proxy" | tail

If the target is not the owner's interface: `build/padctl set-output "<part of its name>"`, read it back.
Read the level before any sound plays after a restart of the audio service.

## Prove it

Each correction in `docs/driver.md` names its proof. Use that, and say plainly when the proof needs
something you cannot cause (a USB hub dropping out, sleep): "built, tests pass, not verified".
Load: same source, same length, before and after, one sentence about what else was playing.
The earlier corrections changed nothing measurable in load; do not promise a gain there.

## Upstream

    git fetch upstream
    git fetch upstream pull/<n>/head:pr-<n>    # a pull request
    git merge pr-<n>                           # on mg/fixes

Known conflict spots are in `docs/driver.md`. PR #80 is not to be merged whole. Do not open pull requests
upstream and do not push without the owner asking (`origin` is the owner's fork, `upstream` the original).

## Afterwards

Move the correction from "still open" to "what was done" in `docs/driver.md` with its result, note the
install in the history of `CLAUDE.local.md`, commit (skill `handover`).
