> Report of one of five agents that evaluated open-source AirPlay senders for Pegel on 2026-12-13, kept as
> it was written (names of devices and addresses replaced). It reflects what was known then; where it says
> the network was blocked or a speaker was not reached, [README.md](README.md) says what was found later.
> `<eval>` was a scratch folder outside the repository that no longer has to exist.

# pyatv as AirPlay sender for Pegel

Evaluated 2026-12-13, 15:23-15:37, macOS 27.2 arm64, pyatv 0.18.0 (PyPI), source tag `v0.18.0`.

`REPORT.md` was not written: the Write tool refuses report files from a subagent, and I did not bypass that. This message is the full report; save it as `<eval>/pyatv/REPORT.md` if you need the file.

**Verdict: suitable with limits, and unproven on the HomePod.** pyatv streams live PCM and sets a volume per receiver, but only with own code on top of private internals. It has no multi-receiver sync, a fixed delay of about 1.5-2 s, and its AirPlay 2 audio path (the one "the HomePod" would take) could not be tested here.

## What blocked the hands-on part

**Nothing was sent to "the HomePod": 0 of 8 audible attempts used, the lock was never taken.**

Every non-Apple process started from this session is blocked from the local network by macOS Local Network privacy. As the brief says, I reported it and did not work around it.

| Check | Result |
|---|---|
| `venv/bin/atvremote --debug scan -t 5` | `Error during MDNS lookup: [Errno 65] No route to host` on every send, empty result |
| `scripts/netdiag.py the HomePod …` (venv Python) | multicast from 192.0.2.85 `FAIL [Errno 65]`; `tcp connect 192.0.2.61 FAIL [Errno 65] No route to host`; multicast on 127.0.0.1 ok |
| same script with `/usr/bin/python3` | same failures |
| `nc -z -G 3 192.0.2.61 7000` (Apple binary) | `succeeded` |
| `curl http://192.0.2.61:7000/info` (Apple binary) | HTTP 403, so the HomePod is reachable |
| `log show --last 4m --predicate 'eventMessage CONTAINS "LocalNetwork"'` | `LocalNetwork: found bundle id com.anthropic.claude-code by PID` at the second of each failed attempt |

- **Cause:** the process chain is IntelliJ IDEA -> zsh -> claude -> zsh, and the permission is attributed to `com.anthropic.claude-code`. Internet access is not affected.
- **To unblock:** System Settings > Privacy & Security > Local Network, enable the Claude Code entry, or run the commands in section 4 from Terminal.app.
- **Consequence:** questions 2 and 4 and the real delay are not verified.

Everything marked "loopback" below ran against pyatv's own test receiver (`tests/fake_device/raop.py`) bound to 127.0.0.1. That receiver speaks only the AirPlay 1 flavour, so it proves the sender's audio path, pacing, volume and my prototype, not HomePod acceptance.

## 1. Install and run

    cd <eval>/pyatv
    uv venv --python 3.13 venv
    uv pip install --python venv/bin/python pyatv        # 30 packages, 1.4 s, all wheels, no compiler
    venv/bin/atvremote --version                         # atvremote 0.18.0

No brew formula installed, no build problems.

One trap: `atvremote` writes `~/.pyatv.conf` by default. My first scan created it (30 bytes, empty device list); I removed it and used `--storage none` afterwards. In the loopback runs with `--storage none` and through the API, pyatv logged `Loading settings from MemoryStorage`.

## 2. Discovery

**Not verified** (blocked): `atvremote scan` returned an empty list. I did not run `atvscript scan`; it would hit the same block.

pyatv scans `_raop._tcp` and `_airplay._tcp` with its own mDNS client (it binds `*:5353`), not through mDNSResponder. Feeding the TXT records from `shared/receivers.txt` into pyatv's own decision functions offline (`scripts/offline_txt_analysis.py`) gives:

| Receiver | Model | pyatv picks | Pairing |
|---|---|---|---|
| the HomePod | AudioAccessory6,1 | AirPlay v2, transient credentials | NotNeeded |
| the third-party streamer | a third-party model | AirPlay v2, transient credentials | NotNeeded |
| the Apple TV | AppleTV6,2 | AirPlay v2 | Mandatory |
| the Mac mini, this Mac, the second MacBook | Mac | AirPlay v2 | Mandatory |

pyatv's AirPlay code also lists Mac models as unsupported (`UNSUPPORTED_MODELS = [r"^Mac\d+,\d+$"]`).

Pegel would not need pyatv's scanner. It can browse with `NWBrowser` and hand address, port and TXT record to pyatv (`conf.AppleTV` + `conf.ManualService`, CLI `--manual --service-properties`). The manual route is verified on loopback.

## 3. Live PCM from stdin or a pipe

Verified on loopback. Sender each time: `atvremote --storage none --manual --address 127.0.0.1 --port <p> --protocol raop --id fakedev set_volume=15 stream_file=<x>`.

| Test | Input | Result |
|---|---|---|
| T1 | `stream_file=shared/testton.wav` | 690 packets = 4.0 s audio + 1.5 s padding, volume -25.5 dB |
| T2 | `cat testton.wav \| … stream_file=-` | same, works |
| T3 | live WAV on stdin, header length 0xFFFFFFFF ("unknown"), 6 s real time | **fails silently**: nothing sent until stdin closed, then 188 packets of pure zeros, exit 0 |
| T4 | live WAV on stdin, header claims 3600 s | works: first packet about 1 s after start, all 6 s delivered |
| T5 | headerless `testton.s16le.raw` on stdin | `miniaudio.DecodeError: ('failed to init decoder', -17)` |

- **What the stock path accepts:** `stream.stream_file()` and the CLI take a path, an http(s) URL, a `BufferedIOBase` or an `asyncio.StreamReader`. The docs name WAV, MP3, FLAC and OGG; I tested WAV only. Headerless raw PCM is rejected (T5).
- **Length:** a live stream needs a WAV header with a finite length. That caps one stream at about 6.7 hours (32-bit data size at 44.1 kHz/16/2).
- **Unlimited live raw PCM needs own code.** My prototype `scripts/pcm_sender.py` (about 270 lines) subclasses pyatv's `AudioSource` to read s16le from stdin and patches the private `pyatv.protocols.raop.open_source`. T6 on loopback: 8 s of live raw PCM delivered complete, no length needed.
- **On the wire:** uncompressed 16-bit PCM in 352-frame packets, announced as `L16/44100/2`; about 1.4 Mbit/s per receiver at 44.1 kHz stereo. There is no ALAC encoder. The rate comes from the receiver's TXT record with a 44100/2/16 default, and the AirPlay 2 setup hard-codes `sr: 44100`.

## 4. HomePod "the HomePod": connection and authentication

**Not verified.** From the code, for the HomePod's TXT record (`ft=0x4A7FCA00,0x3C354BD0 sf=0x98404 et=0,3,5`):

- **Authentication:** no stored pairing and no PIN entry. pyatv does HomeKit transient pairing: `POST /pair-pin-start`, then `/pair-setup` with the transient flag and the fixed PIN 3939 (`protocols/airplay/auth/hap_transient.py`). It then encrypts the RTSP connection with the derived keys.
- **Access setting:** the HomePod advertises `acl=0` and no PIN or password bit, so pyatv treats pairing as not needed. With `acl=1` pyatv marks pairing `Disabled`.
- **Track record:** pyatv lists "HomePod Mini (v14.5)" as verified for streaming. Issue #2479 ("White light but no audio when streaming to HomePod Mini", 2024) is still open although the maintainer said it should be fixed in 0.15.1. #2849 (decode error streaming long MP3s to a HomePod) is open, updated 2026-12. I found nothing about AudioAccessory6,1 in the docs or issues I read.
- **Test coverage:** searching pyatv's `tests/` for the AirPlay 2 audio path (`dataPort`, `AirPlayV2`, `airplayv2`) found only a utils test, and its fake RAOP device speaks the v1 flavour only.

Commands prepared, **not run**. Take the lock first; volume is set before the first audio packet.

    # stock CLI, test file
    venv/bin/atvremote --storage none --scan-protocols raop -n "the HomePod" set_volume=15 \
        stream_file=<eval>/shared/testton.wav

    # live raw PCM through the prototype (4 s)
    venv/bin/python scripts/live_pcm.py ../shared/testton.s16le.raw 4 | \
        venv/bin/python scripts/pcm_sender.py --volume 15 --name "the HomePod"

Always pass a volume: without one pyatv uses the receiver's `initialVolume` or its own default of 33 %.

## 5. Several receivers, sync, volume, add and remove

- **One receiver per connection.** `RaopPlaybackManager.acquire()` raises `InvalidStateError("already streaming to device")` on a second stream. Several receivers means several `pyatv.connect()` objects in one process.
- **No sync support in the library.** Each stream takes its own start time (`StreamContext.reset()`: `start_ts = ntp_now`) and paces itself. There is no group, no shared clock, no PTP. Feature request #2591 (multi-room for AirPlay 2) has been open since 2024-12.
- **Measured without alignment (T7):** two receivers from one process, the second added 2 s later, same live input. The sender's sync packets put the same tone onset 499 ms apart. The offset is whatever backlog each stream has.
- **Measured with own alignment (T8):** `--align` overwrites the private `StreamContext.start_ts/head_ts` so both streams map source samples to the same wall time. Offset -0.8 ms, below the 8 ms packet resolution of the measurement. This is only what the sender instructs; whether two real receivers then play in sync is unverified.
- **Volume per receiver while streaming:** `await atv.audio.set_volume(percent)` (0-100, mapped linearly to -30…0 dB, 0 = -144 dB), sent as RTSP `SET_PARAMETER volume: <dB>`. In T7, receiver B went from -25.5 to -24.0 dB while A stayed at -25.5; the call took 0.5 ms on loopback.
- **Volume through the CLI:** `set_volume=15` works only before `stream_file` in the same call. I found no way to change a running stream from the CLI.
- **Add/remove while playing:** works at library level because streams are independent. In T7/T8, B was added after 2 s and removed with `await atv.remote_control.stop()` while A kept playing. `pause` is implemented as stop.

## 6. Delay and CPU

- **Type of stream:** for the HomePod pyatv would use AirPlay 2 session setup and encryption (binary-plist `SETUP`, ChaCha20-Poly1305 audio packets) but a realtime stream: `"type": 0x60`, `"ct": 1` (raw PCM), `"timingProtocol": "NTP"`. It is not the buffered type 103 and not PTP. Receivers without the AirPlay 2 feature bits get classic RAOP (`ANNOUNCE`/`SETUP`/`RECORD`).
- **Delay:** fixed in code at `latency = 22050 + sample_rate` = 66150 frames = 1.5 s, not configurable. On loopback the sender asks for playout 1.498 s after each packet arrives. The docs say "roughly a two second delay".
- **Extra delay:** whatever is queued in the pipe when the stream starts adds to it (224 ms in T6, avoidable by dropping the backlog at start). What the HomePod adds is unverified.
- **CPU (loopback):** 0.44 s CPU for 9.5 s of streaming to one receiver including interpreter start, about 3-5 % of one core per receiver; 78-88 MB RSS. AirPlay 2 encryption measured offline at 2.5 µs per packet, negligible.
- **Pacing:** the send loop is Python asyncio with one wake-up per 8 ms packet. pyatv logged many "Too slow to keep up" warnings (late by 1-10 ms) in the two-receiver run. The maintainer on #2381: "AirPlay in general is of lower priority as it is really hard to implement in Python. The real time aspects are hard."

## 7. How Pegel would drive it, and what ships

- **Interface:** no daemon, no HTTP/JSON API. Either the CLI `atvremote` (one process per receiver, WAV on stdin) or, realistically, one own Python helper like `scripts/pcm_sender.py`. Pegel would pipe s16le into its stdin and need a small command channel (add/remove receiver, volume) that does not exist yet.
- **Fragility:** the helper depends on pyatv internals (`open_source`, `StreamContext`, `playback_manager`), and `stream_file` itself is marked "INCUBATING METHOD - MIGHT CHANGE". Pin the version.
- **Frozen binary is realistic.** A PyInstaller 6.22.3 one-folder build of the prototype on uv's standalone CPython 3.12.11 took 18 s and is 45 MB, 61 files, 34 native libraries (libpython 15.6 MB, cryptography 10 MB, pydantic_core 4 MB, zeroconf 3 MB). It streamed on loopback (T9): warm start to first packet 0.33 s, first launch after build 6.5 s.
- **Plain venv:** 36 MB fresh, 43 MB with bytecode, plus a Python runtime.
- **Signing (not tested):** PyInstaller signs ad hoc. For Developer ID and notarisation all 34 Mach-O files would have to be signed with the hardened runtime. Pegel.app will also need Local Network permission (usage description in Info.plist), the same wall this test hit.

## 8. License, maintenance, size

- **License:** pyatv is MIT. Dependencies are MIT/BSD/Apache/PSF/MPL, except zeroconf, which is LGPL-2.1-or-later and matters when bundling into a closed app.
- **Releases:** 0.18.0 on 2026-06-19, before that 0.17.0 (2026-01) and 0.16.1 (2025-07). Of the five newest commits listed, the latest is the 0.18.0 release commit of 2026-06-19.
- **Project state:** 1219 stars, 304 open issues. The 0.18.0 notes say "Due to my lack of free time, please feel free to send me PRs".
- **Size:** repo 12 MB, pyatv package 3.7 MB, RAOP sender about 2800 lines of Python.

## Verified vs. read

| Verified here (loopback only) | Read in code/docs/issues, not verified |
|---|---|
| Install, CLI, API | Discovery on the LAN |
| File, stdin WAV, live WAV, raw PCM (prototype) | Connection, authentication and audio on the HomePod |
| Volume before and during a stream, per receiver | AirPlay 2 audio path as a whole |
| Two receivers from one process, add/remove | Real end-to-end delay and real sync between two speakers |
| Offsets the sender instructs, with and without alignment | Signing/notarisation of the frozen binary |
| CPU, memory, frozen build | |

## Clean-up

- No process left running (`pgrep -f airplay-eval/pyatv` is empty).
- Two things my runs created outside the folder were removed again: `~/.pyatv.conf` and PyInstaller's cache `~/Library/Application Support/pyinstaller`. Both were created during this run, by birth time.
- No audio settings touched.
- The folder is 190 MB in total, including `venv/`, `venv-freeze/`, `freeze/dist/pegel-airplay/` and `src/` (pyatv source).

Files are in `<eval>/pyatv`:
- `scripts/pcm_sender.py` — prototype helper
- `scripts/fake_receiver.py` — loopback test receiver
- `scripts/live_pcm.py` — real-time PCM generator
- `scripts/run_loopback.sh` — one-receiver test runner
- `scripts/run_loopback2.sh` — two-receiver test runner
- `scripts/netdiag.py` — network diagnosis
- `scripts/offline_txt_analysis.py` — TXT record analysis
- `out/` — logs of T1-T10
