# Instructions for sessions in this repository

This checkout is a fork of `briankendall/proxy-audio-device`, branch **`mg/fixes`**: the audio driver with
local corrections, and **Pegel**, a menu bar app built on it (switch devices, volume, AirPlay sending).
[docs/fork.md](docs/fork.md) is the entry to everything: layout, the loop of work, the pages for driver,
app, AirPlay, testing and open work, and what went wrong before. Read it before any work and follow it.
Stay on `mg/fixes`.

What concerns the person and the Mac this is built for (who the owner is and how they work, the signing
identity, the audio hardware, the speakers at home and which of them may be used for tests, what is
installed and running, the history, what is open with them) is in `CLAUDE.local.md` in the repository's
root. Git ignores it; nothing from it goes into a commit, a tracked file or any text that leaves the Mac.
If the file is missing, this is another machine: ask the owner before touching audio devices or speakers.

## Rules

- **Never run `sudo`, never answer a permission prompt of the system.** Installing the driver, restarting
  `coreaudiod` and granting permissions are the owner's steps: give them the exact command or say what to
  click.
- **Sound is real here.** Read the output level before anything plays and after every restart of the audio
  service; test tones at −30 dBFS; real speakers get silence wherever the question allows it, and only the
  speakers named for tests. The rules are in [docs/testing.md](docs/testing.md).
- **Only your own processes.** End what you started by PID. `pkill -x Pegel` is the widest pattern
  allowed, never `pkill -f`: other sessions run on the same Mac.
- **Leave the Mac as it was:** default output and input, the driver's target, the level, one running Pegel,
  no leftover sender processes.
- **Say how a thing was checked.** An agent cannot hear: "the protocol shows" and "the owner heard" are
  different, and "not checked" is a valid result. Do not report sound as working from a log alone.
- **Commit before returning.** After a request is done, run the checks that fit (docs/testing.md), and
  commit what you changed, in English, saying what changed and how it was checked. Keep unrelated changes
  out. Do not amend or rewrite existing history. Existing commits end with a `Co-Authored-By:` line for the
  model that wrote them; keep doing what your harness asks for there.
- **Push only when the owner asks, never with force.** `origin` is the owner's public fork on GitHub,
  `upstream` the original. What is pushed is public for good: check for personal data first (skill
  `handover`). Do not open pull requests upstream unasked.
- **Keep the documentation true** in the same commit as the change; see "Keeping this true" in
  docs/fork.md. A session that starts here has nothing but these files.

## Skills

`.claude/skills/` holds the procedures that are easy to get wrong:

| Skill | For |
|---|---|
| `pegel-build-run` | building and signing Pegel, installing it into /Applications, start at login, a screenshot of the menu, reading its log |
| `airplay-check` | checking the AirPlay path: stand-in tests, real speakers without sound, injected faults, the capture |
| `driver-change` | changing the driver: build, regression tests, the install the owner runs, verifying and measuring |
| `handover` | ending a piece of work: which page to update, what goes into `CLAUDE.local.md`, the commit |

@docs/fork.md
