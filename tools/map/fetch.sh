#!/bin/bash
# Downloads the OpenStreetMap data the offline map is built from.
# Two requests at a time (the public server's limit), small areas, with retries.
# Files that already arrived whole are kept; delete build/ to refresh everything.
set -u
cd "$(dirname "$0")" && mkdir -p build && cd build
API=${OVERPASS_API:-https://overpass-api.de/api/interpreter}
S=41.34 N=41.80 W=-93.95 E=-93.35 MIDLAT=41.57 MIDLON=-93.65

ok() { [ -s "$1" ] && python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get("elements") and "remark" not in d else 1)' "$1" 2>/dev/null; }
get() { # file, query
  ok "$1" && { echo "$1 already here"; return 0; }
  for try in 1 2 3 4 5; do
    curl -sS -m 100 -A 'offline-map-build/1.0' -o "$1.part" "$API" --data-urlencode "data=[out:json][timeout:90];$2"
    if ok "$1.part"; then mv "$1.part" "$1"; echo "$1 done"; return 0; fi
    echo "$1 attempt $try failed"; sleep $((try * 8))
  done
  return 1
}
roads() { get "roads-$1.json" "way[highway~'^(motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link)\$']($2);out body geom qt;"; }

( roads sw "$S,$W,$MIDLAT,$MIDLON" && roads ne "$MIDLAT,$MIDLON,$N,$E" ) & a=$!
( roads se "$S,$MIDLON,$MIDLAT,$E" && roads nw "$MIDLAT,$W,$N,$MIDLON" ) & b=$!
wait $a; ra=$?; wait $b; rb=$?
B="$S,$W,$N,$E"
get places.json "(node[place~'^(city|town|village|suburb|neighbourhood)\$']($B);nwr[amenity~'^(hospital|fire_station)\$']($B););out tags center qt;" & a=$!
get areas.json "(way[natural=water]($B);relation[natural=water]($B);way[waterway~'^(river|stream|canal)\$']($B);way[leisure~'^(park|nature_reserve|golf_course)\$']($B);relation[leisure~'^(park|nature_reserve)\$']($B);way[landuse=cemetery]($B);way[aeroway=runway]($B);way[railway=rail]($B););out body geom qt;" & b=$!
wait $a; rc=$?; wait $b; rd=$?
get useful.json "(nwr[amenity~'^(hospital|fire_station|library|pharmacy|drinking_water)\$']($B);nwr[healthcare=hospital]($B);nwr[man_made=water_tap][drinking_water=yes]($B););out tags center qt;"; re=$?
rm -f roads.json; ls -la
exit $((ra + rb + rc + rd + re))
