# Pegel

Menu bar app for this fork of Proxy Audio Device: switch output and input device, set the volume.

- Devices with their own volume control become the default output directly.
- Devices without one (for example a Scarlett 2i2) are routed through the proxy driver, so the
  volume keys keep working. The level is remembered per target device.
- AirPlay speakers are listed too: Pegel sends the Mac's sound to them itself, to several at once,
  each with its own level (see "AirPlay" below).
- The menu is a plain `NSMenu`: the system draws the surface, selection, section headers, slider and switch.

## Build and run

    ./make-app.sh            # builds and signs build/Pegel.app (arm64, macOS 14.4+)
    open build/Pegel.app

The driver is built with `../build-local.sh` and installed with `sudo ../tools/install-local.sh`
(`--verify` also checks that the volume survives a restart of coreaudiod).

## AirPlay

Pegel has two ways to play on AirPlay speakers; the switch "Über macOS schalten" in the menu chooses.

- **Sending itself (default):** Pegel captures everything the Mac plays and sends it to the speakers
  switched on in the menu, any number at once, in step, each with its own level, about half a second
  behind the Mac. The Mac's own output is silent meanwhile, and the volume keys move all speakers
  together. It needs the permissions "System Audio Recording" and "Local Network". HomePods and most
  speakers open to everyone on the network connect at once; an Apple TV wants a pairing with a code first.
  The sender is `cliairplay` from Music Assistant (<https://github.com/music-assistant/airplay-cli>,
  GPL-3.0), a separate program that `make-app.sh` puts into the bundle next to its licence.
- **Through macOS:** Pegel presses the entry in the system's Sound menu (it flashes open for a second)
  and the system does the rest: two seconds of delay, compensated for video, one level for all. It needs
  Accessibility access.

Log of the own sender: `~/Library/Logs/Pegel/airplay.log`.

## More

| | |
|---|---|
| How the app is built, pitfalls, looking at the menu from a script | [../docs/pegel.md](../docs/pegel.md) |
| The AirPlay path in detail: capture, sender protocol, timeline, pairing, limits | [../docs/airplay.md](../docs/airplay.md) |
| Checks (`tests/run-standin-tests.sh`, the `--airplay-test` mode) and what was checked so far | [../docs/testing.md](../docs/testing.md) |
| The driver | [../docs/driver.md](../docs/driver.md) |
| Everything else, starting point | [../docs/fork.md](../docs/fork.md) |
