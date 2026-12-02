#!/bin/bash
# Download the pinned rclone release (MIT) for both Mac architectures, verify the
# checksums, and combine them into one universal binary at Vendor/rclone.
set -euo pipefail
cd "$(dirname "$0")/.."
version=v1.76.0
mkdir -p Vendor
if [[ -x Vendor/rclone ]] && Vendor/rclone version 2>/dev/null | head -1 | grep -q "rclone $version"; then
  echo "Vendor/rclone is already $version"; exit 0
fi
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
for arch in arm64 amd64; do
  case "$arch" in
    arm64) sha=e72dc90b70f4947a7b72b61bde4a4fbba5777b2874fb448951ffdde67ebd0ab7;;
    amd64) sha=4f5835733d52b818340f97b1fc0348a70461534d123363a183ca2b660219595a;;
  esac
  archive=rclone-$version-osx-$arch
  curl --fail --silent --show-error --location --retry 3 "https://downloads.rclone.org/$version/$archive.zip" -o "$temp/$archive.zip"
  (cd "$temp"; echo "$sha  $archive.zip" | shasum -a 256 -c -)
  unzip -p "$temp/$archive.zip" "$archive/rclone" > "$temp/rclone-$arch"
done
lipo -create "$temp/rclone-arm64" "$temp/rclone-amd64" -output Vendor/rclone
chmod 755 Vendor/rclone
echo "Vendor/rclone: $(Vendor/rclone version | head -1)"
