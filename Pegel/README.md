# Pegel

Menu bar app for this fork of Proxy Audio Device: switch output and input device, set the volume.

- Devices with their own volume control become the default output directly.
- Devices without one (for example a Scarlett 2i2) are routed through the proxy driver, so the
  volume keys keep working. The level is remembered per target device.
- The menu is a plain `NSMenu`: the system draws the surface, selection, section headers, slider and switch.

## Build and run

    ./make-app.sh            # builds and signs build/Pegel.app (arm64, macOS 14.4+)
    open build/Pegel.app

`build/Pegel.app/Contents/MacOS/Pegel --preview 4` opens the menu for four seconds and prints its
screen region, for a screenshot with `screencapture -R`.

The driver is built with `../build-local.sh` and installed with `sudo ../tools/install-local.sh`
(`--verify` also checks that the volume survives a restart of coreaudiod).

## AirPlay (checked 2026-12-13, macOS 27.2)

AirPlay receivers are not Core Audio devices until the system has selected one, also not while the
Sound settings are open. What was tried:

- `AVOutputDeviceDiscoverySession` / `AVOutputContext` (the private API Control Center uses) return
  nothing without the entitlements `com.apple.avfoundation.allow-system-wide-context`,
  `allows-access-to-device-list` and `allows-set-output-device`. A Developer ID binary signed with
  them is killed at launch (exit 137), so this route is closed while SIP is on.
- Bonjour (`dns-sd -B _airplay._tcp`) lists the receivers by name without any permission.

Pegel therefore operates the system's own Sound menu through Accessibility (`SystemSoundMenu.swift`):
it presses the menu bar item `com.apple.menuextra.sound` (owned by `com.apple.MenuBarAgent` on macOS 27),
reads the entries `sound-device-<name>` in the Control Center window and presses the wanted one. The
system menu opens for about a second while this runs. Entries that are not local Core Audio devices are
shown as AirPlay. Pegel needs Accessibility access for this. If "Sound" is not shown in the menu bar,
Pegel opens Control Center instead (`com.apple.menuextra.controlcenter`), presses `controlcenter-airplay`
there and finds the same entries; that takes about two seconds instead of one.

    build/Pegel.app/Contents/MacOS/Pegel --system-sound list
    build/Pegel.app/Contents/MacOS/Pegel --system-sound press "<entry name>"

Not done: sending AirPlay ourselves from audio captured at the proxy device (a project of its own,
with about two seconds of delay).
