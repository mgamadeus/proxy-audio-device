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

`build/Pegel.app/Contents/MacOS/Pegel --preview 4` opens the menu for four seconds and prints the number
of its window (`PREVIEW_WINDOW <n>`), for a screenshot with `screencapture -l <n>`.

The driver is built with `../build-local.sh` and installed with `sudo ../tools/install-local.sh`
(`--verify` also checks that the volume survives a restart of coreaudiod).

## AirPlay

Pegel has two ways to play on AirPlay speakers. The switch "Über macOS schalten" in the menu chooses.

### Sending itself (default)

Pegel captures everything the Mac plays and sends it to the speakers that are switched on in the
menu: any number at once, in step, each with its own level.

    system audio ── process tap (SystemAudioTap) ── AirPlayEngine ──┬── cliairplay ── speaker 1
                    44.1 kHz s16le stereo           one timeline    ├── cliairplay ── speaker 2
                                                                     └── …

- **Sender:** one `cliairplay` process per speaker, from Music Assistant
  (<https://github.com/music-assistant/airplay-cli>, GPL-3.0, a separate program). `fetch-cliairplay.sh`
  downloads the pinned release and checks its SHA-256; `make-app.sh` puts it into the app bundle next to
  its licence. PCM goes to its stdin, commands (`START_UNIX_MS`, `ACTION=START|STOP`, `VOLUME`) to a named
  pipe, and it reports `[STATUS] …` lines (`AirPlaySender.swift`).
- **In step:** the engine keeps one timeline: sample `n` of the capture is audible at
  `origin + n / 44100 + delay`. Every sender is started with the time that follows from the sample it
  is fed first, on a 10 ms grid, so the start times are whole milliseconds and a speaker can join
  while others play. A difference between the capture's sample clock and the wall clock is corrected
  for all senders together, in a quiet moment.
- **Delay:** 500 ms between the Mac and the speakers (`AirPlayEngine.delayMs`). That is far less than the
  two seconds of the system's AirPlay, but there is no compensation: video runs ahead of the sound by
  that much.
- **Silence:** the capture delivers nothing while no program plays, so the engine fills the timeline
  with silence itself. It holds back when it was Pegel that stood still for a moment: then the
  captured audio is only waiting to be taken, and it fits into the 500 ms of lead.
- **The Mac's own output** is silent while a speaker is connected (the tap mutes it). The volume keys
  and the slider at the top then move all speakers together, relative to where the Mac's level was;
  that level is put back when sending ends. Choosing a local output ends sending.
- **Timing over NTP**, not PTP: no privileged ports, no helper running as root, and UDP 319/320 stay
  free for the system's own AirPlay. For rooms this is close enough; a stereo pair would need PTP.
- **Permissions:** "System Audio Recording" (the capture) and "Local Network" (finding and reaching
  the speakers). Without the second one the list stays empty.
- **Which speakers work:** those that accept AirPlay 2 without pairing, i.e. HomePods and most
  speakers with "everyone on the same network", connect at once. Apple TVs and Macs want a pairing
  first; they are listed with "Kopplung mit Code nötig". Choosing one makes it show a code, Pegel asks
  for it and keeps the keys in the login keychain (`AirPlayPairing.swift`, service
  `net.gerdan.Pegel.airplay`). This has only been run against a stand-in so far, not against a real
  Apple TV. A Mac whose AirPlay Receiver is set to "Current User" refuses pairing altogether.
- **When a speaker falls behind:** if a sender cannot keep its plan (a start acknowledged too late,
  a stall on the network) it pads silence and reports by how many samples it now plays later. The
  engine leaves out as much audio for that speaker, which puts it back in step with the others.
- Log: `~/Library/Logs/Pegel/airplay.log`.

Checks without the menu (the development build has the Local Network access of the terminal it is
started from):

    swift build -c release --arch arm64
    PEGEL_CLIAIRPLAY=$PWD/vendor/cliairplay .build/out/Products/Release/Pegel --airplay-test 1 --list
    PEGEL_CLIAIRPLAY=$PWD/vendor/cliairplay .build/out/Products/Release/Pegel --airplay-test 8 \
        --receiver "<name>" [--receiver "<name>" --stagger 2] --volume 10 --file tone.s16le.raw
    build/Pegel.app/Contents/MacOS/Pegel --tap-capture 4 out.raw      # the capture alone

Further switches of `--airplay-test`: `--manual <name>@<ip>:<port>` (a receiver without Bonjour, for a
stand-in sender given with `PEGEL_CLIAIRPLAY`), `--manual-flags 0x200` (it wants pairing),
`--pair <name>` / `--unpair <name>` (the code is asked for on the terminal), `--volume-at <s>:<%>`,
`--delay <ms>`.

`PEGEL_AIRPLAY_FILE=<raw PCM>` makes the app send a file instead of the system audio,
`PEGEL_CLIAIRPLAY_ARGS` adds arguments to the sender (e.g. `--debug 5`), `PEGEL_HIDE_RECEIVERS="A,B"`
leaves receivers out of the menu (for screenshots).

Checked on 2026-12-13 (macOS 27.2.1), by what the protocol shows, not by ear:

| What | Result |
|---|---|
| HomePod (AudioAccessory6,1, software 27.2) | connects in about 0.7 s, AirPlay 2 with transient pairing, start acknowledged at the requested time |
| Third-party AirPlay 2 streamer (model 851N) | same |
| Both together, the second joining 2 s later | both on the one timeline, level of one changed while playing |
| Three stand-in senders joining at different times | audio and start times match to the sample |
| Two stand-in senders, one handling its start 0.7 s late | the late one reports its shift, afterwards all 320,519 overlapping samples are identical |
| Both speakers for seven minutes (silence) | no disconnect; the HomePod started 0.77 s late once (before the correction above existed) |
| Both speakers for twenty minutes (silence) | no disconnect, no shift while playing |
| Pegel itself halted for 0.15 s and 0.4 s while sending to both speakers | the short halt goes unnoticed; after the long one each sender reports one shift (0.36 s), corrected, no further shift |
| Pegel halted with stand-in senders (0.3 s, 0.12 s) | no silence put into the audio, both streams identical |
| Both speakers, each sender process halted once for about a second | one shift reported per halt (1.12 s, 0.72 s), corrected, no further shift |
| Pairing against a stand-in | wrong code, giving up, right code, sending with the stored keys, forgetting them |
| Capture inside the app with a stand-in sender | tone arrives unbroken at its original level, pauses are filled |
| Output device changed while sending (to the MacBook's speakers and back, stand-in sender) | the capture resumes within about a second each time; the tone after the second change arrives complete |
| Volume keys | Mac 25 → 38 % moves a speaker from 20 to 30 %, mute sets 0, the Mac is back at 25 % afterwards |
| A Mac as receiver | refuses: 403 on transient pairing and on pairing with a code |

Other senders that were looked at: OwnTone (works with the HomePod too, but needs an own build with nine
libraries and binds the PTP ports), pyatv, node-airtunes2 and airplay2-sender-cpp (none of them was seen
working with a HomePod here, and none keeps several speakers in step by itself). Apps that do the whole
job and could be used instead of this: AudioSync, saundo, DualPod.

### Through the system's Sound menu

AirPlay receivers are not Core Audio devices until the system has selected one, also not while the
Sound settings are open. What was tried:

- `AVOutputDeviceDiscoverySession` / `AVOutputContext` (the private API Control Center uses) return
  nothing without the entitlements `com.apple.avfoundation.allow-system-wide-context`,
  `allows-access-to-device-list` and `allows-set-output-device`. A Developer ID binary signed with
  them is killed at launch (exit 137), so this route is closed while SIP is on.

With the switch on, Pegel therefore operates the system's own Sound menu through Accessibility
(`SystemSoundMenu.swift`): it presses the menu bar item `com.apple.menuextra.sound` (owned by
`com.apple.MenuBarAgent` on macOS 27), reads the entries `sound-device-<name>` in the Control Center
window and presses the wanted one. The system menu opens for about a second while this runs. Entries
that are not local Core Audio devices are shown as AirPlay. Pegel needs Accessibility access for this.
If "Sound" is not shown in the menu bar, Pegel opens Control Center instead
(`com.apple.menuextra.controlcenter`), presses `controlcenter-airplay` there and finds the same entries;
that takes about two seconds instead of one. The system then does everything else: the usual two
seconds of delay, compensated for video, one level for all speakers.

    build/Pegel.app/Contents/MacOS/Pegel --system-sound list
    build/Pegel.app/Contents/MacOS/Pegel --system-sound press "<entry name>"
