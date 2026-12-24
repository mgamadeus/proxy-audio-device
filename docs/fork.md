# This fork: the driver and how to work on it

A fork of `briankendall/proxy-audio-device`: a virtual output device that gives the volume keys to audio interfaces without a level
control, with corrections on top of upstream. The menu bar app **Pegel**, which grew here, has had its own repository since
2026-12-25: [mgamadeus/pegel](https://github.com/mgamadeus/pegel) (`~/Development/Apps/Pegel` on the owner's Mac). It talks to the driver through the protocol in
[driver.md](driver.md); a change of that protocol concerns both.

[driver.md](driver.md) holds how the driver works, its configuration, what the fork changed, the analysis, build, test, install,
measuring and the open work. Read it before any change.

## Layout

    proxyAudioDevice/            the driver (C++), one large file plus helpers
    shared/                      AudioDevice wrapper, used by driver and tools
    ProxyAudioDeviceSettings/    upstream's settings app (Objective-C); built, not installed
    proxyAudioDevice.xcodeproj   driver and settings app
    tests/                       driver regression tests (simulated callbacks)
    tools/padctl.cpp             command line configuration of the driver
    tools/install-local.sh       installs the built driver (root)
    build-local.sh               builds driver and settings app for this Mac
    CLAUDE.local.md              the owner's and this Mac's particulars; not in git
    build/                       products; not in git

## Branches and remotes

- Work is on **`mg/fixes`**. `master` is upstream's. `pr-<n>` are upstream pull requests as fetched.
- `origin` is the owner's fork on GitHub (public), `upstream` the original. **Push when the owner asks**, never with force. Nothing
  of this fork has been offered upstream.

## The loop

1. Read driver.md, and `CLAUDE.local.md` for the state of the Mac.
2. Change the code, `./build-local.sh`, then both scripts in `tests/`.
3. Hand the owner the install command (skill `driver-change`); it needs `sudo` and interrupts all sound.
4. Bring driver.md in line in the same commit: what changed, how it was checked, what was not. Commits small, in English.
   What concerns the owner's Mac, home or accounts goes into `CLAUDE.local.md`, never into a tracked file.

## What went wrong, and what it taught

- **A quiet phase is not a measurement.** A first statement that the old audio tool "now runs efficiently"
  came from ten seconds; over a minute the load jumped between 10 and 70 %. Measure long, name the source.
- **A comparison with the old software half removed is worthless.** Its driver stayed loaded after the app
  was closed and took part in every "without it" run.
- **The driver chose its own target once** (the display's speakers) and a whole measurement ran on the
  wrong device. Set the target explicitly, read it back.
- **A clone in the wrong place.** The owner keeps an order in their development folder; forks belong where
  the other forks are. Look before creating anything outside this repository.
