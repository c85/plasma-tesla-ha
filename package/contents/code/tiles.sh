#!/bin/sh
# tiles.sh <cache_dir> <style> <z> <cx> <cy>
# Fetch the 3x3 block of OpenStreetMap tiles around (cx, cy) into the cache
# (per the OSM tile policy: identifying User-Agent, tiles cached and reused).
# Tiles already on disk are reused, so a parked car costs no network at all.
dir="$1"; style="$2"; z="$3"; cx="$4"; cy="$5"
mkdir -p "$dir" || exit 1
fail=0
for dy in -1 0 1; do
  for dx in -1 0 1; do
    x=$((cx + dx)); y=$((cy + dy))
    f="$dir/${style}_${z}_${x}_${y}.png"
    [ -s "$f" ] && continue
    curl -sf -m 10 -A 'plasma-tesla-ha/1.1 (KDE Plasma widget; personal use)' \
      -o "$f.part" "https://tile.openstreetmap.org/$z/$x/$y.png" \
      && mv "$f.part" "$f" || { rm -f "$f.part"; fail=1; }
  done
done
# Prune tiles older than 30 days.
find "$dir" -name '*.png' -mtime +30 -delete 2>/dev/null
exit $fail
