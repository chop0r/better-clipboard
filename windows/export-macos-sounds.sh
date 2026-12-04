#!/bin/sh
set -eu

if [ "$(uname -s)" != Darwin ]; then
    echo "Run this on the Mac that supplies the sounds." >&2
    exit 1
fi

output="$(cd "${1:-.}" && pwd)/Better-Clipboard-Sounds.zip"
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch/Sounds"
count=0
for name in Pop Tink Glass Ping Bottle Morse Purr Frog Hero Funk; do
    source="/System/Library/Sounds/$name.aiff"
    if [ -f "$source" ]; then
        afconvert -f WAVE -d LEI16 "$source" "$scratch/Sounds/$name.wav"
        count=$((count+1))
    fi
done
if [ "$count" -eq 0 ]; then
    echo "No supported sounds were found in /System/Library/Sounds." >&2
    exit 1
fi
COPYFILE_DISABLE=1 ditto -c -k --keepParent "$scratch/Sounds" "$output"
printf '%s sounds exported to %s\n' "$count" "$output"
