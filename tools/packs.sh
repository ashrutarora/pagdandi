#!/bin/zsh
# Builds the map downloads. Usage: tools/packs.sh <india.osm.pbf> <protomaps build, like 20261229> <output folder>
# Needs the pmtiles tool and about 20 GB free. The road files are then packed with Apple's LZFSE.
set -e
osm=$1; build=$2; out=$3; here=${0:a:h}/..
swift build -c release --package-path $here --product roadpack > /dev/null
pack() { # id box
  [ -f $out/$1.pmtiles ] || pmtiles extract https://build.protomaps.com/$build.pmtiles $out/$1.pmtiles --bbox=$2 --maxzoom=14 > /dev/null 2>&1
  $here/.build/release/roadpack $osm $out/$1.roads $2 | tail -1
}
pack bengaluru 77.30,12.70,77.90,13.50
pack andaman 92.0,6.5,94.5,14.0
pack south 71.5,7.9,81.0,16.3
pack north 72.5,26.0,81.1,35.7
pack west 68.0,15.5,80.6,26.5
pack east 80.0,17.5,97.5,29.5
$here/.build/release/roadpack $osm $out/india.roads | tail -1
for f in $out/*.roads; do compression_tool -encode -a lzfse -i $f -o $f.lzfse; done
ls -l $out
