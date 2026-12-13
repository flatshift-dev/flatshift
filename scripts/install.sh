#!/bin/sh
set -eu

say() { printf 'flatshift install: %s\n' "$*"; }
die() { printf 'flatshift install: %s\n' "$*" >&2; exit 1; }

asset_for_this_machine() {
  case "$(uname -s)-$(uname -m)" in
    Darwin-*) echo flatshift-macos-universal.tar.gz ;;
    Linux-x86_64 | Linux-amd64) echo flatshift-linux-x86_64.tar.gz ;;
    Linux-aarch64 | Linux-arm64) echo flatshift-linux-aarch64.tar.gz ;;
    *) die "no flatshift build for $(uname -s) $(uname -m)" ;;
  esac
}

sha256_of() {
  if command -v sha256sum > /dev/null 2>&1; then
    sha256sum "$1" | cut -d ' ' -f 1
  elif command -v shasum > /dev/null 2>&1; then
    shasum -a 256 "$1" | cut -d ' ' -f 1
  else
    die "neither sha256sum nor shasum is available to verify the download"
  fi
}

fetch() {
  case $1 in
    https://* | file://*) ;;
    *) die "refusing $1: FLATSHIFT_BASE_URL must be an https:// (or file://) URL" ;;
  esac
  if command -v curl > /dev/null 2>&1; then
    curl --proto '=https,file' --tlsv1.2 -fsSL -o "$2" "$1" || die "download failed: $1"
  elif command -v wget > /dev/null 2>&1; then
    wget -q -O "$2" "$1" || die "download failed: $1"
  else
    die "neither curl nor wget is available"
  fi
}

expected_from() {
  sums=$1 name=$2
  awk -v name="$name" '$2 == name || $2 == "*" name { print $1; exit }' "$sums"
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT INT TERM

if [ $# -gt 0 ]; then
  tarball=$1
  [ -f "$tarball" ] || die "no file $tarball"
  name=$(basename "$tarball")
  expected=${FLATSHIFT_SHA256:-}
  if [ -z "$expected" ] && [ -f "$tarball.sha256" ]; then
    expected=$(cut -d ' ' -f 1 "$tarball.sha256")
  fi
  if [ -z "$expected" ] && [ -f "$(dirname "$tarball")/SHA256SUMS" ]; then
    expected=$(expected_from "$(dirname "$tarball")/SHA256SUMS" "$name")
  fi
else
  base=${FLATSHIFT_BASE_URL:?set FLATSHIFT_BASE_URL to the release URL holding the tarballs and SHA256SUMS, or pass a tarball path}
  base=${base%/}
  name=$(asset_for_this_machine)
  tarball=$work/$name
  fetch "$base/$name" "$tarball"
  fetch "$base/SHA256SUMS" "$work/SHA256SUMS"
  expected=${FLATSHIFT_SHA256:-$(expected_from "$work/SHA256SUMS" "$name")}
fi

[ -n "$expected" ] || die "no sha256 for $name (looked for FLATSHIFT_SHA256, $name.sha256 and SHA256SUMS): not installing"
actual=$(sha256_of "$tarball")
[ "$actual" = "$expected" ] || die "sha256 mismatch for $name: expected $expected, got $actual: not installing"
say "$name sha256 verified"

mkdir "$work/unpacked"
tar -xzf "$tarball" -C "$work/unpacked" flatshift || die "$name holds no flatshift binary"
"$work/unpacked/flatshift" --version > /dev/null 2>&1 || die "the flatshift binary in $name does not run on this machine"

bin_dir=${FLATSHIFT_BIN_DIR:-$HOME/.local/bin}
mkdir -p "$bin_dir"
cp "$work/unpacked/flatshift" "$bin_dir/.flatshift.$$"
chmod 755 "$bin_dir/.flatshift.$$"
mv -f "$bin_dir/.flatshift.$$" "$bin_dir/flatshift"
say "installed $("$bin_dir/flatshift" --version) in $bin_dir/flatshift"

if [ "${FLATSHIFT_INSTALL_PROFILE:-0}" = 1 ]; then
  "$bin_dir/flatshift" install --profile
else
  "$bin_dir/flatshift" install
fi

case ":$PATH:" in
  *":$bin_dir:"*) ;;
  *) say "$bin_dir is not in PATH: add it, for example export PATH=\"$bin_dir:\$PATH\"" ;;
esac
say "next: cd <repository> && flatshift enable; flatshift doctor checks the setup"
