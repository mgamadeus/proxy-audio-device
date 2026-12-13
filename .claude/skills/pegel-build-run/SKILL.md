---
name: pegel-build-run
description: Build and sign Pegel (the menu bar app in Pegel/), replace the running app on the owner's Mac, take a screenshot of its menu without a person, and read its AirPlay log. Use when a change to Pegel has to be built, tried, shown or put into use, when asked "bau Pegel", "starte Pegel neu", "zeig das Menü", "installier die neue Version", or when the menu has to be looked at after a UI change.
---

# Build, run and look at Pegel

Background: `docs/pegel.md`. Every block here starts in the repository root.

## Build

    (cd Pegel && swift build -c release --arch arm64)   # while working; the bare binary is Pegel/.build/out/Products/Release/Pegel
    (cd Pegel && ./make-app.sh)                         # the bundle Pegel/build/Pegel.app, with the AirPlay sender, signed
    codesign --verify --strict --deep Pegel/build/Pegel.app && echo ok

`make-app.sh` downloads the pinned sender on first use (`fetch-cliairplay.sh`, check sum in the script).
**It deletes and rebuilds the bundle the owner's Pegel runs from** (and starts from at login). The running
process keeps the old code until restarted, but build the bundle only from a state that may go into use;
try things with the bare binary.
A build error "ambiguous use of 'init'" or similar after an edit: fix it, do not work around it with flags.

## Put it into use

The running Pegel is the owner's daily tool. Replace it only when the change is meant to reach them, and
check the state afterwards.

    pgrep -lf "Pegel.app/Contents/MacOS/cliairplay"        # any line: it is sending to a speaker right now
    pid=$(pgrep -f "Pegel.app/Contents/MacOS/Pegel$")      # the app itself, not a test instance
    [ -n "$pid" ] && kill "$pid"; sleep 1.5
    open Pegel/build/Pegel.app; sleep 4
    pgrep -fl "Pegel.app/Contents/MacOS/Pegel$"
    osascript -e 'output volume of (get volume settings)'
    build/padctl status                                    # target and buffer of the driver, unchanged?

- If Pegel is sending to AirPlay speakers (first line above), ending it stops the sound there: wait until
  it no longer does, unless the owner asked for the replacement now.
- Note the commit the bundle was built from in `CLAUDE.local.md`; the bundle does not record it.
- `open` fails with −600 right after an instance ended: wait a second and try again.
- Never `pkill -f`. `pkill -x Pegel` ends every Pegel including test instances.
- A permission prompt may appear on the owner's screen after a new bundle starts. Leave it to the owner.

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
  preferences domain `Pegel`; the bundle (`open -n Pegel/build/Pegel.app --stdout <file> --args --preview 8`)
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

Changed behaviour: update `docs/pegel.md` or `docs/airplay.md`. Replaced the running app: add a line to the
history in `CLAUDE.local.md`. Then commit (skill `handover`).
