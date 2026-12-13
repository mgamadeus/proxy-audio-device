# Decisions and open work

State of 2026-12-13. Finished items are removed from the open lists; what they showed is in
[testing.md](testing.md) and in the page of the part.

## Decided

| What | Decision | By |
|---|---|---|
| Name of the app | Pegel | owner, 2026-12-13 |
| Surface | the system's own menu (`NSMenu`, glass, native slider and switch), not a drawn window | owner, 2026-12-13, after seeing a drawn one |
| Look | round badges, the active device in the app's own green; the first screenshot was approved | owner, 2026-12-13 |
| Where it lives | in this fork, folder `Pegel/` | recommended, built that way, not objected to |
| Languages | German and English by system language | recommended, built that way, not objected to |
| Driver first, then AirPlay | "driver corrections, then the quick AirPlay wins" | owner, 2026-12-13 |
| AirPlay | Pegel sends itself; switching through the system stays as an option | owner, 2026-12-13 |
| AirPlay sender | `cliairplay`, after comparing five projects | agent, on the owner's order to pick the best and build it |
| Upstream PR #80 | not merged as a whole | from the analysis |

## The owner still has to decide

1. **A fork on GitHub?** Until then nothing is pushed. If it becomes public: `net.gerdan.Pegel` is the
   owner's domain in the bundle ID; the tracked files are meant to hold no names of people or devices at
   home, no addresses and no identities. Check again before the first push (`git grep -i` for the names in
   `CLAUDE.local.md`), and tell the owner that every commit carries their name and e-mail as author.
2. **Pegel in `/Applications`?** It runs from `Pegel/build/Pegel.app`, and "start at login" points there.
   Every `make-app.sh` replaces that bundle.
3. **Retire upstream's settings app** once Pegel can set buffer size and device name.
4. **Handing Pegel to someone else** would need notarisation, a version scheme and an answer to shipping a
   GPL-3.0 helper in the bundle.

## Open: needs the owner's ears or hands

- Two real speakers with real audio: in step, the gap when one is corrected.
- Whether the Mac is silent while sending, and the volume keys in daily use.
- Pairing the Apple TV (never run against a real one).
- Sleep and wake while sending.
- The driver's race fixes: they show only when the USB hub of the display drops out.
- The problem this all started with: no sound after the subwoofer is switched on, cured only by
  re-plugging the interface. Not seen again since, not explained. The interface hangs on the display's USB
  hub; plugging it into the Mac directly is the first thing to try. When it happens:
  `sudo killall coreaudiod` instead of re-plugging, and read the driver's log lines
  (`/usr/bin/log show --last 10m --predicate 'process CONTAINS "Core Audio Driver"'`).

## Open: Pegel

In the order that seems most useful.

1. **Buffer size and device name in the menu** (or a small settings sheet), so the old settings app can go.
2. **Behaviour after sleep** while sending: the engine retries with growing pauses, untested.
3. **A setting for the AirPlay delay** (`delayMs`, now fixed at 500): lower for speech, higher for safety.
   Open with the owner: menu entry or a sheet, which steps. The sender wants at least 250 ms of lead.
4. **Say why a speaker is missing or failed** more precisely than one line under its name; an entry to
   forget a pairing.
5. **An own app icon and menu bar symbol**; a version number that moves (`make-app.sh` writes 0.1.0 / 1) and
   the commit the bundle was built from in its Info.plist, so the running app can be told apart.
6. From the first concept, not started: level meter of the active microphone, shortcuts for favourite
   devices, sample rate, a hint when the target device is gone.
7. Tighter sync (PTP) for two speakers in one room: needs a helper running as root. Only if the owner asks.

## Open: driver

Tables with place, expected gain, risk and effort are in [driver.md](driver.md). Small and safe first, each
with a measurement before and after:

1. Atomics for level, mute, rate; host calls outside `stateMutex`; `syslog` out of the IO path.
2. Ramp the level, fetch by the real frame count (no click on the volume keys).
3. Report the real latency.
4. Store the sample rate, offer only the target's rate.
5. Try a target buffer of 1024.
6. Tidy (deployment target, warnings, AppKit/Carbon, `os_log`).

Larger, in this order if at all: the property interface between app and driver (then `ProxyControl.swift`
and `padctl` follow); change of target with fade and a fallback list; keep the target running only while
sound comes; an IO path without mutexes.

## Not worth doing, and why

- The private AVFoundation API for AirPlay routing: needs entitlements that get a Developer ID binary killed.
- Removing the flash of the system menu on the system way: not possible there; it is the reason for the own
  sender.
- Merging PR #80 whole: seven conflicts, a default buffer of 64 frames, more locks in the IO path.
- Expecting the driver corrections to lower the load: the load is in the design (a second IO engine, a
  driver process that is itself a client), about 3–5 points of one core; measured before and after, no
  difference.
