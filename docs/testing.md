# Testing

An agent cannot hear. Every check here is built so that its result can be read from a file or a log; what
only an ear can tell is listed at the end and belongs to the owner.

## What exists

| Check | Command | Touches |
|---|---|---|
| Driver: wake recovery | `bash tests/run-audio-wake-tests.sh` | nothing (simulated callbacks) |
| Driver: latency | `bash tests/run-audio-latency-tests.sh` | nothing |
| Driver: level survives a restart | `sudo tools/install-local.sh --verify` | **the owner runs it**: reinstalls the driver, restarts the audio service twice |
| Pegel: AirPlay engine against stand-ins | `Pegel/tests/run-standin-tests.sh` | nothing audible, no speaker; writes and removes one keychain entry |
| Pegel: capture | app bundle with a stand-in sender, see below | plays a quiet tone into the (silenced) system output |
| Pegel: real speakers | bare binary with a file of silence, see below | opens AirPlay sessions on real speakers |
| Pegel: the menu | `--preview`, see [pegel.md](pegel.md) | opens the menu on screen for some seconds |

Run the two driver tests after any change to the driver, and `run-standin-tests.sh` after any change to
`AirPlayEngine.swift`, `AirPlaySender.swift`, `AirPlayPairing.swift` or the test modes in `main.swift`.

## The stand-in sender

`Pegel/tests/standin_sender.py` takes the place of `cliairplay` when `PEGEL_CLIAIRPLAY` points to it. It
speaks the status protocol and writes the PCM it is fed to `$STANDIN_DIR/<receiver address>.raw`. That file
is the stream *as heard*: frame `i` is audible at the requested start + `i / 44.1` ms. Two such files can be
compared sample by sample (`check_sync.py`), which is the proof of being in step that no ear could give.

It can also misbehave on request: handle its start late and report `REANCHOR` (`STANDIN_LATE_MS`,
`STANDIN_LATE_IP`), turn down pairing keys (`STANDIN_AUTH_FAIL`), and play the pairing dialogue (the right
code is 1234). `make_test_audio.py` writes the signals: noise (every sample differs), silence, a 440 Hz tone
at −30 dBFS.

`run-standin-tests.sh` runs five scenarios (two speakers joining apart; a late start; Pegel halted for
0.3 s; a level change while playing; pairing with a wrong and a right code, sending with the keys, keys
turned down) and prints `PASS`/`FAIL` per check. The made-up receivers get addresses in the Mac's own
subnet, because Pegel binds each sender to the interface on the receiver's subnet; nothing is sent to them. The
script takes the last free addresses of whatever subnet the Mac is in, also a small one (a phone's hotspot).

## The test mode of the binary

    Pegel --airplay-test <seconds> [options]

| Option | |
|---|---|
| `--list` | print the receivers found and exit |
| `--receiver <name>` (repeatable) | a receiver found with Bonjour |
| `--manual <name>@<ip>:<port>` (repeatable) | a receiver without Bonjour, for stand-ins |
| `--manual-flags <hex>` | the Bonjour flags of the manual receivers (`0x200`: wants pairing) |
| `--file <raw PCM>` | send this file in a loop (with a second of silence between) instead of the system's sound |
| `--volume <0-100>`, `--volume-at <s>:<%>` | level at start; change the first receiver's level while playing |
| `--stagger <s>` | switch the receivers on that far apart |
| `--delay <ms>` | the delay between Mac and speakers (default 500) |
| `--pair <name>`, `--unpair <name>` | pair (the code is asked for on the terminal), forget the keys. For stand-ins: a real receiver is paired through the app's menu, see airplay.md |
| `--include-self` | do not leave out this Mac's own receiver |
| `--search-again <n>` | after the first listing, search anew n times (as after waking or a change of network) and list again with the count of receivers and of different IDs |

It prints every status line and the engine's own lines, and follows a change of the default output device
like the app does. Environment: `PEGEL_CLIAIRPLAY` (the sender to start), `PEGEL_CLIAIRPLAY_ARGS` (extra
arguments for it, e.g. `--debug 5`); in the app also `PEGEL_AIRPLAY_FILE` (send a file instead of the
system's sound) and `PEGEL_HIDE_RECEIVERS="A,B"` (leave receivers out of the menu, for screenshots).

`Pegel --tap-capture <seconds> <file.raw> [--mute]` records the capture alone and writes `<file>.txt` with
bytes, peak, the time of the first chunk and gaps.

## Recipes

Set `P=$PWD/Pegel` and `B=$(cd Pegel && swift build -c release --arch arm64 --show-bin-path)/Pegel` first.

**Real speakers, inaudible.** The bare binary has the terminal's Local Network access. Silence at a low
level; the speakers are occupied for that time and their AirPlay level is left at the value given.

    python3 Pegel/tests/make_test_audio.py /tmp/pegel-audio
    PEGEL_CLIAIRPLAY=$P/vendor/cliairplay $B --airplay-test 1 --list
    PEGEL_CLIAIRPLAY=$P/vendor/cliairplay $B --airplay-test 40 --receiver "<name>" --receiver "<name 2>" \
        --stagger 3 --volume 5 --file /tmp/pegel-audio/silence.s16le.raw > /tmp/pegel-audio/run.log 2>&1
    grep -E "REANCHOR|timeline|start moved|ended|failed|error" /tmp/pegel-audio/run.log

Read it like this: `started requested_unix_ms == at_unix_ms` is a start on time ("start moved by N ms":
it was not, and the sender is started afresh, up to twice); a `REANCHOR` while playing
is a shift (one at the very end, when everything is stopped, is harmless); `timeline corrected` by a few
milliseconds once is the initial alignment.

**A sender that stalls.** Halt one sender process, or Pegel, with `kill -STOP <pid>; sleep 1; kill -CONT <pid>`
during such a run. Expected: one `REANCHOR` per halt and sender, "skipping as much", and no further one.
Find the sender with `pgrep -f "vendor/cliairplay.*<receiver address>"`. Only ever signal processes you
started.

**The capture, in the signed app.** The app bundle has the permission for System Audio Recording; a
stand-in takes the audio, so no speaker is needed and the app's missing or present network permission does
not matter. `make-app.sh` builds the bundle for this next to the installed app; remove it afterwards
(`rm -rf Pegel/build/Pegel.app`). To check the installed app instead, put `/Applications/Pegel.app` there.

    (cd Pegel && ./make-app.sh)
    mkdir -p /tmp/pegel-cap
    open -n $P/build/Pegel.app --env PEGEL_CLIAIRPLAY=$P/tests/standin_sender.py --env STANDIN_DIR=/tmp/pegel-cap \
        --stdout /tmp/pegel-cap/pegel.log --stderr /tmp/pegel-cap/pegel.log \
        --args --airplay-test 9 --manual "StandIn@<an address in the Mac's subnet>:7000" --volume 10
    sleep 5; afplay /tmp/pegel-audio/tone.wav

Then the stand-in's `.raw` must hold four seconds of 440 Hz at about −33 dBFS RMS with no step larger than
about 70 between neighbouring samples, and silence around it. The tone goes to the system output at the
level it has; it should be silenced by the capture. Check the output level before (see "Rules").

**A change of the output device while sending.** Same as the capture recipe with a longer run and three
tones in a row; in between `build/padctl default-output <another device>` and back. Expected: "default
output changed", "source restarted", and the tone after the second change complete. Put the default output
back and read `build/padctl status` and the level afterwards.

## Rules for anything that touches the owner's Mac or home

- **Level first.** Before any tone and before switching the output to a path without attenuation: read the
  output level and mute (`osascript -e 'get volume settings'`), and keep test tones at −30 dBFS. A muted
  output stays muted: the owner mutes on purpose.
  After a restart of the audio service read the level again before anything plays.
- **Real speakers:** silence wherever the question allows it. Audible tones only at a low level, a few
  seconds, a few times, and only on the speakers the owner named for tests (`CLAUDE.local.md`). Never on
  other people's devices that happen to be on the network.
- **Never answer a permission prompt of the system**, and never run `sudo`. Say what is needed and let the
  owner do it.
- **Only your own processes.** End what you started by its PID. `pkill -x Pegel` (exact name) is the widest
  pattern allowed; never `pkill -f`.
- **Logs, recordings and screenshots go to `/tmp/pegel-…`**, not into the repository: they hold the names
  and addresses of the devices at home.
- **Leave things as they were:** default output and input, the driver's target (`padctl status`), the level,
  the running Pegel, no leftover sender processes (`pgrep -lf cliairplay`), no second Pegel in the menu bar.
- zsh on the owner's Mac shadows `log` and `ls`: use `/usr/bin/log` and `/bin/ls`.

## What was checked, 2026-12-13 (macOS 27.2.1, Apple silicon)

By what protocol and files show, not by ear, unless it says so.

| What | Result |
|---|---|
| HomePod (AudioAccessory6,1, software 27.2) | connects in about 0.7 s, AirPlay 2 with transient pairing, start acknowledged at the requested time |
| Third-party AirPlay 2 streamer | same |
| Both together, the second joining later | both on the one timeline; level of one changed while playing |
| Both for 7 and for 20 minutes (silence) | no disconnect; in the first run the HomePod started 0.77 s late once (this led to the correction for late senders); in the second no shift while playing |
| Each sender process halted for about a second | one shift reported per halt (1.12 s, 0.72 s), corrected, no further one. Before the fix the correction itself made the sender run dry again, in a loop |
| Pegel halted for 0.15 s and 0.4 s while sending to both | the short one goes unnoticed; after the long one each sender reports one shift (0.36 s), corrected |
| Stand-ins: two and three joining apart, one handling its start 0.7 s late, Pegel halted 0.3 s | audio and start times match to the sample; the late one reports its shift and all overlapping samples are identical afterwards (the script above covers two) |
| Capture inside the signed app, stand-in sender | tone arrives unbroken at its original level, pauses are filled |
| Output device changed while sending (stand-in) | the capture resumes within about a second each time |
| Volume keys (stand-in, menu open) | Mac 25 → 38 % moves a speaker from 20 to 30 %, mute sets 0, the Mac is back at 25 % afterwards |
| Pairing against the stand-in | wrong code, giving up, right code, sending with the stored keys, keys turned down, forgetting them |
| A Mac as receiver | refuses: 403 on transient pairing and on pairing with a code |
| **Asked for by the owner, 2026-12-15:** undocked, nothing was heard until the Mac's speakers were chosen by hand | built: fallback to the built-in speakers and return. Checked away from the desk: proxy made the output with its target absent (`padctl default-output Proxy`), watched with `Pegel --devices`: after about five seconds the built-in speakers were the output, the proxy stood at the remembered 20 % instead of 100 %, both notes were set. **Not checked:** the return when the interface is plugged in again |
| **Reported by the owner, 2026-12-15:** after closing the lid, away from home, the menu listed each receiver 6 to 11 times, the Mac's own included | fixed (search afresh after waking and on a change of addresses, one entry per receiver). Checked with `--list --include-self --search-again 2` on a phone's hotspot: one receiver after each search, none without `--include-self`. **Not checked:** a real sleep and wake, and the return to the home network |
| **By the owner, by ear:** the app, system sound to the HomePod | "works". The log of that run: first connection refused right after the network permission was given, retry connected, start on time, no shift |

## Only a person can tell

In step across rooms as heard; how the 500 ms feel; whether the Mac is silent while sending; clicks at the
moment a speaker is corrected; the volume keys in daily use; pairing a real Apple TV; behaviour after sleep.
Ask the owner for exactly the observation needed, one at a time.
