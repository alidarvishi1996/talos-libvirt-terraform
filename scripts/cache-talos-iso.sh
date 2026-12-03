#!/usr/bin/env bash
set -Eeuo pipefail

talos_iso_url="${1:?Usage: cache-talos-iso.sh URL CACHE_FILE}"
cache_file="${2:?Usage: cache-talos-iso.sh URL CACHE_FILE}"
partial_file="${cache_file}.part"

if [[ -s "$cache_file" ]]; then
  printf 'Using cached Talos ISO: %s\n' "$cache_file"
  exit 0
fi

mkdir -p "$(dirname "$cache_file")"
rm -f "$partial_file"
printf 'Downloading Talos ISO to cache: %s\n' "$cache_file"
curl --fail --location --retry 5 --retry-all-errors \
  --output "$partial_file" "$talos_iso_url"
test -s "$partial_file"
mv "$partial_file" "$cache_file"
