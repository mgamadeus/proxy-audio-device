> Report of one of five agents that evaluated open-source AirPlay senders for Pegel on 2026-12-13, kept as
> it was written (names of devices and addresses replaced). It reflects what was known then; where it says
> the network was blocked or a speaker was not reached, [README.md](README.md) says what was found later.
> `<eval>` was a scratch folder outside the repository that no longer has to exist.

**Verdict: suitable with limits.** OwnTone 29.4 builds here without root, finds all six receivers, and streamed live PCM from a named pipe to the HomePod "the HomePod" over AirPlay 2 with no pairing or PIN, with volume and enable/disable driven through the JSON API.

`REPORT.md` was not written: the harness blocks sub-agents from writing report files, so this message is the report — please save it to `<eval>/owntone/REPORT.md` if needed.

The limits:
- **No macOS package:** it needs an own build plus 9 Homebrew dylibs (or static linking).
- **Delay:** about 3 s at default settings, about 1.2 s with `start_buffer_ms = 500`.
- **Ports:** it binds UDP 319/320 for PTP.
- **Pairing:** one intermittent pairing failure on re-enable.
- **Pipe autostart:** it did not fire on large blocking writes.
- **Multi-receiver sync:** not tested, because only "the HomePod" was allowed.

Everything about playback is protocol-level evidence (session established, requests answered without error, player position advancing). Nobody listened. Tested 2026-12-13, 15:23–15:45 CET, on macOS 27.2.1 arm64.

## 1. Build / install / run

There is no ready-made binary for macOS:
- **Homebrew:** `brew info owntone` → `No available formula with the name "owntone"`; `gh search repos "homebrew owntone"` → `[]`.
- **MacPorts:** not installed here; upstream calls its own MacPorts recipe possibly out of date.
- **GitHub releases:** source tarball only. Upstream's macOS path is its CI workflow `.github/workflows/macos.yml`, which uses Homebrew libs and `sudo make install` of libinotify-kqueue.

The lightest route that worked, without sudo:
1. **Release tarball instead of git.** It ships `configure` and the generated parsers, so automake, bison 3 and flex are not needed: `gh release download 29.4 -R owntone/owntone-server -p 'owntone-29.4.tar.xz'`.
2. **Homebrew formulae I installed: `confuse` 3.4 and `libplist` 2.8.1** (no dependencies). Already present and used: libevent, libgcrypt, libgpg-error, json-c, libsodium, libunistring, sqlite, pkgconf.
3. **libinotify-kqueue** (required, not in Homebrew): release tarball 20240724, built static into `prefix/` with `./configure --prefix=$P --enable-static --disable-shared && make install`.
4. **FFmpeg** (required; the Homebrew formula would pull 8 more formulae): n9.1 built static into `prefix/` in 117 s with `configure --prefix=$P --disable-programs --disable-doc --disable-autodetect --enable-static --disable-shared --disable-debug --disable-network --disable-avdevice`.
5. **OwnTone** configure (30 s) and make (seconds):

```sh
export LIBPROTOBUF_C_CFLAGS="-DPROTOBUF_NOT_USED" LIBPROTOBUF_C_LIBS="-lm" \
  PKG_CONFIG_PATH="$P/lib/pkgconfig:/opt/homebrew/opt/sqlite/lib/pkgconfig:/opt/homebrew/lib/pkgconfig" \
  PKG_CONFIG="/opt/homebrew/bin/pkg-config --static" CC=/usr/bin/clang \
  CFLAGS="-O2 -I$P/include -I/opt/homebrew/include" LDFLAGS="-L$P/lib -L/opt/homebrew/lib"
../owntone-29.4/configure --prefix=$O/inst --sysconfdir=$O/inst/etc --localstatedir=$O/run \
  --disable-spotify --disable-lastfm --disable-mpd --disable-webinterface --without-libwebsockets \
  --without-avahi --without-alsa --without-pulseaudio --without-pipewire \
  --disable-install_systemd --disable-install_user --disable-install_conf_file --with-user=$(id -un)
make -j12 OWNTONE_LIBS="<value from src/Makefile with the framework flags repaired>"
```

Problems and fixes:

| Problem | Fix |
|---|---|
| `configure: error: Package 'libprotobuf-c' not found` although Spotify is disabled (the bundled librespot-c sub-configure always runs) | Dummy `LIBPROTOBUF_C_CFLAGS` / `LIBPROTOBUF_C_LIBS` as above; protobuf-c is then neither needed nor linked |
| Link fails with `clang: error: no such file or directory: 'CoreVideo'` (configure mangles the static FFmpeg flags into `-framework CoreFoundation CoreVideo CoreMedia`) | Pass `OWNTONE_LIBS` to make with `-Wl,-framework,CoreFoundation -Wl,-framework,CoreVideo -Wl,-framework,CoreMedia` |
| Library scanning cannot be compiled out (Chromecast is off by default) | Point `directories` at a folder holding only the pipe; the scan takes 0 s |

The result is `src/otbuild/src/owntone` (`owntone 29.4`). `/api/config` reports it built without Spotify, LastFM, Chromecast, MPD, websockets, ALSA, PipeWire and web interface. It runs as the normal user in the foreground and could bind PTP ports 319/320 without root. Two harmless notes: stdout prints `Failed to set ownership on logfile: Operation not permitted`, and with `-f` no PID file is written despite `-P`.

Minimal config (`owntone.conf` in the folder), with database, cache and log in `run/` and the API on port 13689:

```
general {
	uid = "the owner"
	db_path = ".../owntone/run/songs3.db"
	logfile = ".../owntone/run/owntone.log"
	loglevel = debug                     # "log" for production
	cache_dir = ".../owntone/run/cache"
	trusted_networks = { "localhost" }
	ipv6 = no
	speaker_autoselect = no
	websocket_port = 0
	start_buffer_ms = 2250               # default; 500 also tested
}
library {
	name = "pegel-eval"
	port = 13689
	directories = { ".../owntone/run/pipes" }   # contains only the fifo "pegel"
	pipe_autostart = true
	pipe_sample_rate = 44100
	pipe_bits_per_sample = 16
}
audio { nickname = "local-disabled"  type = "disabled" }
mpd { port = 0 }
```

Start command (`start.sh`):
`owntone -f -c owntone.conf -P run/owntone.pid -s src/otbuild/sqlext/.libs/owntone-sqlext.so -w run/empty-web --mdns-no-rsp --mdns-no-daap --mdns-no-cname --mdns-no-web`

The `--mdns-no-*` flags stop it announcing itself on the network. `-s` is needed because the SQLite extension is not installed.

## 2. Discovery

Verified. Right at start the log lists all six receivers from `shared/receivers.txt`, and `GET /api/outputs` returns them as type "AirPlay 2": the second MacBook, the HomePod, this Mac, the Mac mini, the Apple TV, the third-party streamer.

the HomePod has id `143840648700991`, the decimal form of its device id `<device id>`, so it is stable. Discovery only reads Bonjour; nothing is contacted until an output is selected (checked in code and log).

## 3. Live PCM from a named pipe

Verified, with one quirk.
- **How it works:** a fifo inside a library directory appears as a track with `data_kind: pipe`. With `pipe_autostart = true` the daemon starts playing when data arrives and goes to "pause" when the writer stops.
- **Formats:** raw PCM, stereo, 16 or 32 bit, 44100/48000/88200/96000 Hz, set by `pipe_bits_per_sample` and `pipe_sample_rate` (read from `src/inputs/pipe.c`; only 44.1 kHz/16 bit tested). Stdin is not supported, only the fifo.
- **Local test without network** (`local_pipeline_test.py`, daemon with an extra `fifo` output): the tone written in 10 ms chunks came back out.
- **Quirk:** `cat testton.s16le.raw > pipe` (one large blocking write) did not trigger autostart in 2 of 2 tries; the fifo stayed full and the daemon never read it. Writing 10 ms chunks at real-time pace (`feed.py`, which is how Pegel would write) triggered it 11 of 11 times. I did not establish the cause.
- **Pipe close:** when the writer closes the pipe, the last 2.25 s still in the start buffer are dropped (`Source is not providing sufficient data, temporarily suspending playback`, then FLUSH). This does not matter for a continuous feed.

## 4. Streaming to the HomePod "the HomePod"

Verified at protocol level. **No pairing, PIN or password was needed.** the HomePod announces `acl=0` and status flags `0x98404` (no PIN, password or one-time-pairing bit), so OwnTone uses HomeKit transient pairing.

The commands that streamed, wrapped in `play_test.sh a3 volume` (run with `PAD=2.5`), which also takes the lock and checks volume and selection first:

```sh
./start.sh &
curl -X PUT "http://127.0.0.1:13689/api/outputs/143840648700991" --data '{"volume":15}'
curl -X PUT "http://127.0.0.1:13689/api/outputs/set" --data '{"outputs":["143840648700991"]}'
python3 -I feed.py ../shared/testton.s16le.raw run/pipes/pegel 2.5    # 4 s tone + 2.5 s silence
```

Decisive log lines of that run (`run/owntone.log`, 15:42:35–15:42:51):

```
airplay: Status flags from 'the HomePod' was 623620: cable attached 1, one time pairing 0, password 0, PIN 0
airplay: device_start: Sending pair setup 1 / pair setup 2 to 'the HomePod'
airplay: Ciphering setup of 'the HomePod' completed succesfully, now using encrypted mode
airplay: pair_success: Sending SETUP (session) / RECORD / SETPEERS / SETUP (stream) to 'the HomePod'
airplay: Setting up AirPlay session 98127682 to 192.0.2.61
airplay: Negotiated UDP streaming session; ports d=54742 c=64296 e=50675
airplay: Sending volume -25.500000 to 'the HomePod'            (= 15 %)
airplay: Start sync packet sent to 'the HomePod': ... timing=PTP
airplay: Sending volume -27.000000 to 'the HomePod'            (API: 10 %)
airplay: Sending volume -25.500000 to 'the HomePod'            (API: 15 %)
airplay: flush: Sending FLUSH to 'the HomePod'                 (writer closed)
airplay: device_stop: Sending TEARDOWN to 'the HomePod'        (output deselected)
```

During the run the API showed `state=play` with `item_progress_ms` rising from 70 to 4250. The whole log has no "was negative" response and no line mentioning retransmits.

Attempt log — 5 audible attempts, all on the HomePod at 15 %, tone −30 dBFS:

| # | Feed start | Player "play" (approx.) | What | Result |
|---|---|---|---|---|
| – | 15:31:20 | – | select the HomePod | Failed at `connect()`, no audio (see Local Network below) |
| – | 15:35:51 | – | select the HomePod + `cat` into pipe | Probe OK, autostart did not fire, no session, no audio |
| 1 | 15:41:56.7 | 15:41:59.7–15:42:01.4 | plain 4 s tone | Session OK; 1.75 s played, tail dropped at pipe close |
| 2 | 15:42:37.1 | 15:42:40.0–15:42:44.0 | volume 15 → 10 → 15 while playing | Both volume commands sent, HTTP 204 |
| 3 | 15:43:11.1 | 15:43:14.1–15:43:15.2 | disable, re-enable after 2 s | Disable OK; **re-enable failed** (HTTP 400, pairing error) |
| 4 | 15:43:45.6 | 15:43:48.6–15:43:49.6, rejoin 15:43:52 | same again | Disable OK, re-enable OK (new session in about 0.7 s) |
| 5 | 15:44:19.4 | 15:44:20.6–15:44:24.6 | `start_buffer_ms = 500` | Session OK, no errors |

**Local Network privacy.** At 15:31 every LAN connection from this process tree failed:
- My own test binary got `connect(192.0.2.61:7000) = -1 errno=65 (No route to host)`, while Apple's `/usr/bin/nc` to the same port succeeded.
- OwnTone logged `device_probe: Error sending GET /info (probe) to 'the HomePod'` and `The AirPlay 2 device 'the HomePod' failed to activate`.
- The responsible app for this session is IntelliJ IDEA (its terminal). I did not work around the block.
- At 15:35:35 the same test binary connected, with no change on my side. Presumably the permission was granted in between.

I expect the helper to be covered by Pegel's own Local Network permission, so Pegel will need it.

## 5. Several receivers, per-receiver volume, add/remove while playing

- **Several at once, in sync:** not tested, since only the HomePod was allowed. From code and docs it is designed for this: one master session, PTP or NTP timing per receiver, all outputs on the same RTP timeline.
- **Volume per receiver:** verified on the HomePod while playing. 0–100 maps linearly to −30…0 dB.
  - New receivers start at 50 % (or the current master volume), so Pegel must set the volume before enabling an output.
  - Volume can be set on a disabled output and persists in the database across restarts (verified).
- **Remove while playing:** verified. TEARDOWN is sent immediately.
- **Add while playing:** verified once (attempt 4: new session and sync packet 0.7 s after the call). In the local fifo test a re-enabled output got audio again 2.27 s after the call, which is the start buffer.
- **Re-enable failure:** attempt 3 failed when re-enabling 2 s after disabling. The log shows `Pairing step 2 response from 'the HomePod' error: Device returned an authentication failure`, then `The AirPlay 2 device 'the HomePod' requires a valid PIN or password`. The API answers HTTP 400 and the output stays disabled. That is one failure in 7 pairing handshakes; Pegel should retry on 400.

Calls Pegel would make (all verified except the last; they answer `204 No Content`, or 200 with JSON for GET):

```sh
GET  /api/outputs                                   # id, name, type, selected, volume, requires_auth, needs_auth_key
PUT  /api/outputs/{id}        {"volume": 15}        # works whether enabled or not
PUT  /api/outputs/{id}        {"selected": true}    # enable (while stopped: probe only); 400 if the receiver refuses
PUT  /api/outputs/{id}        {"selected": false}   # disable
PUT  /api/outputs/set         {"outputs": ["id1","id2"]}   # exactly these, all others off
PUT  /api/player/volume?volume=10&output_id={id}    # alternative volume call
GET  /api/player                                    # state stop/pause/play, item_progress_ms
PUT  /api/player/stop
PUT  /api/outputs/{id}        {"pin": "1234"}       # device verification (not tested)
```

Not verified:
- `PUT /api/outputs/{id}/toggle`.
- Websocket push notifications; this build has no libwebsockets, so Pegel would poll.
- Starting the pipe explicitly: `POST /api/queue/items/add?uris=library:track:1&playback=true` returned 200 but did not start playback in my one try, which had no output enabled.

## 6. Delay, CPU, memory

Delay added by the daemon. The default is `start_buffer_ms = 2250`; the upstream config comment says "due to old Airplay device hardcoding. You may be able to reduce this to 500 ms".

| Setting | Local fifo output, measured | the HomePod: first PCM chunk → player position 0 |
|---|---|---|
| 2250 ms (default) | 2272 / 2295 ms | 2.97 / 3.00 / 3.01 s |
| 500 ms | 521 ms | 1.23 s |

The extra 0.7 s on the HomePod is session setup, which only starts when pipe data arrives; a live stream then stays that far behind. The values are the player's PTP-synchronised schedule, not an acoustic measurement. Whether the HomePod plays cleanly at 500 ms cannot be judged without listening; the protocol showed no error.

| State | CPU (one core) | RSS |
|---|---|---|
| Idle, 6 receivers discovered | 0.0–0.3 % | 15–19 MB |
| Streaming to the HomePod (ALAC + encryption) | 1.3–3.6 % by `ps`; 0.20 s CPU time per attempt of about 7 s streaming | 21–23 MB |

## 7. How Pegel would drive it

As a child process plus local HTTP: Pegel starts `owntone -f -c <generated config>`, writes s16le PCM into the fifo in small chunks, and uses the JSON API on 127.0.0.1 for the receiver list, enable/disable and volume. There is no library mode.

What would ship in the app bundle:
- **Binary:** `owntone`, 22.4 MB stripped with a full static FFmpeg. A trimmed FFmpeg should shrink this a lot; I did not try.
- **SQLite extension:** `owntone-sqlext.so`, 51 KB.
- **Dylibs:** 9 from Homebrew, about 5.3 MB, or link them statically: libgcrypt, libgpg-error, libplist, json-c, libevent (+ `_pthreads`), libsodium, libconfuse, libsqlite3 (needs unlock-notify; Homebrew's has it), libunistring. System libs cover libxml2, libcurl, libz and libicucore.
- **Runtime files:** generated config, fifo, database and cache directory, e.g. in Application Support.

Points to know:
- **UDP 319/320 (PTP):** the daemon binds them for AirPlay 2 receivers that support PTP. Only one process can own them; whether this collides with macOS' own AirPlay sending at the same time was not tested. Upstream offers a shared `airptpd` and a hidden per-device option `ptp_disable`.
- **API binding:** it listens on all interfaces (`*:13689`). `trusted_networks = { "localhost" }` is set, but I did not test that LAN clients are refused.
- **HomePods:** nothing special was needed for the HomePod.
  - Upstream docs: if a speaker deselects itself with `ANNOUNCE request failed in session startup: 400 Bad Request`, set Home app → "Allow Speakers & TV Access" → "Everyone" / "Anyone on the Same Network".
  - HomePod OS 27 rejects unknown user agents (issue #2042): `Response to GET /info from '…' was negative, aborting (403 Forbidden)`. 29.4 already defaults to `AirPlay/999.0.0`, the upstream fix for that issue.
- **Receivers needing verification:** the Macs and the Apple TV announce the one-time-pairing flag (log: `verification: 1`). They need a PIN shown on the device, sent once via `{"pin": …}`; the log then says `Starting device pairing for '…', go to the web interface and enter PIN`. Not tested, as those receivers were off limits.
- **Log on refusal, as seen here:** `The AirPlay 2 device 'the HomePod' failed to activate` (unreachable) and `The AirPlay 2 device 'the HomePod' requires a valid PIN or password` (pairing refused). The API call returns 400 and `selected` stays false.

## 8. License, maintenance, size

- **License:** GPL-2.0 (C). FFmpeg as built here is LGPL 2.1+.
- **Maintenance:** very active. Last commit 2026-12-13, release 29.4 on 2026-11-22 (29.3 in July, 29.2 in April), 2608 stars, 124 open issues, and a macOS build in upstream CI.
- **Size:** source tarball 9.6 MB unpacked; binary and libraries as in section 7.

## Verified vs. only read

- **Verified hands-on:** build, non-root start, discovery, the JSON API calls marked verified, pipe input, an AirPlay 2 session with the HomePod including volume, disable and re-enable, both buffer settings, idle and streaming CPU and memory.
- **Only read (code, docs, issue tracker):** multi-receiver sync, PIN/password pairing, the HomePod access setting, other pipe formats, websocket notifications.

## State left behind

- **Daemon:** stopped (last PID 66643). No leftover processes, lock released, ports 319/320 and 13689 free.
- **Homebrew formulae installed:** confuse 3.4 and libplist 2.8.1. Nothing else outside the folder was changed.
- **Folder:** `<eval>/owntone/` is 289 MB, of which 256 MB are sources and build trees under `src/` that can be deleted.
  - Scripts: `start.sh`, `play_test.sh`, `feed.py`, `local_pipeline_test.py`, `diag/conn.c`
  - Configs: `owntone.conf`, `owntone-500.conf`, `owntone-localtest.conf`, `owntone-localtest-500.conf`
  - Logs in `run/`: `owntone.log`, `attempt-a2.log` to `attempt-a6.log`, `localtest-*.log`
