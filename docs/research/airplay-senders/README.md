# Which AirPlay sender Pegel uses, and what else was looked at

On 2026-12-13 five agents evaluated open-source AirPlay senders in parallel, one project each plus one that
searched for further projects. The question: what can Pegel start or link to send the Mac's sound to several
AirPlay speakers at once, in step, with a level per speaker, with the least work of its own. Their reports
are in this folder as they were written. This page is the result and what was learned afterwards.

## Result

**Pegel uses `cliairplay`** (Music Assistant, <https://github.com/music-assistant/airplay-cli>, GPL-3.0),
one process per speaker. [../../airplay.md](../../airplay.md) describes how.

| Project | Report | What it is | Why (not) |
|---|---|---|---|
| cliairplay | [cliairplay.md](cliairplay.md) | C, one static binary of 6 MB per release; AirPlay 2 and RAOP; PCM on stdin, commands on a named pipe, status lines | **Chosen.** Reached the HomePod and a third-party AirPlay 2 streamer; start time and level can be set per process, which is all that is needed to keep several in step. Nothing to build |
| OwnTone | [owntone.md](owntone.md) | C server (GPL-2.0) with a JSON API; reads a named pipe; several speakers and a level each built in | Reached the HomePod too. Needs a build of its own with nine Homebrew libraries (22 MB), binds the PTP ports 319/320, a library database and a web server come with it, 1.2–3 s of delay |
| pyatv | [pyatv.md](pyatv.md) | Python library (MIT), RAOP streaming | Does not keep several speakers in step, 45 MB of Python to ship; not tried against the HomePod |
| node-airtunes2 | [node-airtunes.md](node-airtunes.md) | JavaScript (AGPL), several receivers in one process | 60–110 MB of Node to ship, AGPL; only checked against loopback mocks |
| airplay2-sender-cpp and others | [other-projects.md](other-projects.md) | C++20 library (Apache-2.0), young; plus a list of further projects | A library to link would be the tidiest, but it has no sync between speakers yet and was not tried against the HomePod. Its stock demo sends 0 dB (full volume) to AirPlay 2 receivers: do not point it at a speaker |

Complete apps for the same job, found by the search, in case the own path should not hold: **AudioSync**
(`yassersutojoyo/audiosync`), **saundo**, **DualPod** (`NightLightTw/dualpod`). DualPod is built the same way
as Pegel's sending path (process tap + `cliairplay`), with a PTP daemon running as root for tighter sync;
its source is the closest reference when something in the protocol handling is unclear.

## What the reports could not know

- Four of the five agents had no access to the local network when they ran (macOS Local Network privacy,
  error 65 "No route to host" from a terminal without the permission), so most hands-on parts against real
  speakers are missing in their reports. After the permission was given, `cliairplay` and OwnTone were run
  against the HomePod; the other three were not repeated because the choice was clear by then.
- `cliairplay` needs `--if <local address>` on a Mac with a VPN, otherwise it binds to the VPN interface.
- Macs as receivers refuse both transient pairing and pairing with a code (HTTP 403) while their AirPlay
  Receiver is set to "Current User". An Apple TV wants pairing with a code.
- **Delay.** The cliairplay report reckons with about 2 s (the sender's default lead). Pegel does not use
  the default: it names the start time itself, 500 ms ahead, and both real receivers acknowledged the start
  for exactly that time. So 500 ms is what the protocol shows; the audible delay was never measured.
- `--timing ntp` is enough for rooms and leaves UDP 319/320 to the system. PTP would need a helper running
  as root.

## If the choice has to be made again

The reports hold the build steps and the commands that were used. Ask first: does the candidate accept a
start time for the first sample and a level per receiver while playing? Those two decide whether Pegel can
keep several speakers in step itself; everything else is packaging.
