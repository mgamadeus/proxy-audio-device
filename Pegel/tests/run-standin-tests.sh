#!/bin/bash
# Checks the AirPlay engine against stand-in senders: no speaker is contacted, nothing is heard.
# Takes about a minute. See docs/testing.md.
#
# The pairing check stores an entry for a made-up receiver in the login keychain and removes it.
set -uo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64 2>&1 | grep -E "error|Build complete" || true
pegel="$(swift build -c release --arch arm64 --show-bin-path)/Pegel"
[ -x "$pegel" ] || { echo "Pegel is not built"; exit 1; }

work="$(mktemp -d -t pegel-standin)"
trap 'rm -rf "$work"' EXIT
python3 tests/make_test_audio.py "$work"

# The made-up receivers need addresses on a network this Mac is in: Pegel binds the sender to the
# interface on the receiver's subnet.
# (not a point-to-point one such as a VPN: those have no subnet to be in)
prefix="$(ifconfig | awk '/inet / && !/-->/ && $2 !~ /^127\./ { for (i = 3; i < NF; i++) if ($i == "netmask" && $(i + 1) != "0xffffffff") { split($2, p, "."); print p[1] "." p[2] "." p[3]; exit } }')"
[ -n "$prefix" ] || { echo "No network interface with an IPv4 subnet found"; exit 1; }
a="$prefix.241"; b="$prefix.242"; tv="$prefix.243"

export PEGEL_CLIAIRPLAY="$PWD/tests/standin_sender.py"
failed=0
result() { if [ "$1" = 0 ]; then echo "PASS  $2"; else echo "FAIL  $2"; failed=1; fi; }

run() {   # run <folder> <seconds> <arguments of --airplay-test ...>
    local folder="$1" seconds="$2"; shift 2
    mkdir -p "$folder"
    STANDIN_DIR="$folder" "$pegel" --airplay-test "$seconds" "$@" --volume 10 \
        --file "$work/noise.s16le.raw" > "$folder/pegel.log" 2>&1
}

echo "1/5  two speakers, the second joins 1.7 s later"
run "$work/sync" 8 --manual "A@$a:7000" --manual "B@$b:7000" --stagger 1.7
python3 tests/check_sync.py "$work/sync" "$a" "$b"; result $? "in step, sample for sample"

echo "2/5  the first speaker handles its start 0.9 s late"
STANDIN_LATE_MS=900 STANDIN_LATE_IP="$a" run "$work/late" 8 --manual "A@$a:7000" --manual "B@$b:7000" --stagger 1.7
python3 tests/check_sync.py "$work/late" "$a" "$b" --expect-shift; result $? "back in step after the reported shift"

echo "3/5  Pegel stands still for 0.3 s while sending"
mkdir -p "$work/halt"
STANDIN_DIR="$work/halt" "$pegel" --airplay-test 10 --manual "A@$a:7000" --manual "B@$b:7000" --stagger 1.7 \
    --volume 10 --file "$work/noise.s16le.raw" > "$work/halt/pegel.log" 2>&1 &
pid=$!
sleep 6; kill -STOP "$pid"; sleep 0.3; kill -CONT "$pid"; wait "$pid"
python3 tests/check_sync.py "$work/halt" "$a" "$b"; in_step=$?
# Silence put on top of waiting audio shows as a correction that drops audio again.
if grep -q "timeline corrected by -" "$work/halt/pegel.log"; then dropped=1; else dropped=0; fi
result $((in_step + dropped)) "in step, no audio dropped"

echo "4/5  volume while playing"
run "$work/volume" 5 --manual "A@$a:7000" --volume-at 2:35
grep -q "volume_command VOLUME=35" "$work/volume/$a.log"; result $? "the sender got VOLUME=35"

echo "5/5  pairing with a code"
pair() { STANDIN_DIR="$work/pair" "$pegel" --airplay-test 3 --manual "StandInTV@$tv:7000" --manual-flags 0x200 "$@" 2>&1 || true; }
mkdir -p "$work/pair"
said="$(echo 9999 | pair --pair StandInTV)"
[[ "$said" == *"pairing failed"* ]]; result $? "a wrong code is turned down"
said="$(echo 1234 | pair --pair StandInTV)"
[[ "$said" == *"paired, keys stored"* ]]; result $? "the right code stores the keys"
pair --volume 10 --file "$work/noise.s16le.raw" > /dev/null
grep -q -- "--auth " "$work/pair/$tv.args"; result $? "the sender is started with the keys"
said="$(STANDIN_AUTH_FAIL=1 pair --volume 10 --file "$work/noise.s16le.raw")"
[[ "$said" == *"rejected, removed"* ]]; result $? "keys the receiver turns down are forgotten"
pair --unpair StandInTV > /dev/null

echo
if [ "$failed" = 0 ]; then
    echo "All stand-in checks passed."
else
    trap - EXIT
    echo "Some checks FAILED. What Pegel and the stand-ins logged is kept in $work"
fi
exit "$failed"
