# Pegel, the menu bar app

Pegel switches output and input device, sets the volume, routes devices without a level control through
the driver, and sends the Mac's sound to AirPlay speakers. This page is the app without AirPlay sending;
that part is in [airplay.md](airplay.md).

## What it is built to

- **The menu is the system's.** A plain `NSStatusItem` with an `NSMenu`: the system draws the surface
  (glass), selection, section headers and key equivalents. Own views exist only where a menu item cannot do
  it: the sliders (`NSSlider`) and the switches (`NSSwitch`). The owner turned down a SwiftUI window with
  drawn controls for exactly this reason; do not go back to one.
- **The route is chosen for the user.** A device with its own level control becomes the default output
  directly. A device without one is entered as the driver's target and the proxy becomes the default output.
  Which it is, is asked from the device at run time (`kAudioHardwareServiceDeviceProperty_VirtualMainVolume`
  is settable or not), not from a list.
- **Never louder than before by surprise.** The level is remembered per target device and put back when
  that device is chosen again; a device routed through the driver for the first time starts at 20 %, and so
  does an AirPlay speaker. (A device with its own level control keeps the level it has.)
- German and English, by the system language: `L("Deutsch", "English")` in the code, no string files.
- Bundle ID `net.gerdan.Pegel`, `LSUIElement`, macOS 14.4 or later (for `NSMenuItem.subtitle`), arm64.

## Layout

    Pegel/
      Package.swift            SwiftPM, one executable target, no dependencies
      make-app.sh              builds, assembles and signs build/Pegel.app
      install-app.sh           make-app.sh, then installs /Applications/Pegel.app and starts it
      fetch-cliairplay.sh      downloads the pinned AirPlay sender into vendor/ (not in git)
      Sources/Pegel/
        main.swift             entry; the command line modes for checks (below)
        StatusMenu.swift       StatusMenuController: builds the menu, the item views, the preview mode
        AudioModel.swift       the state the menu shows and every action behind it (@MainActor)
        AudioSystem.swift      thin wrapper around Core Audio: devices, defaults, level, mute, listeners
        ProxyControl.swift     the driver's box protocol (see driver.md)
        DeviceStyle.swift      title, subtitle and symbol per device; the green; the round badge; the menu bar mark
        SystemSoundMenu.swift  operates the system's Sound menu through Accessibility (AirPlay, old way)
        SystemAudioTap.swift   captures the system's sound            ┐
        AirPlayReceivers.swift finds receivers (Bonjour)              │
        AirPlaySender.swift    one sender process                     ├ airplay.md
        AirPlayEngine.swift    the common timeline                    │
        AirPlayPairing.swift   pairing with a code, the keychain      ┘
      design/logo/             the app icon (Pegel.icon, Icon Composer format) and the drawings (README there)
      tests/                   stand-in sender and checks, see testing.md

## How the parts work together

- `StatusMenuController` owns an `AudioModel` and rebuilds the menu when the model's *signature* changes
  (the list of devices, what is active, AirPlay states). Level changes only update the slider views. The
  menu is also refreshed in `menuNeedsUpdate`.
- `AudioModel.refresh()` reads everything from Core Audio: the devices (the proxy itself, devices with
  transport AirPlay and Pegel's own capture device are left out of the list), the defaults, and whether the
  default output is the proxy; then the *active* output shown is the proxy's target.
- `selectOutput`: ends AirPlay sending first. For a device without a level control it sets the proxy's
  level to the remembered value (or 20 %), writes the target (`ProxyControl.setTarget`) and makes the proxy
  the default output and system output. Otherwise it makes the device the default directly.
- The level shown and set is that of the *control device*: the proxy when routing through it, else the
  default output. Mute likewise.
- **The proxy's target gone (undocking).** The proxy stays the default output when its target is
  unplugged, so the system does not move on and nothing is heard. `reconcileProxyTarget` (called from every
  `refresh`): with the proxy as output and its target missing for four seconds (a USB device can be late
  after waking), the app puts the proxy back to the level its target last played at, makes the built-in
  speakers the output (else a device with its own level, else any) and notes target and fallback
  (`outputToReturnTo`, `fallbackOutputUID`). When the target is back and the output is still that fallback,
  it selects the target again two seconds later, the usual way (level first). Choosing another output by
  hand ends the arrangement. A `--preview` instance does none of this.
- **The level of a target is only remembered while the target is there.** Otherwise the volume keys,
  pressed because nothing was heard, became the level the interface came back with (seen: 100 %).
- **After a restart of the audio service** (`kAudioHardwarePropertyServiceRestarted`) the model holds back
  remembering for a moment and puts the proxy's level back if it came up at 0 or 100 %. The driver stores
  its level itself since `4b0fc22`; this stays as a second line.
- **Start at login** is `SMAppService.mainApp`; it registers the app at the path it runs from, so it is
  switched on from the installed bundle (see "Build, run, look at it").

### UserDefaults (`net.gerdan.Pegel`)

| Key | What |
|---|---|
| `volumeByTargetUID` | level per device routed through the proxy |
| `airPlayViaSystem` | the switch "Über macOS schalten" |
| `airPlayVolumes` | level per AirPlay receiver (percent), by receiver ID |
| `localVolumeBeforeAirPlay` | the Mac's level while sending, to put back if the app ended without doing so |
| `airPlayClientID` | the identity used for pairing |
| `outputToReturnTo`, `fallbackOutputUID` | set while the app has moved the output to a fallback because the proxy's target was gone |
| `airPlayNames` | names last read from the system's Sound menu (only the old way) |

A binary started from `.build/` instead of the app bundle uses the domain `Pegel` instead.

## Pitfalls that were hit

- **While a menu is open the main dispatch queue stands still**, and so do `Task { @MainActor }` and
  timers in the default run loop mode. Anything that must reach the UI while the menu is open goes through
  `onMainRunLoop { … }` (`RunLoop.main.perform(inModes: [.common])` plus `CFRunLoopWakeUp`). Core Audio
  listeners are on their own queue (`AudioSystem.listen`), not on the main queue, for the same reason.
- **The app icon must be a `.icon` package, not a hand-made `.icns`**: since macOS 26 the system puts an
  icon that brings its own plate onto a grey plate of its own. See `Pegel/design/logo/README.md`.
- **A dark capsule over the menu bar mark is not Pegel's.** macOS draws its "Now Playing" capsule
  (accessibility identifier `live-activity-pill-com.apple.MediaRemoteUIService`, about 60 pt wide, also
  while a player is only paused) at the left end of the status items, and on macOS 27.2 it lies *over* the
  leftmost items instead of beside them. A newly installed app is the leftmost, so it hit Pegel; three test
  items put to its left were covered instead and Pegel's mark was white again. Find such an element by
  walking the accessibility tree of `com.apple.MenuBarAgent` (its windows hold every status item with
  position and size). Nothing in Pegel changes it.
- **No `item.state = .on`.** `menu.showsStateColumn = false` removes the check mark column; setting a state
  on any item brings it back. The active device is shown by the filled green badge, and
  `setAccessibilityValue` carries the state for VoiceOver.
- **Device names contain no-break spaces** (U+00A0), those from Core Audio and those from Bonjour. Names
  are normalised when read; compare only normalised names.
- `kAudioHardwareServiceDeviceProperty_VirtualMainVolume` needs `import AudioToolbox`.
- `open` returns error −600 when the app is started again right after an instance ended; wait a second.
- The app is `LSUIElement`: bring it forward with `NSApp.activate(ignoringOtherApps: true)` before an alert.

## Build, run, look at it

All commands on this page are run in `Pegel/`.

    swift build -c release --arch arm64       # the bare binary .build/out/Products/Release/Pegel, for the command line modes
    ./make-app.sh                 # build/Pegel.app, signed with the local Developer ID (ad hoc if there is none)
    ./install-app.sh              # the same, then installed as /Applications/Pegel.app and started
    ./install-app.sh --login-item # ... and registered to start at login

- **The app in use is `/Applications/Pegel.app`.** Only `install-app.sh` touches it: it ends the running
  Pegel, replaces the bundle, removes the one in `build/` (so only one `Pegel.app` exists on the Mac) and
  starts the installed app. No `sudo` is needed.
- `build/Pegel.app` from `make-app.sh` is a bundle for checks on the side. It has the same bundle ID and
  signature, hence the same permissions. Remove it when done (`rm -rf build/Pegel.app`): two bundles with
  one ID confuse `open -b` and Spotlight.
- The bundle says what it was built from:
  `defaults read /Applications/Pegel.app/Contents/Info PegelCommit` (a `+` marks uncommitted changes in
  `Pegel/`); the build number is the count of commits.
- **Start at login** belongs to the bundle's path: `/Applications/Pegel.app/Contents/MacOS/Pegel
  --login-item on | off | status`, or the switch in the menu.

**Replacing the running app** (it is the owner's daily tool, so check the state afterwards):

    pgrep -lf "Pegel.app/Contents/MacOS/cliairplay"      # any line: it is sending to a speaker right now
    ./install-app.sh
    osascript -e 'get volume settings'; ../build/padctl status

Ending it while it sends stops the sound on the speakers; it puts the Mac's level back on the way out.

Never `pkill -f`, never a broad pattern: other sessions run on the same Mac.

**Looking at the menu without a person.** `--preview <seconds>` opens the menu and prints
`PREVIEW_WINDOW <n>`; `screencapture -x -o -l <n> shot.png` takes exactly that window (the menu may be on
another display, so a screen region is not reliable). Wait about a second after the line before capturing,
else the picture is taken mid-fade. `--preview-receiver <name>` switches an AirPlay receiver on three
seconds in. Started with `open -n /Applications/Pegel.app --stdout <file> --args --preview 6` it is a second
instance with a second menu bar item for those seconds. A preview instance leaves the levels alone, but it
is a full instance otherwise: what is clicked or switched on in it happens.

    mkdir -p /tmp/pegel-shot
    .build/out/Products/Release/Pegel --preview 8 > /tmp/pegel-shot/preview.log &
    # wait for PREVIEW_WINDOW in preview.log, sleep 1, then:
    screencapture -x -o -l "$(awk '/PREVIEW_WINDOW/{print $2}' /tmp/pegel-shot/preview.log)" /tmp/pegel-shot/menu.png

The bare binary finds the sender as `vendor/cliairplay` in the current directory (or through
`PEGEL_CLIAIRPLAY`); started from elsewhere the menu says the sender program is missing. Keep logs and
pictures out of the repository: a picture of the menu shows the names of the devices at home.

**Command line modes:** `--devices` (the audio devices as the app sees them: default output and input, UID,
transport, level, the proxy's target), `--login-item on | off | status`, `--menu-icon <level 0-100 | none> <muted 0|1>
<file.png>` (the menu bar mark as a picture, enlarged), `--system-sound list | press "<entry>"`,
`--tap-capture <s> <file> [--mute]`,
`--airplay-test …` (all in `main.swift`, see [testing.md](testing.md)); `--preview …` (the app itself, in
`StatusMenu.swift`); without any, the app.

## Signing and permissions

- `make-app.sh` signs the sender (`--identifier net.gerdan.Pegel.cliairplay`) and then the app with the first
  "Developer ID Application" identity in the keychain, without a timestamp. It is not notarised: fine on
  the Mac that built it, not for handing to others.
- Permissions belong to the bundle ID and, for a Developer ID build, survive a rebuild:
  **System Audio Recording** (the capture), **Local Network** (finding and reaching speakers),
  **Accessibility** (only for "Über macOS schalten"). The system asks for each when it is first needed; the
  person answers, never a script.
- A bare binary started from a terminal is judged by the terminal's permissions: it has the terminal's
  Local Network access but not the app's System Audio Recording. That is why checks against real speakers
  use the bare binary with a file as source, and checks of the capture use the app bundle with a stand-in
  sender.

## The old settings app

`ProxyAudioDeviceSettings/` (Objective-C, from upstream) still builds with `build-local.sh` but is not
installed. Pegel is meant to replace it: target device is there, buffer size and device name are not yet
in the menu (`padctl buffer <n>` meanwhile).
