> Report of one of five agents that evaluated open-source AirPlay senders for Pegel on 2026-12-13, kept as
> it was written (names of devices and addresses replaced). It reflects what was known then; where it says
> the network was blocked or a speaker was not reached, [README.md](README.md) says what was found later.
> `<eval>` was a scratch folder outside the repository that no longer has to exist.

# REPORT `cliraop`: Music Assistant's command-line AirPlay senders

2026-12-13, macOS 27.2 arm64. Folder: `<eval>/cliraop/`

`REPORT.md` was not written: the harness refused the file write for a subagent report, so this message is the only copy.

**Verdict: suitable with limits, but provisional.** `cliairplay` (Music Assistant's current sender) is the right shape for Pegel, and everything except the receiver itself was verified here. **The decisive test, streaming to the HomePod "the HomePod", could not be run:** macOS Local Network privacy blocks every non-Apple binary started from this session, and the brief forbids working around it. Upstream `cliraop` alone is not suitable (no volume change while playing, AirPlay 1 only). The old `cliap2` is dead.

## The blocker

The session runs in a terminal inside IntelliJ IDEA (`launchd → idea → zsh → claude`), and that app evidently has no Local Network permission.

| Test at 15:26–15:31 | Result |
|---|---|
| `nc -vz 192.0.2.61 7000` (Apple binary) | `succeeded` |
| `scripts/conntest 192.0.2.61 7000` (own C program, plain `connect()`) | `errno=65 (No route to host) after 0 ms` |
| upstream `cliraop` to the HomePod | `tcp_connect:570 cannot connect addr=192.0.2.61, port=7000` |
| `cliairplay` to the HomePod | `[STATUS] error code=connect_failed … detail="No route to the device. macOS may be blocking local network access for this program: allow it … under System Settings > Privacy & Security > Local Network"` |

- **Audible attempts used: 0 of 8.** No RTSP byte reached the HomePod. The lock was held once, 15:26:20.971–15:26:35.444.
- **To unblock:** allow IntelliJ IDEA under System Settings > Privacy & Security > Local Network, or run the commands under "Commands for the HomePod" from Terminal.app, which is exempt.
- **Pegel will meet the same wall.** A child process counts as the app, so Pegel.app needs the Local Network permission (`NSLocalNetworkUsageDescription`) before `cliairplay` can reach any receiver.

## What the candidates really are

The names in the task are out of date. Music Assistant replaced both old tools in July 2026.

| Tool | Repository | State | License | macOS arm64 binary |
|---|---|---|---|---|
| **`cliairplay`** (unified, AirPlay 1 + 2) | `music-assistant/airplay-cli` | created 2026-07-16, v0.5.29 released today, 8 releases in the last 9 days, 13 contributors, 23 stars | binary GPL-3.0; `src/` Apache-2.0 except `cliairplay.c` (GPL-2.0-or-later) | release asset `cliairplay-macos-arm64`, 6.1 MB, static |
| `cliraop` (AirPlay 1) | `philippe44/libraop` | last commit 2026-12-12, 125 stars | `LICENSE.txt`: MIT plus third-party parts; airplay-cli's README says the RAOP core descends from GPL-2.0-or-later `raop_play` | in git: `bin/cliraop-macos-arm64`, 5.8 MB, static |
| `cliap2` (AirPlay 2, OwnTone-derived) | `music-assistant/cliairplay` | archived, deprecated since 2026-07-29 | GPL-2.0 | only inside Music Assistant ≤ 2.9.13, needs Homebrew libraries |

- Music Assistant ships no binaries in its server repo any more. Its `Dockerfile` pins `CLIAIRPLAY_VERSION=v0.5.29` and downloads the release asset. Up to 2.9.13 the folder `music_assistant/providers/airplay/bin/` held `cliraop-*` and `cliap2-*`.
- The new AirPlay 2 code is the project's own implementation. OwnTone and pyatv are named as references only.

## 1. Build, install, run

No `brew install`, no sudo. Homebrew formulae installed: none.

**Prebuilt `cliairplay` (works):**

    gh release download v0.5.29 -R music-assistant/airplay-cli -p cliairplay-macos-arm64 -p SHA256SUMS -p LICENSE -p THIRD_PARTY_NOTICES.md
    shasum -a 256 cliairplay-macos-arm64     # 7157121c…6a97, matches SHA256SUMS
    chmod +x cliairplay-macos-arm64          # the download is not executable
    ./cliairplay-macos-arm64 --check         # "cliairplay v0.5.29 check"

- Mach-O arm64, ad-hoc linker-signed, no quarantine attribute (downloaded with `gh`).
- Links only `libc++` and `libSystem`.

**Built from source (works):**

    git clone --depth 1 https://github.com/music-assistant/airplay-cli.git && cd airplay-cli
    git submodule update --init --recursive --depth 1
    make STATIC=1                            # 12 s, result bin/cliairplay-macos-arm64

- Xcode clang 21 is enough; the libraop submodule brings prebuilt static OpenSSL and codec libraries.
- The checkout with submodules is 1.3 GB (`src/airplay-cli`). It can be deleted; the binary is copied to `bin-built/`.
- The self-built binary has a different hash from the release and passed the loopback test below.

**Prebuilt upstream `cliraop` (works):** `libraop/bin/cliraop-macos-arm64` from the git checkout, after `chmod +x`. Ad-hoc signed, static. Not built from source, since the prebuilt one runs.

**Legacy `cliap2` (does not run, not built):**

- The binary from Music Assistant 2.9.13 fails with `dyld: Library not loaded: /opt/homebrew/opt/ffmpeg/lib/libavfilter.11.dylib`.
- It needs about twelve Homebrew libraries (ffmpeg, libgcrypt, libplist, json-c, libevent, libxml2, libsodium, confuse, libunistring and others), none installed here.
- I did not install them for an archived tool whose successor is the candidate.

**Problem found, with fix:** without `--if`, `cliairplay` binds to the first interface, here a VPN (`Binding to <VPN address> [utun0]`), and even a loopback connect times out. On this Mac `--if 192.0.2.85` is mandatory.

## 2. Discovery

Neither tool discovers anything. The caller browses Bonjour and passes IP, port and TXT record.

- Music Assistant browses `_airplay._tcp` and `_raop._tcp` with python-zeroconf (`provider.py`, `on_mdns_service_state_change()`).
- Pegel already lists receivers by Bonjour; it would additionally resolve address and TXT record.
- Checked with `dns-sd -L`: the HomePod is `the HomePod:7000` = 192.0.2.61, with `features=0x4A7FCA00,0x3C354BD0 flags=0x98404 model=AudioAccessory6,1 osvers=27.2.1 acl=0`.

## 3. Live PCM from stdin

Yes for both. Verified in loopback against a dummy AirPlay 1 receiver I wrote (`scripts/fake_raop.py` on 127.0.0.1; it answers RTSP and counts RTP packets). PCM was fed in real time in 100 ms chunks through a pipe.

| | `cliairplay` | upstream `cliraop` |
|---|---|---|
| Input | stdin only, one persistent stream for the process lifetime | file or `-` for stdin |
| Format | raw s16le 44.1 kHz stereo by default; `--samplerate`, `--channels`, `--bitdepth 24` (then s32le, AirPlay 2 native only) | raw s16le 44.1 kHz stereo, fixed |
| Loopback result | 890 ALAC packets = 7.10 s of audio in 7.05 s | 752 packets = 6.00 s of audio in 6.00 s |

Logs: `logs/loopback-cliairplay-raop.log`, `logs/loopback-cliraop-sender.log`, `logs/loopback-cliraop-receiver.log`. This proves the sender side on this Mac, not the behaviour of a real receiver.

## 4. Streaming to the HomePod, pairing

**Not verified: neither tool got through, because neither could open a socket.** What I can say:

- **Planned route (output of the binary before connecting):** `[AP2] auto-selected: native AP2, transient, realtime; timing=PTP; features=0x3c354bd04a7fca00; flags=0x98404`. So `cliairplay` would try native AirPlay 2 with **transient pairing: no PIN, no stored credentials**.
- **Whether the HomePod accepts that is open.** `DESIGN.md` §11 says a HomePod set to "Everyone on the same network" accepts transient pairing, while one with restricted access answers 200 with an in-band error and stays silent. Then a one-time PIN pairing is needed: `cliairplay --pair-setup --port 7000 --dacp <id> <ip>` prints `CREDENTIALS: <192 hex>`, used later as `--auth` with the same `--dacp`.
- **HomePod OS 27 quirk (read, `DESIGN.md` §5–6):** the HomePod runs 27.2.1. Such a HomePod leaves the sender's PTP clock unanswered; after 5 s the binary switches to following the HomePod's own clock. Expect several seconds of silence on a cold start. `CLIAIRPLAY_PTP_FOLLOW=1` follows from connect.
- **AirPlay 1 with upstream `cliraop`:** unknown. libraop sends `User-Agent: AirPlay/999.0.0` for `AudioAccessory` and does MFi auth-setup only when `et` contains 4; the HomePod advertises `et=0,3,5`.

### Commands for the HomePod (neither has streamed yet)

Run these once Local Network access is allowed. Take the lock first; `scripts/attempt.sh <label> <max-seconds> "<command>"` does lock, timestamps, time limit and log.

    # A: cliairplay, automatic route (expected: AirPlay 2 native, transient pairing)
    mkfifo run/homepod.cmd
    bin-prebuilt/cliairplay-macos-arm64 --protocol auto --port 7000 --volume 15 --if 192.0.2.85 \
      --cmdpipe run/homepod.cmd --client-name Pegel --debug 5 \
      --txt "acl=0 features=0x4A7FCA00,0x3C354BD0 flags=0x98404 model=AudioAccessory6,1 protovers=1.1 srcvers=1005.13.2 osvers=27.2.1" \
      192.0.2.61 < ../shared/testton.s16le.raw &
    printf 'START_UNIX_MS=0\nACTION=START\n' > run/homepod.cmd     # after "[STATUS] connected"
    printf 'ACTION=STOP\n' > run/homepod.cmd                        # after the tone

    # B: upstream cliraop, AirPlay 1
    bin-prebuilt/cliraop-macos-arm64 -p 7000 -v 15 -a -t 0,3,5 -o AudioAccessory6,1 -d 6 192.0.2.61 - \
      < ../shared/testton.s16le.raw

Variants for A if it fails: `--protocol raop` (legacy AirPlay 1), `--protocol airplay2-compat`, `--timing ntp`.

## 5. Several receivers, sync, volume, add and remove

One process per receiver. Sync is the caller's job. This section is read from Music Assistant's code and the binary's docs; only the single-process parts were verified here.

**How Music Assistant keeps them in sync** (`music_assistant/providers/airplay/`):

1. One `cliairplay` per receiver, each fed the same PCM through its own ffmpeg (`stream_session.py`, `_audio_streamer()`, slices of 200 ms, `AIRPLAY_FEED_SLICE_MS`).
2. It waits until every process reports `[STATUS] connected` and `[STATUS] audio`.
3. It writes the **same wall-clock instant** to every command pipe: `START_UNIX_MS=<unix ms>` then `ACTION=START` (`stream.py:827`). The meaning is that the first stdin sample is audible exactly then. The caller does no NTP arithmetic.
4. The instant is now plus a lead: 400 ms solo, 500 ms warm group, 2500 ms cold group (`constants.py:214–221`, `stream_session.py:1540` `_anchor_start_unix_ms()`).
5. Each binary answers `[STATUS] started requested_unix_ms= at_unix_ms=`. If one had to move the instant, all are re-started at the largest reported one, up to 4 rounds (`stream_session.py:1726` `_start_members()`).
6. A per-receiver offset in ms is added to that receiver's instant (`sync_adjust`, `helpers.py:75`).
7. For AirPlay 2 with PTP, one `cliairplay --ptp-daemon` per host owns UDP 319/320 and all streams attach with `--ptp-shared` (`provider.py:1361`, `stream.py:1424`).

Pegel would have to do steps 2–5 and 7 itself.

- **PTP daemon without root on macOS: verified.** `cliairplay --ptp-daemon --if 127.0.0.1` ran as my user and `lsof` showed `UDP *:319` and `*:320` bound (`logs/ptp-daemon-probe.log`). It exits on SIGTERM.
- **Not tested:** whether macOS' own AirPlay stack claims 319/320 while the system itself is sending or receiving AirPlay.
- **HomePods on OS 27 in a group (read):** a followed HomePod runs on its own clock, measured 3–7 ppm off, and slowly drifts against the others.
- **Add while playing (read):** start another process and send `START_JOIN=1` with an instant after its `[STATUS] clock_ready … ready_at_unix_ms`. The caller keeps a ring of recent audio to prime it (`stream_session.py`, `add_client()`).
- **Remove while playing:** `ACTION=STOP` to that process; the others are separate processes.
- **Upstream `cliraop`:** `-ntp <file>` writes the current NTP time, `-n <ntp>`/`-nf <file>` plus `-w <ms>` start at a shared instant. The `cliraop` shipped with Music Assistant 2.9.13 has the matching `-ntp`, `-ntpstart` and `-wait` options.

**Volume per receiver while playing:**

- `cliairplay`: write `VOLUME=<0-100>` (or `VOLUME_DB=<dB>`) to that receiver's command pipe; `--volume` sets the start level. The scale is linear in dB over −30…0, and 0 mutes.
- **Verified in loopback:** `VOLUME=20` written at 15:30:34.490 arrived as RTSP `SET_PARAMETER volume: -24.000000` in the same millisecond; `--volume 15` arrived as `-25.500000` at connect.
- Upstream `cliraop`: only `-v` at start. There is no volume command while playing.

## 6. Delay and CPU

- **Delay (read, `DESIGN.md` §6):** AirPlay 2 native uses a fixed 2000 ms render lead, clamped to the window the device reports, plus the start lead of 400 ms. The binary prints the real figure after connect: `[STATUS] latency lead_ms=… warm_lead_ms=…`.
- **Delay in loopback (AirPlay 1):** `cliairplay` reported `player latency is 2250 ms`, upstream `cliraop` 1250 ms (its default `-l` is 1 s). Each includes the 250 ms my dummy claimed.
- So about 2 s behind the Mac, as the Pegel README assumed. Not measured on a real receiver.
- **CPU, loopback, ALAC encoding included:**

| | CPU time | Wall time | Share of one core | Memory |
|---|---|---|---|---|
| `cliairplay` | 0.06 s | 7 s | under 1 % | 7 MB |
| upstream `cliraop` | 0.51 s | 8 s | about 6 % | 6.6 MB |

AirPlay 2 adds ChaCha20 encryption and PTP; not measured.

## 7. How Pegel would drive it

**`cliairplay`: one child process per receiver, three channels.**

- **Arguments:** `[options] --cmdpipe <fifo> <ip>`. Needed: `--protocol auto`, `--port`, `--txt "<TXT record>"`, `--if <local ip>`, `--volume`; optionally `--auth`, `--ptp-shared`, `--latency <ms>`, `--client-name`.
- **stdin:** the PCM.
- **Named pipe, one `KEY=VALUE` per line:** `START_UNIX_MS=` + `ACTION=START`, `ACTION=FLUSH`, `ACTION=PAUSE|PLAY`, `ACTION=STANDBY`, `ACTION=STOP` (ends the process, exit 0), `VOLUME=`, `VOLUME_DB=`, `TITLE=`/`ARTIST=`/… + `ACTION=SENDMETA`.
- **Output to parse, on both stdout and stderr:** `[STATUS] route|connected|clock_ready|audio|started|playing|stopped|eof|receiver_closed|error code=…` and `[EVENT] remote command=…` (`DESIGN.md` §12).
- **Verified in loopback:** connect, `[STATUS] audio buffered_ms=92`, `START` acknowledged with the exact requested instant, `VOLUME`, `STOP` → RTSP TEARDOWN, `[STATUS] stopped`, exit 0. The binary removes the pipe on exit.
- There is no HTTP or JSON API and no library interface. libraop's `raop_client.h` is a C library for AirPlay 1 only.

**Upstream `cliraop`:** arguments only (`-p -v -l -w -n -nf -e -a -t -m -o -s -P -d`). The keys `p`, `r`, `s`, `q` of `-i` are switched off when the input is stdin (`cliraop.c:258–260`).

**To ship in the app bundle:** one 6.1 MB binary (arm64; an x86_64 asset exists), signed with Pegel's identity, plus `LICENSE` and `THIRD_PARTY_NOTICES.md` from the release. The binary is GPL-3.0; it would run as a separate process.

**Open design point for Pegel (not tested):** I did not check how the binary copes with a capture device whose clock differs slightly from its own. Music Assistant passes `--clock-offset-ns`/`--clock-rate-ppb` (`helpers.py:57`), which the README does not document.

## 8. License, maintenance, size

See the table under "What the candidates really are". Additional points:

- `cliairplay` is five months old and changes almost daily. Pin a version, as Music Assistant does.
- Its command-pipe contract is built for Music Assistant and may change between versions.

## Verified and not verified

| Verified here | Only read | Not done |
|---|---|---|
| Both binaries run on macOS 27.2 arm64; `cliairplay` builds from source | Multi-room mechanism in Music Assistant | Any connection to the HomePod |
| Live stdin PCM, start at a commanded instant, volume change, stop (loopback, AirPlay 1) | Late join, removal | Which pairing the HomePod accepts |
| Route the binary picks for the HomePod's TXT record | HomePod OS 27 clock behaviour, delay figures for AirPlay 2 | Two receivers in sync |
| PTP daemon binds 319/320 without root | | Building legacy `cliap2` |
| `--if` is required on this Mac; Local Network privacy blocks the session | | |

No process of mine is left running, the lock is released, and no pipes remain.

Files are in `<eval>/cliraop/`:
- `bin-prebuilt/` (`cliairplay-macos-arm64`, `cliraop-macos-arm64`, `LICENSE`, `SHA256SUMS`, `THIRD_PARTY_NOTICES.md`)
- `bin-built/cliairplay-macos-arm64`
- `bin-ma-2.9.13/` (legacy `cliap2-macos-arm64`, `cliraop-macos-arm64`)
- `scripts/` (`attempt.sh`, `conntest.c`, `fake_raop.py`, `loopback_cliairplay.py`, `pace.py`)
- `logs/`
- `src/` (`airplay-cli`, `libraop`, `ma-server`, `cliairplay`)
