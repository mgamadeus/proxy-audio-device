> Report of one of five agents that evaluated open-source AirPlay senders for Pegel on 2026-12-13, kept as
> it was written (names of devices and addresses replaced). It reflects what was known then; where it says
> the network was blocked or a speaker was not reached, [README.md](README.md) says what was found later.
> `<eval>` was a scratch folder outside the repository that no longer has to exist.

# node_airtunes family (JavaScript AirPlay senders) for Pegel

**Verdict: suitable with limits, but the decisive point is unproven.** I could not test whether the HomePod "the HomePod" accepts it: macOS Local Network privacy blocks `node` when started from this terminal (IntelliJ IDEA), and the brief says not to work around that. The multi-device model itself fits Pegel exactly, verified on loopback mock receivers only.

`REPORT.md` was not written: the harness refuses report files from subagents, so this message is the report. Evaluated 2026-12-13 on macOS 27.2, Apple Silicon, Node v22.20.0, in `<eval>/airtunes/`.

## Which fork

| Repo | State | Notes |
|---|---|---|
| `openairplay/node_airtunes` (original) | last push 2016-11-20, BSD-2, 271 stars, 20 open issues | AirPlay 1 only. Open issues #47 "stream to HomePod stops after 1-2 mins" and #49 "AirPlay 2 support?" |
| `mcfisto/node_airtunes2` → `xuan25/node_airtunes2` | 2020-05 / 2023-09, BSD-2 | npm `airtunes2` 2.0.0 |
| `ciderapp/node_airtunes2` (Cider team) | AGPL-3.0, 32 stars, `main` 2024-05-18, branch `izanami` 2025-10-19, v2.4.9, issues disabled, not on npm | Has the AirPlay 2 path. `izanami` differs from `main` by one line in `lib/`. |
| **`bertrandda/node-airtunes2`** → npm **`node-airtunes2` 2.5.0** (2026-01-08) | AGPL-3.0, fork of Cider `main`, cleanup plus "Upgrade cpp for node 24", issues disabled, 0 stars | **Tested.** Newest release of the multi-device line and installable from npm. |
| `sonn-audio/node-airplay-sender` → npm `@lox-audioserver/node-airplay-sender` 0.4.10 | last commit 2026-06-28, AGPL-3.0, 2 stars | TypeScript port without native code, but one sender per receiver. Its own description says "AirPlay 2 control/auth, best-effort audio". Installed and loads (10 MB); not tested further. |
| `afaden/babelpod` | MIT, last push 2023-11-13 | Pins a Cider commit and calls `airtunes.add(host, {port, volume})` without `airplay2`. Open issues #17, #18, #25 report no audio on HomePod (2023). |

No fork has an issue about audioOS or tvOS 26/27, because both maintained forks have issues switched off. The last documented HomePod test is the Cider README's "HomePod mini, tvOS 15.4.1".

## 1. Build and install (verified)

```
cd <eval>/airtunes/test && npm init -y && npm install node-airtunes2@2.5.0
# added 176 packages in 9 s; node_modules 57 MB, the library itself 1 MB
```

- **Native module:** `airtunes.node` (ALAC encoder and AES) ships in the npm tarball as a prebuilt x86_64 binary. `npm config get ignore-scripts` is `true` on this Mac, so the implicit `node-gyp rebuild` did not run.
- **Compiling by hand:** `node_modules/.bin/node-gyp rebuild` ends with `gyp info ok` (arm64, 34 s, warnings only). Loading that binary segfaults (exit 139).
- **Consequence:** the library already skips the native module on darwin and uses pure JS, so nothing native is needed on macOS. The cost is that "ALAC" is only uncompressed framing: 1428-byte packets, about 1.43 Mbit/s per receiver.
- **Side effects outside my folder:** npm's cache in `~/.npm`, and node-gyp headers in `~/Library/Caches/node-gyp` (64 MB), which I removed again. No brew formula installed.

## 2. Discovery (not working from this terminal, and not part of the library)

The library has no discovery; its examples use `mdns-js`. `node test/scan.js` (4 s, `_raop._tcp` and `_airplay._tcp`) printed `found 0 service(s)`, while `dns-sd` lists all receivers. This is most likely the same Local Network block as in section 4. Pegel would browse with `NWBrowser` anyway and pass host, port and TXT record to the sender.

## 3. Live PCM from stdin (verified on loopback)

Input is raw s16le, 44.1 kHz, stereo only, via `airtunes.write(chunk)` or `pcm.pipe(airtunes)`. `node livetone.js 12 | node multi.js 15001 15002` fed a real-time stream in 10 ms chunks for 9.5 s: 0 sequence gaps and 127.2 packets/s at the mock (nominal 125.3). From the code: if stdin runs dry, the library sends silence and emits `buffer buffering`.

## 4. HomePod "the HomePod" (not verified)

One attempt, 2026-12-13 15:28:29 to 15:28:31 CET, lock taken and released. Nothing was audible, because no TCP connection came about:

```
app| resolved the HomePod -> 192.0.2.61
lib| needPss false false false / transient true / needPin false / mode-atv 0
lib| rtsp_socket
app| EVENT device 192.0.2.61:7000 stopped ""
```

A plain socket shows the cause: `net.connect(7000,'192.0.2.61')` from node gives `connect EHOSTUNREACH 192.0.2.61:7000 - Local (192.0.2.85:60528)`. From the same shell, Apple's `nc -vz 192.0.2.61 7000` succeeds and `ping` answers. The process chain is node ← claude ← zsh ← IntelliJ IDEA. Seven of the eight audible attempts are unused.

To run the test, allow Local Network for IntelliJ IDEA (System Settings → Privacy & Security → Local Network) or use a terminal that has it. This command takes the lock, plays at volume 15 and stops hard after 5 s:

```
cd <eval>/airtunes/test && ./run-attempt.sh file-ap2 'cat ../../shared/testton.s16le.raw | node play.js --host the HomePod --port 7000 --volume 15 --seconds 5 --wait-ready --watchdog 25 --txt "cn=0,1,2,3" --txt "et=0,3,5" --txt "ft=0x4A7FCA00,0x3C354BD0" --txt "sf=0x98404" --txt "am=AudioAccessory6,1" --txt "tp=UDP" --txt "vs=1005.13.2"'
```

For the live variant, replace `cat …raw |` with `node livetone.js 8 |` and drop `--wait-ready`.

What the library would do with the HomePod comes from reading `lib/rtsp.js`. Only the first two requests are confirmed, on a loopback mock given the HomePod's TXT record: `OPTIONS *`, then `POST /pair-setup`, User-Agent `AirPlay/409.16`.

- **With `airplay2: true`:** AirPlay 2 realtime audio stream (`type 0x60`) with NTP timing, not PTP. Authentication is HomeKit transient pairing (`X-Apple-HKP: 4`, SRP with fixed PIN 3939), so no PIN entry and no stored credentials. the HomePod's flags `sf=0x98404` (no PIN, no password) select this path.
- **Request sequence after pairing:** encrypted `SETUP` → `SETPEERS` → `SETUP` (stream) → `RECORD` → `SET_PARAMETER volume` → `FLUSH` → event `ready`. Volume is set before audio is relayed; audio packets are ChaCha20-Poly1305 encrypted.
- **Receivers with PIN or password:** event `need_password`, answered with `airtunes.setPasscode(key, pin)`.
- **With `airplay2: false`:** classic RAOP (`OPTIONS → ANNOUNCE → SETUP → RECORD`). Not tried against the HomePod.
- **Weak spot seen:** the socket error code is lost. `EHOSTUNREACH` surfaced only as status `stopped`; the `rtsp_socket` error is emitted after `removeAllListeners()`, so no listener receives it.

## 5. Several receivers, sync, volume, add/remove (verified on two loopback mocks, classic RAOP path)

One shared stream: every device gets the same packets with the same sequence number and RTP time (both mocks ended at `seq 1183, rtptime 504616`). Real acoustic sync between HomePods is unverified.

```js
const AirTunes = require('node-airtunes2'); const airtunes = new AirTunes()
process.stdin.on('data', c => airtunes.write(c))
airtunes.add(ip, { port: 7000, volume: 15, airplay2: true, txt: [...], debug: false })  // key = "ip:port"
airtunes.setVolume('ip:port', 10, cb)   // per device, 0..100 maps to "volume: -30..0" dB
airtunes.stop('ip:port')                // remove one device, the others keep playing
airtunes.stopAll(cb)
airtunes.on('device', (key, status, desc) => …)  // seen: pair_success, ready, stopped, pair_failed
airtunes.on('buffer', status => …)               // seen: buffering, playing
```

The run in `logs/mock-multi-*.log`:

| Time | Action | Seen at the mock |
|---|---|---|
| 0 s | add A, volume 15 | `volume: -25.5` |
| 2.5 s | add B while playing, volume 20 | `volume: -24`, joined at `seq 306` |
| 4 s | A → 10 | `volume: -27` on A only |
| 5 s | B → 5 | `volume: -28.5` on B only |
| 6 s | stop A | TEARDOWN on A; B continues with 0 gaps |
| 7.5 s | add A again | new session on A |
| 9.5 s | `stopAll` | both torn down |

## 6. Delay and CPU

- **Delay:** the library schedules playback 2 s ahead (sync packets show `rtp_next − rtp_now = 88200 frames` at the mock; hard-coded in three files). The input buffer adds up to 0.8 s, because playback starts when half of the 200 packets are filled. From the code that gives about 2.8 s live, or about 2.1 s with `config.packets_in_buffer` reduced; acoustic delay could not be measured here.
- **CPU:** 3.9 % of one core for the 9.5 s two-device run including start-up, RSS 59 to 69 MB. AirPlay 2 adds JS encryption: `bench-encrypt.js` measured 0.037 ms per packet, about 0.5 % of a core per receiver.

## 7. How Pegel would drive it, and what ships

Pegel would run it as a child process with PCM on stdin. Control needs a small wrapper of our own (about 100 lines, like `test/play.js`) that reads JSON commands for add, remove and volume on a second pipe and prints events as lines. The repo's `examples/play_stdin.js` does this over a WebSocket on port 8980, but pulls in Chromecast code. The library logs unconditionally with `console.log`, so events need their own channel or a prefix.

| Packaging | Size | Ran against mock |
|---|---|---|
| Node binary plus esbuild bundle (`play.bundle.js`) | 111.3 MB + 0.83 MB | binary and bundle run together only as the single executable below |
| `node --experimental-sea-config` + postject, ad-hoc signed | 111.3 MB (35.9 MB zipped) | yes |
| `bun build --compile` (bun 1.3.11) | 61.9 MB (22.5 MB zipped) | yes; `stopAll` throws an unhandled rejection after teardown (wrong `this`), harmless |

Not tested: signing inside Pegel.app with hardened runtime (Node and bun should need the JIT entitlement) and the project's own `pkg` route. The Local Network prompt should then appear for Pegel, since the helper is its child; Pegel needs `NSLocalNetworkUsageDescription`.

## 8. License, maintenance, size

- **License:** AGPL-3.0 for the Cider line and both 2026 ports; only the ancestors without AirPlay 2 are BSD-2. That is fine for private use and a constraint if Pegel is ever distributed.
- **Maintenance:** one person each, last release 2026-01 (`node-airtunes2`), no issue trackers.
- **Size:** 1 MB of JS (`lib/rtsp.js` is 1807 lines), 21 runtime dependencies.

## Verified vs. read

- **Verified here:** install, native build and its segfault, live stdin streaming, events, multi-device add/remove/volume, shared timing values, 2 s scheduling, CPU, the two single-executable variants, and the Local Network block. All streaming evidence is protocol-level against my own loopback mock (`test/mock-raop.js`), classic RAOP path.
- **Only read in code:** the AirPlay 2 path beyond the first two requests (pairing, SETUP, encryption, NTP timing).
- **Not verified:** anything on the real HomePod.

No process is left running and `shared/homepod.lock` is free. One slip: a cleanup command of mine ran `rmdir` on the lock without checking who held it; the shared folder's modification time (15:31:21, before that command) shows it removed nothing.

Files are in `<eval>/airtunes/`:
- `test/play.js` (minimal sender)
- `test/livetone.js`
- `test/multi.js`
- `test/mock-raop.js`
- `test/run-attempt.sh`
- `test/scan.js`
- `test/bench-encrypt.js`
- `bundle/pegel-airplay-sea`
- `bundle/pegel-airplay-bun`
- `logs/`
- `src/` (clones)
