# The driver

"Proxy Audio Device" is a Core Audio HAL plug-in (AudioServerPlugIn): a virtual output device with a
volume control that passes everything on to a real device. macOS then offers its volume keys and slider for
interfaces that have no level control of their own.

## How it sits in the system

    apps ── coreaudiod ── Proxy Audio Device (virtual, has volume)
                               │  ring buffer, level applied
                               ▼
                         driver's own IOProc on the target device (it is a HAL client itself)
                               │
                         coreaudiod ── usbaudiod ── the interface

- The bundle is installed as `/Library/Audio/Plug-Ins/HAL/ProxyAudioDevice.driver` and runs in its own
  process ("Core Audio Driver (ProxyAudioDevice.driver)") as user `_coreaudiod`. Installing and removing
  needs root and a restart of `coreaudiod`.
- Source: `proxyAudioDevice/ProxyAudioDevice.cpp` (one file of about 6,300 lines, the plug-in interface and
  the logic), `ProxyAudioDevice.h`, `AudioRingBuffer.*`, `utilities.*` (user activity), `shared/AudioDevice.*`
  (wrapper around a HAL device, also used by the tools), `PublicUtility/` (Apple's helper classes).
- Device UID `ProxyAudioDevice_UID`, box UID `ProxyAudioBox_UID`. Defaults in the header: target buffer
  512 frames, active condition `userActive`, lowest level −40 dB.
- What it keeps in the plug-in storage of the host (`WriteToStorage` / `CopyFromStorage`; on disk in
  `/Library/Preferences/Audio/com.apple.audio.SystemSettings.plist`): `outputDeviceUID`,
  `outputDeviceBufferFrameSize`, `deviceName`, `outputDeviceActiveCondition`,
  `outputDeviceHideWhenUnavailable`, and since `4b0fc22`
  `outputVolumeLeft`, `outputVolumeRight`, `outputMute`.

## Configuration: the "box" protocol

There are no custom properties yet. The settings app, `padctl` and Pegel all talk to the driver through
the box object:

1. Find the box: `kAudioHardwarePropertyTranslateUIDToBox` with `ProxyAudioBox_UID`.
2. Register as configurator: write the own process ID to `kAudioObjectPropertyIdentify` on the box.
3. **Read** a value: write the negative `ConfigType` to `kAudioObjectPropertyIdentify`, then read
   `kAudioObjectPropertyName`. Types: 1 `outputDevice` (a UID), 2 `outputDeviceBufferFrameSize`,
   3 `deviceName`, 4 `deviceActiveCondition`, 5 `deviceHideWhenUnavailable`.
4. **Write** a value: set `kAudioObjectPropertyName` to `"<key>=<value>"` with one of the keys
   `outputDevice` (a UID), `outputDeviceBufferFrameSize`, `deviceName`, `outputDeviceActiveCondition`
   (0 `proxiedDeviceActive`, 1 `userActive`, 2 `always`), `outputDeviceHideWhenUnavailable`
   (`parseConfigurationString` in `ProxyAudioDevice.cpp`). `padctl` and Pegel use the first three.

Weak points of this (from the analysis): the two globals behind it are not synchronised, only one
configurator at a time, no errors, no notification (`padctl` sleeps 300 ms instead), and
`copyConfigurationValue` crashes when the UID is missing. Replacing it with custom properties is the
largest open item, see below.

Implementations: `tools/padctl.cpp` (C++), `Sources/Pegel/ProxyControl.swift` in `mgamadeus/pegel` (Swift),
`ProxyAudioDeviceSettings/WindowDelegate.mm` (the original settings app).

## What this fork carries on top of upstream

Upstream is `briankendall/proxy-audio-device` (remote `upstream`), `master` at `d3d8c8c` (2026-10-18, version 1.1.0.1).

| Commit | What |
|---|---|
| merges of upstream PRs #83, #76, #79, #78, #71 | UTF-8 buffer sizing; volume curve; reconnect when the target stops calling back (watchdog); skip stale audio after sustained delay; tolerate USB port changes and retry a missing target every 5 s |
| `96504e8` | `build-local.sh`: arm64, deployment target 13.0, signed with the local Developer ID |
| `6845ad8` | `tools/padctl.cpp`: `padctl status \| set-output <part of name> \| buffer <frames> \| default-output <part of name>` |
| `4b0fc22` | Level and mute are stored and loaded at start; the target the driver chose itself is stored; the search for the target runs under `outputDeviceMutex`, and so do the blocks from `StartIO`/`StopIO`; input streams of the target are switched off for the driver's IOProc |
| `987ffb7` | `tools/install-local.sh [--verify]` |

The local branches `pr-71`, `pr-76`, `pr-78`, `pr-79`, `pr-80`, `pr-83` hold the upstream pull requests as
they were fetched. **PR #80** (about 700 lines, timing aligned to the proxy's time line) is deliberately not
merged, see the analysis.

Conflicts when the PRs were merged, in case it has to be redone: #78 in `README.md` (keep both sections);
#71 in `ProxyAudioDevice.cpp` near the top and near `setupTargetOutputDevice` (keep the side of the branch),
and in the header (`void setupTargetOutputDevice(bool forceReconnect = false);` plus
`void scheduleTargetDeviceRetry(int generation);`).

## Build, test, install

    ./build-local.sh                         # build/Build/Products/Release/: the driver and the old settings app
    bash tests/run-audio-wake-tests.sh       # "Audio wake recovery regression tests passed"
    bash tests/run-audio-latency-tests.sh    # "Audio latency regression tests passed"
    sudo tools/install-local.sh --verify     # the owner runs this; see below

    # padctl is built by hand (build/ is not in git):
    xcrun clang++ -std=c++17 -O2 -fblocks -Wno-deprecated-declarations -Ishared -IproxyAudioDevice \
        -IproxyAudioDevice/PublicUtility tools/padctl.cpp shared/AudioDevice.cpp \
        -framework CoreAudio -framework CoreFoundation -framework CoreServices -o build/padctl

- The two test scripts compile the driver's source together with a test file and simulate callbacks. They
  do not install anything or touch a device.
- The Xcode project still says deployment target 10.11; only `build-local.sh` overrides it. A plain
  `xcodebuild` fails with Xcode 27.
- **Installing is the owner's step.** It needs `sudo`, replaces the driver and restarts `coreaudiod`: sound
  stops for a few seconds each time, and every app loses its audio session for that moment. `--verify`
  restarts twice, sets the level to 23 % in between, checks that it is still 23 % afterwards, prints
  `PASS`/`FAIL`, and puts the old level back. It stops Pegel for the check, because Pegel restores the level
  by itself and would hide a driver that forgot it.
- After an install check: `build/padctl status` (target and buffer), the level, and that the installed
  bundle is the one just built (`cmp` of the binaries).
- **Always set the target explicitly** (`padctl set-output <name>`, or choose the device in Pegel) and read
  it back. Without a stored target the driver picks one itself: once it chose the display's speakers.

## Measuring

Load is "percent of one core"; the machine this was measured on has 18.

    top -l 12 -s 1 -stats pid,command,cpu | grep -E "coreaudiod|usbaudiod|Core Audio Driver"
    top -l 2 -s 5 -pid <pid of the driver process> -stats pid,command,cpu     # its name in top differs
    pmset -g assertions | grep -i audio          # which contexts are open, audio-in / audio-out
    /usr/bin/log show --last 5m --predicate 'process == "coreaudiod"' --style compact

Rules that cost a wrong conclusion each time they were ignored:

- Measure long enough (a minute, not ten seconds) and say what was playing. The load jumps: any additional
  short sound (a notification tone) puts the chain into a four to five times faster cadence for about four
  seconds.
- Other audio software in the chain invalidates a comparison even when its app is closed (its driver and
  daemon stay loaded).
- Check with `padctl status` that the target is the device you mean to measure.
- `sudo sample coreaudiod 5` would show where coreaudiod spends its time; it needs the owner.

Reference values, 48 kHz, one browser tab as the source, same day, one run each:

| Chain | Load |
|---|---|
| a commercial per-app audio tool with its driver, several sources | about 90 % |
| the same, one source plus short tones | about 40 % |
| this driver → USB interface, several sources | 8–10 % (driver process about 0.6 %) |
| the USB interface directly | about 5 % (`coreaudiod` 1.6, `usbaudiod` 3.3) |
| the interface at 192 kHz instead of 48 kHz | several times higher: set 48 kHz |

## Analysis of 2026-12-13

A read-only review of the driver. **[P]** = proven in the code or on the running system, **[A]** = an
assumption with a reason. **Line numbers are those of commit `6845ad8`** (`git show 6845ad8:proxyAudioDevice/ProxyAudioDevice.cpp`
shows the file they fit). `4b0fc22` added 94 lines to the file: in the IO functions near its end the
numbers are now 32 higher, further down up to 94. The functions meant: `DoIOOperation` (the proxy's side,
`IOMutex`), `outputDeviceIOProc` (the target's side: `stateMutex`, the `syslog` calls), `GetZeroTimeStamp`
and `resetInputData`, `setupTargetOutputDevice` (search and set-up of the target), `StartIO` / `StopIO`,
and `monitorUserActivity` (the 2 Hz timer, also the watchdog of #79; "the timer" below).

1. **The driver's IO path is cheap; the three to five points in coreaudiod come mostly from the design. [P/A]**
   Per cycle: no format conversion (native Float32), two `memcpy` of about 4 kB, one scalar loop, `pow()`
   twice, no notifications, a 2 Hz timer [P]. The extra load comes from the second IO engine and from the
   driver process being a HAL client of the target itself [A].
2. **Level after a restart of the audio service was 1.0 (0 dB), not the old value. [P]** Fixed in `4b0fc22`.
3. **The driver opened the target's inputs too. [P]** `AudioDeviceCreateIOProcID` without choosing streams
   (`AudioDevice.cpp:185`). Fixed in `4b0fc22`.
4. **Idle: the target runs while the user is active or any client holds IO open. [P]** `userActive` starts
   the target on input within the last 30 s (`ProxyAudioDevice.cpp:4851–4854`). A browser helper held an IO
   context on the proxy for 13 minutes with nothing audible; `proxiedDeviceActive` only saves when no tab
   keeps a stream open.
5. **Real-time safety: three mutexes on the IO threads, one with priority inversion over IPC. [P]**
   `IOMutex` (`5427`, `5482`; against it `resetInputData` with a `memset` of 705 kB, `5103–5106`);
   `stateMutex` in the IOProc (`5495`) while other threads hold it during `WriteToStorage` /
   `PropertiesChanged` to the host (`2341, 5961–5965, 6040, 6082, 6119, 6146`);
   `getZeroTimestampMutex` (`5274, 5504, 5598, 5664`); `syslog` in the IO path
   (`5436, 5534, 5575, 5588, 5619–5622`); a possible 705 kB `memset` on the IO thread
   (`AudioRingBuffer.cpp:38–40`). No allocation and no dispatch in the IO path.
6. **Robustness: the merged PRs fit together, with two races. [P]**
   - *A stale search result wins:* `setupTargetOutputDevice` searched before taking the lock (`4949–4954`);
     an older "not found" could tear down a freshly set up device, its retry lapsed (old generation, `5009`)
     and the watchdog of #79 only acts on a valid device (`6202`): silent until the next device change,
     exactly in the case of a USB hub dropping out. Fixed in `4b0fc22`, **not verified** (needs the dropout).
   - *Start/stop without the lock* (`5177`, `5233`). Fixed in `4b0fc22`, not verified either.
   - *Target chosen without a UID:* default output, else the first stereo device, not stored, so chosen
     anew at every start (`5026–5028, 5969–5996`). The choice is stored since `4b0fc22`.
   - *Sample rate:* the proxy always starts at 44.1 kHz (header `:572`) and moves to the target's rate after
     a second; it offers seven rates but sets any client change back: two interruptions (`4906–4934`).
   - *Underrun:* nothing but the servo (500 ppm, about 24 frames/s).
   - *Latency:* 0 is reported (`2962–2972`), the truth is about 32 ms plus the target; picture and sound
     drift apart by that.
7. **PR #80: not as a whole. [P]** Based on `master`; a trial merge gives seven conflicts (with #78: the
   signature and fill model of `anchorInputOutputSampleDelta`; #79: `monitorUserActivity`; #71/#83: it
   deletes `CFStringToStdString`). It lowers latency, not load. Its default buffer is 64 instead of 512
   frames: 750 instead of 94 cycles a second at the interface. It adds a lock and a sample scan in both IO
   paths. Worth taking singly: atomics instead of `stateMutex`, a volume ramp, fetching by the real frame
   count, the latency report, the storage key "box name".
8. **Interface: own properties on the device instead of box name plus Identify. [P for the present state]**
   Proposal: `kAudioObjectPropertyCustomPropertyInfoList` with a configuration dictionary (target UID,
   fallback list, buffer, active condition, name) and a read-only status dictionary (ready / no target /
   rate conflict / stalled, current target, rate, counters), with `PropertiesChanged` so the app works with
   listeners.
9. **Tidying. [P]** Deployment target 10.11 and `gnu++14` in the project; 29 warnings about
   `kAudioObjectPropertyElementMaster`; `IOMasterPort` (`utilities.cpp:13`); the driver links AppKit and
   Carbon; `syslog` instead of `os_log`; `ProxyAudioDevice.cpp:590` reads "box acquired" as the box name;
   `% 0xFF` instead of `& 0xFF` (`AudioDevice.cpp:85–92`); `ReadInput` is promised though there is no input
   (`5339, 5423`).

### What was done, and what it showed

| Correction (`4b0fc22`) | Result on 2026-12-13 |
|---|---|
| Store level and mute | Verified: after a restart of the audio service the stored 23 % came back instead of 100 % (system log; the script's own `PASS` line was not seen) |
| Do not open the target's inputs | Verified: the driver process holds only output on the interface (process object list). `pmset` still says "audio-in audio-out" for the device |
| Store the self-chosen target | Verified: `outputDeviceUID` is in the storage |
| The two races | Built, tests pass, **not verified**: needs a hub dropout in daily use |

Load before/after: no measurable difference (`coreaudiod` 1.5 → 1.1 %, `usbaudiod` 3.2 → 3.3 %, 16 s each).

### Still open, small and safe

| Measure | Where | Expected gain, and how to show it | Risk | Effort |
|---|---|---|---|---|
| Atomics for level, mute, rate (from #80) | `ProxyAudioDevice.cpp` IOProc, around `stateMutex` | No inversion over host IPC. Change settings while playing, count dropouts | low | 1 h |
| `WriteToStorage` / `PropertiesChanged` outside `stateMutex` | the six call sites in point 5 | as above | low | 1 h |
| `syslog` out of the IO path (count, print from the timer) | the five call sites in point 5 | No blocking in exceptional cases | low | 1 h |
| Fetch by the real frame count, ramp the level (from #80) | output IOProc | No click on the volume keys | low | 1–2 h |
| Store the rate, offer only the target's rate | header `:572`, `4906–4934` | No switch a second after start | medium (apps that set rates) | 2 h |
| Report the real latency (ring + target) | `2962–2972` | Lip sync. A video with a click | low | 1 h |
| Try a target buffer of 1024 | `padctl buffer 1024` | Half the cycles at the interface, maybe −0.5 to −1 point [A]; +10.7 ms | none | 5 min |
| The tidying list of point 9 | see there | Clean builds with Xcode 27 | low | 2–3 h |

### Still open, larger

| Measure | Gain | Risk | Effort |
|---|---|---|---|
| Property interface with status and notification; drop the box protocol (`padctl`, Pegel's `ProxyControl` follow) | The app learns target, errors and state at once | medium | 1–2 days |
| Change of target with fade out/in, fallback list | Switching without a click | medium | 1 day |
| Keep the target running N seconds after the last sound instead of `userActive`; delay at start instead of cutting | Idle near 0 % when no client streams; short sounds complete when away | medium (touches #78) | 1–2 days |
| IO path without mutexes (SPSC ring, servo state atomic) | Real-time safe; hardly any load | high | 2–3 days |
| Underrun recovery of #80 rebuilt on this branch | No crackling for seconds | high | 2 days |

### Not found out

- Where coreaudiod spends the extra load (both processes run as `_coreaudiod`; needs `sudo sample`).
- Who set 1.0 at start before the level was stored (coreaudiod's default or a script).
- Whether idle detection works inside the driver process: every error path in `utilities.cpp` returns 0,
  that is "active". Test: close all streams, touch nothing for 60 s, `pmset -g assertions`.
- Which buffer size a browser uses on the proxy.
- PR #80 was neither built nor tested.

## Taking in upstream

The remote `upstream` is the original. `git fetch upstream`, then merge `upstream/master` into `mg/fixes` or
fetch a pull request with `git fetch upstream pull/<n>/head:pr-<n>` and merge that. Run both test scripts and `./build-local.sh`
afterwards, and install only with the owner. Nothing of this fork has been offered upstream.

## Open work, in order

Tables with place, expected gain, risk and effort are above. Small and safe first, each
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

Not worth doing: merging upstream PR #80 whole (seven conflicts, a default buffer of 64 frames, more locks in the IO path);
expecting the corrections to lower the load (it is in the design: a second IO engine, a driver process that is itself a client;
about 3–5 points of one core, no difference before and after). The race fixes show only when the USB hub drops out.

## Rules for the owner's Mac

Read level and mute before any tone and after every restart of the audio service; test tones at −30 dBFS; a muted output stays
muted. Put the default output, the target (`build/padctl status`) and the level back as they were. Installing is the owner's step.
