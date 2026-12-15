# AirPlay in Pegel

Pegel has two ways to play on AirPlay speakers; the switch "Über macOS schalten" in the menu chooses.
The owner wants both to stay.

| | Pegel sends itself (default) | Through macOS |
|---|---|---|
| Who sends | Pegel, with one sender process per speaker | the system; Pegel only presses the entry in the system's Sound menu |
| Several speakers | yes, in step | whatever the system does |
| Level | one slider per speaker | one for all |
| Delay | 500 ms, not compensated: video runs ahead of the sound | about 2 s, compensated for video |
| Side effects | the Mac's own output is silent meanwhile | the system menu flashes open for a second |
| Permissions | System Audio Recording, Local Network | Accessibility |

## Sending itself

    system audio ── process tap ── AirPlayEngine ──┬── cliairplay ── speaker 1
                    (SystemAudioTap)  one timeline  ├── cliairplay ── speaker 2
                    44.1 kHz s16le stereo           └── …

### The capture (`SystemAudioTap.swift`)

A Core Audio process tap (macOS 14.2+): `CATapDescription(stereoGlobalTapButExcludeProcesses: [])` with
`muteBehavior = .mutedWhenTapped`, put into a private aggregate device together with the default output
device, read by an IOProc and converted with `AVAudioConverter` to 44.1 kHz 16 bit interleaved.

- It needs `NSAudioCaptureUsageDescription` in the Info.plist and the permission "System Audio Recording".
- **It delivers nothing while no program plays**, not silence. The engine fills the gap itself.
- It delivers the audio before the device's level is applied: the Mac's volume does not change what is sent.
- The aggregate device's UID starts with `net.gerdan.Pegel.tap.`; the model filters it out of the device list.
- The aggregate hangs on the output device it was created with. When the default output changes, the model
  calls `engine.restartSource()`; the timeline goes on and the gap (about a second) is filled with silence.
- The capture starts only when the first speaker has connected, so a speaker that never answers does not
  silence the Mac.

### The sender (`AirPlaySender.swift`)

One `cliairplay` process per speaker (Music Assistant, GPL-3.0, a separate program in the bundle;
`fetch-cliairplay.sh` pins version and SHA-256). Its interface, as far as Pegel uses it:

    cliairplay --protocol auto --timing ntp --port <port> --volume <0-100> --if <local address>
               --cmdpipe <fifo> --client-name Pegel --txt "<the receiver's Bonjour TXT, k=v …>"
               [--dacp <client id> --auth <keys>] <receiver address>

- **Audio:** raw PCM on stdin, s16le, 44.1 kHz, stereo.
- **Commands** on the named pipe, one per line: `START_UNIX_MS=<ms>` then `ACTION=START` (the first sample
  written to stdin is audible at exactly that wall-clock time; it wants at least 250 ms of lead),
  `VOLUME=<0-100>`, `ACTION=STOP`, `ACTION=FLUSH`.
- **Status** lines `[STATUS] …` on stderr (Pegel reads stdout and stderr): `connected`,
  `audio buffered_ms=`, `started requested_unix_ms= at_unix_ms=`, `playing elapsed_ms=` (every second),
  `REANCHOR shifted_frames= total_shifted_frames=`, `stopped`, `eof`, `receiver_closed`, `idle_timeout`,
  `error code=<slug> http= detail="…"`. Slugs seen: `connect_failed`, `auth_required`, `auth_failed`,
  `pairing_refused`.
- `--if` is required in practice: with a VPN up the sender otherwise binds to the VPN interface.
  `LocalNetwork.localAddress(reaching:)` picks the interface on the receiver's subnet.
- `--timing ntp`: no privileged ports, and UDP 319/320 stay free for the system's own AirPlay. PTP would be
  tighter (needed for a stereo pair) but wants a helper running as root.
- Without a `START` the sender ends itself after 120 s (`idle_timeout`).
- Pegel writes to stdin without blocking and queues what the pipe does not take; if more than a second
  queues up, the sender is taken to hang and is ended ("stalled"). The queue is drained on every chunk,
  also when nothing new is added for that sender.
- The sender's own design notes are the best reference for its behaviour: `DESIGN.md` in its repository,
  the sections on the status lines and on re-anchoring.

### The timeline (`AirPlayEngine.swift`)

Everything about being in step is here, on one serial queue.

- **One timeline for all speakers:** frame `n` of the captured audio is audible at
  `originMs + n / 44.1 + delayMs` (wall clock, `delayMs` = 500). `originMs` is set when the first speaker
  is switched on.
- **Joining:** a sender is fed from the next 10 ms grid point (441 frames) on, and is told to start at
  `originMs + firstFrame / 44.1 + delayMs`. Whole milliseconds by construction, and the same audio at the
  same time on every speaker, whenever it joined.
- **Silence:** a 10 ms timer fills the timeline with silence when the source has delivered nothing for more
  than 30 ms, up to 12 ms behind real time. It holds back for a few ticks when it was Pegel itself that stood
  still (the timer fired late, or chunks are waiting in the queue): then the captured audio is only waiting
  to be taken and fits into the lead.
- **The capture's clock against the wall clock:** each chunk's lateness against the timeline is measured;
  the smallest value over four seconds is the difference. Beyond 6 ms it is corrected for all senders at
  once, by inserting silence or dropping frames, in a silent moment, or at once beyond 80 ms.
- **A start that came too late:** when the sender reports `started` with `at_unix_ms` more than 2 ms after
  the requested time, the engine logs "start moved by N ms" and starts that sender afresh, up to twice;
  after that it lets it play (then that speaker is behind by N ms).
- **A sender that fell behind** while playing (the network stalled, the process was held up) pads silence
  and reports `REANCHOR shifted_frames=N`: it now plays N frames later than planned. The engine leaves out N
  frames of audio for that sender, which puts it back on the plan. Three such reports within ten seconds:
  the sender is started afresh instead.
- **Ending and failing:** a sender that ends with an error is started again after 2, 5, 10 s (three times
  if it had played, once if not); `auth_required`, `auth_failed`, `pairing_refused`, `receiver_closed` are
  final and shown under the speaker's name for 20 s.
- While sending, the process holds an activity assertion (`userInitiatedAllowingIdleSystemSleep`).
- The log is `~/Library/Logs/Pegel/airplay.log` (every status line except the per-second ones, plus the
  engine's own lines such as `timeline corrected by …`); it starts over at 2 MB. Every instance writes
  there, also test and preview runs: go by the time stamps when reading the owner's runs.

What a pause of the process costs, measured against real speakers: up to about 150 ms nothing; from about
400 ms each sender reports one shift (about 0.36 s) and is put back in step, audible as one gap.

### Level and the volume keys (`AudioModel.swift`)

- Each speaker has its level (0–100), kept in UserDefaults and shown as a slider under its name.
- While sending, the Mac's own output is silent anyway, so its level control is used as a master:
  `effective = speaker's level × (Mac level now / Mac level when sending began)`, mute sets 0. The volume
  keys and the slider at the top therefore move all speakers together.
- When sending ends the Mac's level is put back to where it was, *before* the capture stops, so nothing is
  heard loud. The value is also kept on disk in case the app ends without getting there.
- Choosing a local output ends sending.

### Finding speakers (`AirPlayReceivers.swift`)

`NetServiceBrowser` on `_airplay._tcp.`; each service is resolved to an IPv4 address and its TXT record.
This Mac's own receiver is left out. The receiver's ID is the TXT `deviceid`.

- Needs the permission "Local Network" and `NSBonjourServices` in the Info.plist. A search begun without
  the permission stays empty even after it is given, so the search is started afresh whenever the menu opens
  with an empty list; the menu then says where to look ("Freigabe „Lokales Netzwerk" prüfen …").
- The helper process counts as part of the app for this permission. The very first connection right after
  the permission was given was still refused (`connect_failed`, "No route to the device"); the retry two
  seconds later went through.
- **After sleep or a change of network the search starts afresh** (`AirPlayBrowser.restart`, triggered by
  `NSWorkspace.didWakeNotification` and by a change of the Mac's IPv4 addresses seen through `NWPathMonitor`).
  Bonjour reports the services again as new objects then, often without taking back the old ones, and does
  not reliably take back what belonged to a network the Mac has left. Before this, the menu after a closed lid
  showed every receiver many times, the Mac's own among them, also away from home. Entries are now kept per
  service name and shown once per receiver ID; the old list stays for four seconds until the new search has
  answered. This Mac's own receiver is left out by address and by name (`Host.current().localizedName`).
- Which receivers want pairing is read from the TXT `flags`: bit `0x200` or `0x8`, or `pw=true`.

### Pairing (`AirPlayPairing.swift`)

HomePods and most third-party speakers set to "everyone on the same network" take AirPlay 2 with
*transient* pairing: nothing to do. Apple TVs and Macs want a pairing with a code first:

    cliairplay --pair-setup --port <port> --dacp <client id> --if <local address> --client-name Pegel <address>

The receiver shows a code, the sender asks "Enter the PIN shown on the device:" on stderr, takes it on
stdin and prints `CREDENTIALS: <192 hex characters>`. Pegel shows an alert for the code, stores the keys in
the login keychain (service `net.gerdan.Pegel.airplay`, account = receiver ID) and passes them with
`--auth`, together with the same `--dacp` client ID, on every later connection. Keys the receiver turns
down are forgotten, so choosing it again pairs anew.

**This has only run against the stand-in sender, never against a real Apple TV.** A Mac whose AirPlay
Receiver is set to "Current User" answers 403 to transient pairing and to pairing with a code: it only
takes devices of the same Apple account, and the alert says so.

**Pair through the app's menu, not with `--pair` of the bare binary.** The client ID is in the preferences
(`airPlayClientID`), and the bare binary has another preferences domain than the app (`Pegel` instead of
`net.gerdan.Pegel`), while the keys go to the same keychain service: keys paired from the terminal would
be offered by the app under a different client ID. `--pair` is for the stand-in. Not known: which AirPlay
access settings of an Apple TV ("anyone on the same network", "only people sharing this home") allow it.

## Through the system's Sound menu (`SystemSoundMenu.swift`)

AirPlay receivers are not Core Audio devices until the system has selected one (then there is one device
"AirPlay", transport `airp`, one level control, with no link back to the receivers behind it).

- The private API Control Center uses (`AVOutputDeviceDiscoverySession`, `AVOutputContext`) returns nothing
  without the entitlements `com.apple.avfoundation.allow-system-wide-context`,
  `allows-access-to-device-list`, `allows-set-output-device`; a Developer ID binary signed with them is
  killed at launch (exit 137). Closed while SIP is on.
- So Pegel operates the system's menu through Accessibility: on macOS 27 the menu bar items belong to the
  process `com.apple.MenuBarAgent` (`AXExtrasMenuBar` → `AXMenuBarItem` with identifier
  `com.apple.menuextra.sound`); the window that opens belongs to `com.apple.controlcenter`; the entries are
  `AXCheckBox` with identifier `sound-device-<name>` and value 0/1. If "Sound" is not in the menu bar it
  opens Control Center instead (`com.apple.menuextra.controlcenter`, then `controlcenter-airplay`), which
  takes about two seconds instead of one.
- The entries read are the state *before* the press: the system shows a receiver as selected only once
  connected. The model marks the pressed one itself and drops the mark after 20 s if the default device has
  not become AirPlay.
- Failures: `notTrusted` (no Accessibility permission), `menuExtraMissing`, `menuDidNotOpen` (pressed twice
  in quick succession), `entryMissing`.

      /Applications/Pegel.app/Contents/MacOS/Pegel --system-sound list
      /Applications/Pegel.app/Contents/MacOS/Pegel --system-sound press "<entry name>"

## Limits and what is not known

- 500 ms of delay with no compensation; that is the time the start is planned and acknowledged for, the
  audible delay was never measured. `delayMs` is read when a sender starts, so a setting for it has to
  start the senders afresh to take effect while sending. Lowering `delayMs` leaves less room for a late start: the HomePod
  acknowledged one start only about 100 ms before it was due.
- NTP timing: fine across rooms; two speakers side by side as a stereo pair would need PTP.
- Macs as receivers do not work unless they accept everyone on the network.
- Not tried: a real Apple TV, sleep and wake while sending, hours of real audio, more than two real
  speakers, a speaker that is taken over by another sender, whether the Mac's own output is in fact silent
  while sending (it cannot be measured without a microphone; the owner has not complained).
- The source of `cliairplay` is not built here; the release binary is taken as is. Its licence (GPL-3.0)
  matters when Pegel is handed to others: it is a separate program in the bundle, its licence file and
  notices are copied into `Contents/Resources`.

What was checked, with the numbers, is in [testing.md](testing.md); the projects that were compared are in
[research/airplay-senders/](research/airplay-senders/README.md).
