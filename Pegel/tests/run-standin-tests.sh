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
# Three free-looking addresses inside that subnet, whatever its size (a phone's hotspot is a /28).
addresses="$(ifconfig | python3 -c '
import re, sys, ipaddress
for m in re.finditer(r"inet (\S+) (--> \S+ )?netmask (0x[0-9a-f]+)", sys.stdin.read()):
    ip, p2p, mask = m.group(1), m.group(2), int(m.group(3), 16)
    if p2p or ip.startswith("127.") or mask in (0xffffffff, 0):
        continue
    net = ipaddress.ip_network((int(ipaddress.ip_address(ip)) & mask, bin(mask).count("1")))
    hosts = [h for h in list(net.hosts())[::-1] if str(h) != ip][:3]
    if len(hosts) == 3:
        print(" ".join(str(h) for h in hosts[::-1])); break
')"
[ -n "$addresses" ] || { echo "No network interface with an IPv4 subnet found"; exit 1; }
read -r a b tv <<< "$addresses"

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
