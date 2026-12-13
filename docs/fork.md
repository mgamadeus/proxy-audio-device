# This fork: the driver, Pegel, and how to work on them

A fork of `briankendall/proxy-audio-device` that grew a menu bar app. Two things live here:

- **the driver** "Proxy Audio Device", a virtual output device that gives the volume keys to audio
  interfaces without a level control, with corrections on top of upstream;
- **Pegel**, a menu bar app that switches output and input device, sets the volume, routes such interfaces
  through the driver by itself, and sends the Mac's sound to AirPlay speakers.

Read this page before any work, then the page for the part you touch.

| Page | Holds |
|---|---|
| [driver.md](driver.md) | how the driver works, its configuration protocol, what the fork changed, the analysis with every finding, build/test/install, measuring |
| [pegel.md](pegel.md) | what the app is built to, its parts, pitfalls of menus, build/run/replace, looking at the menu, signing and permissions |
| [airplay.md](airplay.md) | the capture, the sender and its protocol, the timeline that keeps speakers in step, pairing, the system way, limits |
| [testing.md](testing.md) | every check and how to read it, the stand-in sender, recipes, the rules for a real Mac and a real home, what was checked |
| [roadmap.md](roadmap.md) | decisions taken, what is open and in which order, what the owner still has to decide |
| [research/airplay-senders/](research/airplay-senders/README.md) | the comparison of open-source AirPlay senders and the five reports |

## Layout

    proxyAudioDevice/            the driver (C++), one large file plus helpers
    shared/                      AudioDevice wrapper, used by driver and tools
    ProxyAudioDeviceSettings/    upstream's settings app (Objective-C); built, not installed, to be replaced by Pegel
    proxyAudioDevice.xcodeproj   driver and settings app
    tests/                       driver regression tests (simulated callbacks)
    tools/padctl.cpp             command line configuration of the driver
    tools/install-local.sh       installs the built driver (root)
    build-local.sh               builds driver and settings app for this Mac
    Pegel/                       the menu bar app (Swift package), its build and install scripts and its tests
    docs/                        this documentation
    .claude/                     settings and skills for agent sessions in this folder
    CLAUDE.md                    what a session reads first
    CLAUDE.local.md              the owner's and this Mac's particulars; not in git
    build/, Pegel/build/, Pegel/.build/, Pegel/vendor/     products and downloads; not in git

## Branches and remotes

- Work is on **`mg/fixes`**. `master` is upstream's. `pr-<n>` are upstream pull requests as fetched.
- `origin` is the owner's fork on GitHub (public, like every fork of a public repository), `upstream` is
  `briankendall/proxy-audio-device`. `mg/fixes` tracks `origin/mg/fixes`. **Push when the owner asks**, never
  with force; what is pushed is public for good. Nothing of this fork has been offered upstream.
- Commits are small and say what changed and how it was checked, in English.

## The loop

1. Read the page for the part, and `CLAUDE.local.md` for the state of the Mac.
2. Change the code. Build:
   - driver: `./build-local.sh`, then both scripts in `tests/`;
   - Pegel: `cd Pegel && swift build -c release --arch arm64` while working, `./make-app.sh` for a bundle
     to check, `./install-app.sh` to put it into use (`/Applications/Pegel.app`).
3. Check with what can be read: `Pegel/tests/run-standin-tests.sh`, the recipes in testing.md, a screenshot
   of the menu. State what was checked and what was not.
4. Pegel: install it when the change should reach the owner (pegel.md). Driver: hand the
   owner the install command; it needs `sudo` and interrupts all sound.
5. Bring the documentation in line (below) and commit.

## Keeping this true

The documentation is the hand-over: a session that starts here has nothing else.

- A change of behaviour changes the page that describes it, in the same commit.
- Something tried and its result, also a failure, goes into testing.md ("What was checked") or into the
  limits of the page concerned. Say how it was checked; "by ear, by the owner" and "by the protocol" are
  different kinds of proof.
- A decision of the owner goes into roadmap.md with its date; finished items leave the open list.
- What concerns the owner's Mac, home or accounts goes into `CLAUDE.local.md`, never into a tracked file:
  names of devices and people, addresses, the signing identity, the history of what was done on the machine.
- A recurring procedure that needed explaining becomes, or updates, a skill in `.claude/skills/`.

## What went wrong, and what it taught

- **A quiet phase is not a measurement.** A first statement that the old audio tool "now runs efficiently"
  came from ten seconds; over a minute the load jumped between 10 and 70 %. Measure long, name the source.
- **A comparison with the old software half removed is worthless.** Its driver stayed loaded after the app
  was closed and took part in every "without it" run.
- **The driver chose its own target once** (the display's speakers) and a whole measurement ran on the
  wrong device. Set the target explicitly, read it back.
- **A clone in the wrong place.** The owner keeps an order in their development folder; forks belong where
  the other forks are. Look before creating anything outside this repository.
- **"A few days" for a fork was wrong by an order of magnitude.** Estimates for agent work: hours.
- **A drawn SwiftUI menu was rejected.** Native controls, the system's surface.
- **A correction that looked right on paper oscillated against the real sender**: leaving audio out for a
  late sender starved it again, because what was queued for it was only drained when new audio came. It
  showed only when a real sender process was halted. Test corrections against the real thing, with a fault
  injected, not only against the stand-in.
- **A long run found what short ones did not**: after twenty minutes a stall of a few hundred milliseconds
  showed that silence was put on top of audio that was only waiting. Leave a long run going while doing
  something else.
- **Background agents without network access wrote confident reports about what they could not try.** Four
  of five had no Local Network permission. Check first that the thing an agent is to test is reachable from
  where it runs.
