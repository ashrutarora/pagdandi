#!/bin/bash
# Runs the app in the iPhone simulator and saves pictures of its screens. Usage: tools/pictures.sh <app> <maps folder> <output folder>
set -e
app=$1; maps=$2; out=$3; id=io.github.ashrutarora.pagdandi; mkdir -p "$out"
phone=$(xcrun simctl list devices available -j | python3 -c "import json,sys; d=json.load(sys.stdin)['devices']; print([x['udid'] for k in sorted(d) if 'iOS' in k for x in d[k] if 'iPhone' in x['name'] and 'Pro' in x['name']][-1])")
xcrun simctl boot "$phone"; xcrun simctl bootstatus "$phone" -b > /dev/null
xcrun simctl install "$phone" "$app"; xcrun simctl privacy "$phone" grant location $id
home=$(xcrun simctl get_app_container "$phone" $id data)/Documents; mkdir -p "$home"
shot() { # name seconds settings...
  name=$1; wait=$2; shift 2; xcrun simctl terminate "$phone" $id 2>/dev/null || true
  env "$@" xcrun simctl launch "$phone" $id > /dev/null; sleep "$wait"; xcrun simctl io "$phone" screenshot "$out/$name.png" > /dev/null
}
at=SIMCTL_CHILD_PAGDANDI_AT=12.9716,77.5946; to="SIMCTL_CHILD_PAGDANDI_TO=13.2437,77.7172 SIMCTL_CHILD_PAGDANDI_NAME=Devanahalli"
shot 1-welcome 12 $at
mkdir -p "$home/Maps"; cp "$maps"/* "$home/Maps/" 2>/dev/null || true
shot 2-home 8 $at
shot 3-routes 10 $at $to
shot 4-riding 12 $at $to SIMCTL_CHILD_PAGDANDI_RIDE=800
xcrun simctl ui "$phone" appearance dark; shot 5-night 12 $at $to SIMCTL_CHILD_PAGDANDI_RIDE=20000 ; xcrun simctl ui "$phone" appearance light
for s in search maps dash rides settings; do shot 6-$s 8 $at SIMCTL_CHILD_PAGDANDI_SHEET=$s; done
ls "$out"; xcrun simctl spawn "$phone" log show --last 5m --predicate 'process == "Pagdandi" AND messageType == fault' 2>/dev/null | tail -20 || true
find ~/Library/Logs/DiagnosticReports -name 'Pagdandi*' | head | tee /tmp/crashes; [ ! -s /tmp/crashes ] || { cat $(head -1 /tmp/crashes) | head -80; exit 1; }
