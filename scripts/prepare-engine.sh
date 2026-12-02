#!/bin/bash
# Build the pinned rclone source for Apple silicon at DriveSync's deployment target.
set -euo pipefail
cd "$(dirname "$0")/.."

version=v1.76.0
go_version=go1.27.4
minimum_macos=14.0
engine_sha=2e6baa1b9f5f176b80d9e19731df88591f332c3c4798339c83921970e24d860c
output=${DRIVESYNC_ENGINE_OUTPUT:-Vendor/rclone}
cache_dir=${DRIVESYNC_ENGINE_CACHE_DIR:-.build/drivesync-engines}
cache="$cache_dir/rclone-$version-$go_version-macos$minimum_macos-arm64-purego"

if [[ $(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null || true) != 1 ]]; then
  echo "Prepare the rclone engine on an Apple silicon Mac with Xcode installed." >&2
  exit 1
fi

verify_engine() {
  local engine=$1 digest architectures minos info
  [[ -x "$engine" ]] || return 1
  # Verify the reproducible build's digest before executing any cached helper.
  digest=$(/usr/bin/shasum -a 256 "$engine") || return 1
  [[ "${digest%% *}" == "$engine_sha" ]] || return 1
  architectures=$(/usr/bin/xcrun lipo -archs "$engine") || return 1
  [[ "$architectures" == arm64 ]] || return 1
  minos=$(/usr/bin/xcrun vtool -show-build -arch arm64 "$engine" | /usr/bin/awk '$1 == "minos" { print $2 }') || return 1
  [[ "$minos" == "$minimum_macos" ]] || return 1
  info=$(/usr/bin/env -i PATH=/usr/bin:/bin /usr/bin/arch -arm64 "$engine" --config /dev/null version 2>/dev/null) || return 1
  /usr/bin/grep -Fqx "rclone $version" <<< "$info" &&
    /usr/bin/grep -Fqx -- "- go/version: $go_version" <<< "$info" &&
    /usr/bin/grep -Fqx -- "- go/linking: static" <<< "$info" &&
    /usr/bin/grep -Fqx -- "- go/tags: none" <<< "$info"
}

if verify_engine "$output"; then
  echo "$output already contains rclone $version for macOS $minimum_macos"
  exit 0
fi

mkdir -p "$cache_dir" "$(dirname "$output")"
temp=
staged_output=
cleanup() {
  if [[ -n "$temp" ]]; then rm -rf "$temp"; fi
  if [[ -n "$staged_output" ]]; then rm -f "$staged_output"; fi
}
trap cleanup EXIT

download() {
  local url=$1 file=$2 sha=$3
  /usr/bin/curl --fail --silent --show-error --location --retry 3 "$url" -o "$file"
  echo "$sha  $file" | /usr/bin/shasum -a 256 -c -
}

if ! verify_engine "$cache"; then
  temp=$(mktemp -d "$cache_dir/.build.XXXXXX")
  temp=$(cd "$temp" && pwd -P)
  base="https://downloads.rclone.org/$version"
  go_archive="$go_version.darwin-arm64.tar.gz"
  download "https://go.dev/dl/$go_archive" "$temp/go.tar.gz" 91a44a2b8a716600ad94a4f143e156116620db8828086a6e3602291be9bd0bb4
  download "$base/rclone-$version.tar.gz" "$temp/source.tar.gz" fa2b2e4ae56c4f1b91102285b736596e2a028be77cb2aaa5a0df53f3a7fc5902
  download "$base/rclone-$version-vendor.tar.gz" "$temp/vendor.tar.gz" 7706e9d6b11971a096406a1e876db3946c73f11a64327a7457545443b13f4cc0
  /usr/bin/tar -xzf "$temp/go.tar.gz" -C "$temp"
  /usr/bin/tar -xzf "$temp/source.tar.gz" -C "$temp"
  /usr/bin/tar -xzf "$temp/vendor.tar.gz" -C "$temp/rclone-$version"
  mkdir "$temp/gocache"
  echo "Building rclone $version for darwin/arm64 (macOS $minimum_macos)"
  (
    cd "$temp/rclone-$version"
    # DriveSync uses rclone's copy, sync, listing, and OAuth commands. Build those
    # without the cgo/macFUSE mount code or any compiler settings from the host.
    /usr/bin/env -i PATH=/usr/bin:/bin GOROOT="$temp/go" GOCACHE="$temp/gocache" \
      TMPDIR="$temp" GOENV=off GOTOOLCHAIN=local GOWORK=off GOPROXY=off \
      GOOS=darwin GOARCH=arm64 GOARM64=v8.0 CGO_ENABLED=0 \
      /usr/bin/arch -arm64 "$temp/go/bin/go" build -mod=vendor -trimpath -buildvcs=false \
      -ldflags "-s -w -macos $minimum_macos -X github.com/rclone/rclone/fs.Version=$version" \
      -o "$temp/rclone" .
  )
  if ! verify_engine "$temp/rclone"; then
    echo "The rebuilt rclone helper did not pass integrity, architecture, and deployment-target checks." >&2
    exit 1
  fi
  mv -f "$temp/rclone" "$cache"
fi

staged_output=$(mktemp "$(dirname "$output")/.rclone.XXXXXX")
cp "$cache" "$staged_output"
chmod 755 "$staged_output"
mv -f "$staged_output" "$output"
echo "Prepared $output using $cache"
