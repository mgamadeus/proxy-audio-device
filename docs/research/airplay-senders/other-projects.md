> Report of one of five agents that evaluated open-source AirPlay senders for Pegel on 2026-12-13, kept as
> it was written (names of devices and addresses replaced). It reflects what was known then; where it says
> the network was blocked or a speaker was not reached, [README.md](README.md) says what was found later.
> `<eval>` was a scratch folder outside the repository that no longer has to exist.

**Verdict: suitable with limits, and not proven on real hardware.** The best new find is `akustikrausch/airplay2-sender-cpp` (C++20, Apache-2.0), but it was not streamed to "the HomePod". macOS Local Network privacy blocks every self-built binary started from this session, so all hands-on evidence is loopback (my own fake AirPlay 1 receiver) or code reading.

- **Audible attempts:** none (0 of 8); the lock was never taken.
- **`REPORT.md` not written:** the harness refused the file ("subagents should return findings as text"), so this message is the report; please save it to `<eval>/scout/REPORT.md` if needed.
- **Volume hazard:** do not run the stock demo `airplay_send` against a HomePod: its `--volume` option is lost, and for AirPlay 2 the library then sends 0 dB, which is full volume (details in B4).

---

## Part A: what else exists

I ran about 20 `gh search repos` queries: airplay sender, raop client/sender, airtunes client, airplay2 sender, "airplay 2" sender audio, and airplay/raop per language (Swift, Objective-C, Rust, Go, C). GitHub's search rate limit then cut the run short. Not run: the C/C++ by-stars queries, topic `airplay2`, the Swift "airplay sender" query and all `gh search code` queries.

Stars, last push and license are from the GitHub API today. Feature statements are from each README unless marked "verified".

### Serious finds

| | airplay2-sender-cpp | audiosync | dualpod | airplay2-rs | Nyx-Refrain |
|---|---|---|---|---|---|
| Repo | akustikrausch/airplay2-sender-cpp | yassersutojoyo/audiosync | NightLightTw/dualpod | lmcgartland/airplay2-rs | pStrikeZ/Nyx-Refrain |
| Language | C++20 | Rust core + Swift app | Swift app + shell helper | Rust | Rust |
| License | Apache-2.0 | GPL-3.0-or-later | GPL-3.0 | GPL-3.0 | MIT |
| Last push / stars | 2026-11-29 / 79 | 2026-12-13 / 25 | 2026-11-20 / 26 | 2026-11-15 / 123 | 2026-11-11 / 17 |
| AirPlay 1 | yes (verified on loopback) | yes | no | yes | no |
| AirPlay 2 pairing/encryption | HAP transient (HomePod, Mac), PIN (Apple TV), encrypted control, event and audio channels; AP2 password still open (issue #11) | HomeKit transient, PIN, password | via cliairplay: no HomeKit pairing or password, needs "Anyone on the Same Network" | transient, PIN, pair-verify | own pairing; HomePod mini tested |
| Timing | NTP-style only, no PTP | NTP and PTP | PTP, one shared `cliairplay --ptp-daemon` | NTP, PTP (README: needs sudo) | own, low latency |
| Multi-room sync | no (issue #7 open); see B5 | yes, one stream paces all speakers, up to 16 | yes, 2 HomePods + Mac; author measured 0.7–3.3 ms | yes (example `test_group`) | no, one receiver per stream |
| Volume per receiver | yes, per session, also while playing | yes | yes | not stated | synced with speaker |
| Live PCM input | library: lock-free ring (verified); CLI: wav only (PR #12 for `--stdin` open) | Core Audio capture inside the app; no CLI | stdin of cliairplay, fed by `audiotee` | files only | `nyxr stream --source stdin` |
| Delay | fixed 1.5 s (code) | not stated | 200 ms default buffer | 200 ms render-delay option | 97 / 137 / 237 ms profiles |
| Embedding | static lib, about 650 KB plus mbedcrypto; Swift via C++ interop or a small ObjC++ shim | Rust static lib with hand-written C header (109 functions), tied to its own audio core | child processes | Rust crates, API "unstable", `todo!()` stubs | CLI child process |
| Runs on macOS | yes (verified: build, tests, loopback) | macOS 15+, Apple silicon | macOS 14.4+, installs a root LaunchDaemon | yes per README | **no** ("No macOS version yet") |

Judgement per find:

- **airplay2-sender-cpp:** the only small, permissively licensed library that speaks the AirPlay 2 pairing HomePods need. It is 5,965 lines including the demo, has a sans-I/O design and its own test suite with fake AP1/AP2 receivers. It is young (created 2026-06, one author, no releases) and largely a port of pyatv's model. Tested in Part B.
- **audiosync:** functionally closest to what Pegel wants: system audio to many AirPlay 2 speakers in sync, volume per speaker, menu bar. It already is a Swift app linking a Rust sender through a C ABI. Reusing its `airplay/` crate means taking over a large, fast-moving code base (roughly 650 KB of Rust) under GPL-3. Linking it would make Pegel GPL-3; Pegel's repo is public domain today. The honest alternative is to use AudioSync itself. Not built or tested here.
- **dualpod:** this is how an existing open-source macOS app does exactly the job in the brief. It starts one `cliairplay` (Music Assistant's airplay-cli) per HomePod, feeds them from a Core Audio process tap (`audiotee`), shares one PTP clock and has a slider per speaker. The sender is the one the cliraop/cliap2 agent is testing, so I did not test it. Worth reading for its patches and helper design (`patches/`, `run_pair.sh`, `stereo.sh`). It installs a root LaunchDaemon for the PTP ports 319/320.
- **airplay2-rs:** most stars and real PTP multi-room, but alpha by its own README, file-playback examples only, GPL-3.
- **Nyx-Refrain:** the only find with a short delay (about 0.1–0.24 s) and stdin input, MIT. No macOS build, no multi-room. Relevant only if lip-sync matters more than several rooms.

### Also-rans

| Repo | Lang / license | Last push, stars | Why not |
|---|---|---|---|
| 4202217/saundo | Go / GPL-3.0 | 2026-12-08, 10 | Complete tray app for macOS 14.4+ and Windows (process tap, AP2, PTP, software stereo pair). An app, not a component; an alternative product like AudioSync |
| kushuh/airpipe | Rust / Apache-2.0 | 2026-12-09, 6 | AP2 sender with several speakers in sync, but Linux/PipeWire only |
| Antoinenz/OpenAir | Rust / GPL-3.0 | 2026-09-30, 9 | Multi-room with PTP, Windows only; author verified on Apple TV and Shairport Sync, not HomePod |
| omarroth/doubletake | Go / LGPL-3.0 | 2026-11-27, 187 | Screen-mirroring sender (video plus audio) to Apple TV/Mac; audio-only speakers are not its purpose |
| mickegris/raop_send | Rust / MIT | 2026-09-11, 0 | stdin to AP1/AP2, developed against one Denon receiver, self-described "vibe coded" |
| aprilmaccydee/streamsemble | C# / AGPL-3.0 | 2026-11-16, 0 | .NET hub, multi-room with PTP; wrong runtime and license |
| rhaist/podbeam, charles-adedotun/sonus-rs, jxgedouard/ho-my-pod, scen1c/bassbeef, albzO/Airplay_Bridge, Mihonarium/StreamToSpeaker | Rust | 2026-10 to 12, 0–56 | Windows/Linux system-audio-to-HomePod apps, no macOS |
| sonn-audio/node-airplay-sender | TypeScript / none | 2026-06-28, 2, archived | Refactor of node_airtunes2 (covered by another agent), archived, no license |
| openairplay/ap2-sender | Objective-C / none | 2020-09-17, 39 | Abandoned experiment, no license |
| LinusU/rust-raop-player | Rust / none | 2026-09-11, 32 | AirPlay 1 only, no license |
| SkrOYC/pyatv-rs, nickustinov/itsytv-core (Swift) | MIT / none | 2026-10, 2026-12 | Remote control of Apple TV; itsytv-core has HAP pairing in Swift but no audio sender |
| ejurgensen/pair_ap | C / MIT | 2026-10-10, 59 | Only the pairing building block (used by OwnTone) |
| ljmng7/MacMix, b3ll/Tunetable, shamanskyh/Turncast, anthonymaley/MusicTUI | Swift | various | macOS apps that show or use AirPlay targets; from their descriptions they appear to use the system's AirPlay route. Not opened in depth |
| omerkunul/opensonos, Takiyo0/kei, nstehr/bobcaygeon, SnapDogRocks/snapdog | Swift, Go, Rust | various | Receivers or bridges, out of scope |

**The gap:** there is no sender written in Swift or Objective-C. Nothing I found is at once linkable into a Swift app under a permissive license, AirPlay 2 with PTP-grade multi-room sync, and proven on HomePods. airplay2-sender-cpp has the first; audiosync has the second and, by its author's account, the third.

---

## Part B: hands-on test of airplay2-sender-cpp

Commit `e16f8f7` (2026-11-29). Everything is in `<eval>/scout/`.

### 1. Build and run

Verified. No Homebrew formula was installed. `cmake` was missing on this Mac, so I installed it with pip into the venv.

    cd <eval>/scout
    git clone --depth 50 https://github.com/akustikrausch/airplay2-sender-cpp.git src/airplay2-sender-cpp
    python3 -m venv venv && ./venv/bin/pip install cmake            # cmake 4.5.1
    ./venv/bin/cmake -S src/airplay2-sender-cpp -B build -DCMAKE_BUILD_TYPE=Release   # 44 s, fetches Mbed TLS 3.6.0 (pinned commit)
    ./venv/bin/cmake --build build --parallel                       # 30 s, Apple clang 21, 0 errors
    ./venv/bin/ctest --test-dir build                               # 100% tests passed out of 3

By its own description the test suite drives the full AP1 and AP2 handshakes against an in-process fake receiver (transient and PIN pairing, encrypted control and event channels, encrypted ALAC audio). That is the only AirPlay 2 evidence I have.

### 2. Discovery: blocked

    ./build/airplay_send --list --browse-ms 3000
    [info] mdns: 0 receiver(s) from 0 answer packet(s)
    no airplay receivers answered.

The cause is macOS Local Network privacy for processes started from this session, not the tool. Probes with my own Python (`tools/mdns_probe.py`) and a plain socket:

    shared5353 ERROR [Errno 65] No route to host          # multicast send to 224.0.0.251:5353
    tcp ERROR [Errno 65] No route to host                 # connect to the HomePod 192.0.2.61:7000
    nc -z 192.0.2.61 7000  -> succeeded               # Apple's own binary is exempt

As the brief says, I did not work around it. The cliraop agent's log shows the same error, and the pyatv agent's scan came back empty. Repeating the test needs Local Network access switched on for the terminal/Claude app under System Settings > Privacy & Security > Local Network.

From the code and changelog, not verified: the bundled browser (`raop_mdns.cpp`) queries mDNS itself and derives the pairing mode from the TXT flags (HomePod/Mac = transient, Apple TV = PIN). Pegel already browses with Bonjour and can pass IP, port and flags instead.

### 3. Live PCM

- **Stock CLI `airplay_send`:** wav file or built-in tone only, loaded whole and looped until Ctrl-C. No stdin; PR #12 adding `--stdin` has been open since 2026-10-05.
- **Library:** live PCM is the native model. The host pushes interleaved s16 stereo into a lock-free ring (`RingBuffer<int16_t>`) at any sample rate; the library resamples linearly to 44.1 kHz.
- **Verified** with a 160-line variant of the demo that reads s16le from stdin (`tools/airplay_send_stdin.cpp`, built to `build/airplay_send_stdin`). It ran against my fake AP1 receiver `tools/fake_raop.py` on 127.0.0.1, fed at real-time speed through a pipe:

      run_loopback.py runs/t2-stdin-live-ap1 8 1 shared/testton.s16le.raw -- build/airplay_send_stdin 127.0.0.1 --ap1 --port 5600 --volume 15
      15:32:40.089 [rx0] volume set to -25.5 dB
      15:32:40.099 [rx0] FIRST audio packet seq=10199 rtptime=66150 len=1420 marker=True
      SUMMARY {"methods": ["OPTIONS","ANNOUNCE","SETUP","RECORD","SET_PARAMETER","POST","SET_PARAMETER","TEARDOWN"], "packets": 503, "timeline_breaks": 0, "audio_seconds": 4.015, "max_gap_ms": 10.9, "sync_packets": 5, "teardown": true}
      sent bytes 705600 received bytes 708224 ... identical payload: True

  The received audio is byte-identical to the test tone.
- **Pre-buffer needed:** the library fills every underrun with silence and keeps no cushion. My variant waits for 60 ms of audio before attaching the ring; without that, the two-receiver runs were not byte-exact.

### 4. Stream to "the HomePod": not done

Blocked by point 2: no connection, no pairing, no audio. What is known:

- **Pairing mode:** "the HomePod" advertises `sf=0x98404`, `acl=0`, no password flag. It should therefore accept HAP transient pairing, the mode the library uses for HomePods (`--homepod`). Read, not tested.
- **Timing:** the library uses NTP-style timing for AirPlay 2 (`timingProtocol: "NTP"` in the session SETUP), like pyatv. Whether an AudioAccessory6,1 on software 1005.13.2 accepts that session is exactly what the missing test would have shown. The author claims HomePod works; the devices he names as daily targets are an Apple TV 4K and a MacBook.
- **Volume bug in the demo:** `RaopSender::start()` resets the pending volume (`raop_sender.cpp:472`), and the demo calls `setVolume()` before `start()`, so `--volume` is lost.
  - Verified on loopback: with `--volume 15` the receiver never got a volume command.
  - Read from code: for AirPlay 2 the library then sends `volume: 0.000000` (`raop_sender.cpp:1142`), which is full volume.
  - My variant calls `setVolume()` after `start()`; loopback shows -25.5 dB (15 %) arriving 10 ms before the first audio packet.

Command to run once Local Network access exists (my variant, 15 %, stops by itself after 4 s):

    mkdir <eval>/shared/homepod.lock && \
    <eval>/scout/build/airplay_send_stdin 192.0.2.61 --port 7000 --homepod --volume 15 --max-seconds 4 \
      < <eval>/shared/testton.s16le.raw ; rmdir <eval>/shared/homepod.lock

Success looks like `Cast: AirPlay 2 stream SETUP ok, dataPort=...`, then `>> streaming`, and no `session closed by the receiver` within the 4 s.

### 5. Several receivers, sync, volume, add/remove

- **Several receivers:** one `RaopSender` is one session to one receiver. Several receivers means several instances, each with its own ring, loop thread and timeline.
- **Add/remove while playing:** independent by design, since sessions do not share state (read from code; loopback sessions started and stopped cleanly).
- **Volume per receiver:** `setVolume(0..100)` per instance, mapped to -30..0 dB and sent immediately while streaming. The pre-stream path is verified on loopback; the mid-stream path is from code.
- **Sync:** nothing built in (issue #7). Each session stamps its own timeline against the Mac's wall clock and the receiver follows that clock, so two sessions fed the same audio land close together without extra work.
  - Measured on loopback with two independent sender processes and a noise signal (`runs/t4-*`), comparing when each receiver is told to play the same sample: -7.8, +3.0, +1.5, +2.6 ms.
  - That is within one packet (8 ms): fine between rooms, not good enough for a stereo pair.
  - Sample-exact sync would need a shared start timestamp across sessions, a small change inside the library.
  - This is the scheduled time only; what a HomePod makes of it acoustically is untested.

### 6. Delay and CPU

- **Delay:** fixed at 22050 + 44100 frames = 1.5 s. On loopback the sync packets carry 66150 frames and the first frame is due 1490 ms after it arrives. Changing it means editing a constant.
- **CPU:** about 1.2 % of one core per receiver (0.05 s CPU per 4 s stream) and 3.7 MB RSS, measured on unencrypted AP1 loopback. AirPlay 2 adds ChaCha20-Poly1305 per packet; not measured.

### 7. How Pegel would drive it

- **As a library (the intended use):**
  - Link `libraop_sender.a` (491 KB), `libairplay_crypto.a` (82 KB), `libed25519.a` (82 KB) and `libmbedcrypto.a`; the only system dependency is libc++.
  - From Swift, use C++ interop or an ObjC++ wrapper around `setInputFormat`, `attachRing`, `setIdentity`, `setAuth`, `start`, `setVolume`, `stop` and the callbacks `launched`, `closed`, `pinRequired`, `credentialsObtained`.
  - One thread per receiver runs `RaopLoop::pump()`; the audio tap pushes into each receiver's ring.
- **As a child process:** there is no usable CLI upstream. My stdin variant shows the shape: one process per receiver, PCM on stdin, about 0.9 MB binary. Volume changes while playing would need a control channel that does not exist yet; the variant uses signals as a stand-in.
- **Permissions:** Pegel.app itself needs `NSLocalNetworkUsageDescription` and the user's consent (see point 2). Apple TVs need a one-time PIN dialog (`pinRequired`) and stored credentials.
- **Own code needed:** the wrapper, the pre-buffer, a shared timeline for sync, and reconnect handling. No root, no PTP ports.

### 8. License, maintenance, size

- **License:** Apache-2.0 with explicit patent grant. Dependencies are Mbed TLS (Apache-2.0, fetched at build) and orlp/ed25519 (zlib, vendored).
- **Maintenance:** one author, created 2026-06-19, last commit 2026-11-29, 79 stars, 13 forks, no releases. Nine open issues are the author's own roadmap, plus one open PR.
- **Use in the wild:** it ships inside the author's Windows player FXChainPlayer.
- **Security note:** the README says the sender does not authenticate the receiver by default; `setStrictReceiverAuth(true)` exists.

### Verified vs. read

| Verified here | Only read (README or code) |
|---|---|
| Builds on macOS 27.2 arm64, tests pass | Works with HomePod, Apple TV, Mac |
| AP1 handshake, pacing, sync packets, teardown on loopback | AP2 pairing and encryption against real devices |
| Live PCM through the ring, byte-exact | NTP timing accepted by a HomePod |
| Demo's `--volume` is ignored; calling `setVolume` after `start` fixes it | AP2 default of 0 dB when no volume is set |
| Two sessions scheduled within 8 ms of each other | Acoustic sync, drift over long sessions |
| About 1.2 % CPU per AP1 session | CPU with AP2 encryption |
| Local Network privacy blocks this session's binaries | Bundled mDNS browser finds the receivers |

---

## Ranked recommendation (my finds only)

1. **airplay2-sender-cpp, embedded as a library**, on one condition: the command in B4 has to succeed against "the HomePod" first. It is the least code to ship and the only permissive option. Plan for own work on sync and for the 1.5 s delay.
2. **dualpod's design** (cliairplay child processes, shared PTP daemon, audiotee), if the cliraop/cliap2 agent reports that sender working on HomePods. It is the only find whose README describes exactly this job: system audio to several HomePods in sync from a macOS menu bar app. The price is GPL-3 child binaries and, as built there, a root helper.
3. **audiosync's Rust `airplay` crate**, if PTP-grade sync to many speakers is a must and GPL-3 is acceptable. Highest capability, highest integration cost. Or simply run AudioSync (or saundo) next to Pegel and build nothing.
4. **Nyx-Refrain**, only if a short delay becomes the priority; it would first need a macOS port.
5. **airplay2-rs:** watch, do not build on (alpha, stubs).

## Housekeeping

- **Installed:** nothing via Homebrew; `cmake` via pip in `scout/venv`.
- **Left running:** nothing of mine, no daemon, no lock held, no audio settings touched.
- **Traffic to local devices:** one `nc -z` port check and one refused Python connect, both to "the HomePod" only.

Files are in `<eval>/scout/`:
- `tools/airplay_send_stdin.cpp`
- `tools/fake_raop.py`
- `tools/run_loopback.py`
- `tools/mdns_probe.py`
- `tools/noise.s16le.raw`
- `runs/` (logs and received audio of tests t1–t4)
- `readmes/` (fetched READMEs)
- `src/airplay2-sender-cpp/` (clone)
- `build/` (208 MB)
- `venv/` (155 MB)
