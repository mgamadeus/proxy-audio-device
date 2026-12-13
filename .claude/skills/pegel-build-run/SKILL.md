---
name: pegel-build-run
description: Build and sign Pegel (the menu bar app in Pegel/), install it as /Applications/Pegel.app in place of the running one, switch start at login, take a screenshot of its menu without a person, and read its AirPlay log. Use when a change to Pegel has to be built, tried, shown or put into use, when asked "bau Pegel", "starte Pegel neu", "zeig das Menü", "installier die neue Version", "Autostart an", or when the menu has to be looked at after a UI change.
---

# Build, run and look at Pegel

Background: `docs/pegel.md`. Every block here starts in the repository root.

## Build

    (cd Pegel && swift build -c release --arch arm64)   # while working; the bare binary is Pegel/.build/out/Products/Release/Pegel
    (cd Pegel && ./make-app.sh)                         # a bundle for checks: Pegel/build/Pegel.app, with the AirPlay sender, signed
    codesign --verify --strict --deep Pegel/build/Pegel.app && echo ok

`make-app.sh` downloads the pinned sender on first use (`fetch-cliairplay.sh`, check sum in the script).
The bundle in `build/` is not the app in use; remove it after a check (`rm -rf Pegel/build/Pegel.app`), two
bundles with one ID confuse the system.

## Put it into use

The app in use is `/Applications/Pegel.app`, the owner's daily tool. Install only when the change is meant
to reach them, from a committed state (the bundle records the commit), and check the state afterwards.

    pgrep -lf "Pegel.app/Contents/MacOS/cliairplay"        # any line: it is sending to a speaker right now
    osascript -e 'get volume settings'                     # level and mute before
    (cd Pegel && ./install-app.sh)                         # builds, ends the running Pegel, replaces the bundle, starts it
    sleep 4; pgrep -fl "Pegel.app/Contents/MacOS/Pegel$"
    defaults read /Applications/Pegel.app/Contents/Info PegelCommit
    osascript -e 'get volume settings'; build/padctl status   # level, mute, target and buffer unchanged?

- If Pegel is sending to AirPlay speakers (first line), installing stops the sound there: wait until it no
  longer does, unless the owner asked for the installation now.
- Start at login: `/Applications/Pegel.app/Contents/MacOS/Pegel --login-item status` (`on`, `off`), or
  `./install-app.sh --login-item`. It belongs to the bundle's path, so only the installed bundle registers.
- Never `pkill -f`. `pkill -x Pegel` ends every Pegel including test instances.
- A permission prompt may appear on the owner's screen after a new bundle starts. Leave it to the owner.
  Whether the installed app still finds the speakers shows in a preview of its menu (below, with
  `open -n /Applications/Pegel.app --stdout <file> --args --preview 7`).
- A muted output is the owner's doing: leave it muted and say so.

## Look at the menu

    mkdir -p /tmp/pegel-shot
    export PEGEL_CLIAIRPLAY=$PWD/Pegel/vendor/cliairplay   # else the bare binary shows "sender program missing"
    Pegel/.build/out/Products/Release/Pegel --preview 8 > /tmp/pegel-shot/preview.log 2>&1 &
    until grep -q PREVIEW_WINDOW /tmp/pegel-shot/preview.log; do sleep 0.3; done; sleep 1
    screencapture -x -o -l "$(awk '/PREVIEW_WINDOW/{print $2}' /tmp/pegel-shot/preview.log)" /tmp/pegel-shot/menu.png

Then read the PNG. The menu opens on screen for those seconds, as a second menu bar item. A preview
instance does not move levels, but it is a full instance: do not click in it. An empty picture: the
terminal lacks the Screen Recording permission (the owner's step).

- Capture the *window* (`-l`), not a region: the menu may open on another display.
- Capturing less than a second after the line gives a half-faded picture.
- Which binary: the bare one sees AirPlay speakers with the terminal's network permission but uses the
  preferences domain `Pegel`; the bundle (`open -n /Applications/Pegel.app --stdout <file> --args --preview 8`)
  shows exactly what the owner sees.
- `--preview-receiver "<name>"` switches a speaker on three seconds in: it really connects. Combine it with
  `PEGEL_AIRPLAY_FILE=<silence>` so nothing is heard (`python3 Pegel/tests/make_test_audio.py <dir>`).
- `PEGEL_HIDE_RECEIVERS="Name 1,Name 2"` leaves speakers out of the list. Use it for any picture that
  leaves the Mac: device names are personal (see `CLAUDE.local.md`).

## Its log

    tail -40 ~/Library/Logs/Pegel/airplay.log
    grep -E "REANCHOR|timeline|ended|failed|error" ~/Library/Logs/Pegel/airplay.log | tail -20

How to read the lines: `docs/testing.md`, "Recipes". Crashes: `~/Library/Logs/DiagnosticReports/Pegel-*.ips`.
System log of the app: `/usr/bin/log show --last 5m --predicate 'process == "Pegel"' --style compact`
(`log` alone is shadowed in the owner's zsh).

## Afterwards

Changed behaviour: update `docs/pegel.md` or `docs/airplay.md`. Installed the app: add a line to the
history in `CLAUDE.local.md`. Then commit (skill `handover`).
