#!/bin/sh
set -eu

repo="flatshift-dev/flatshift"
install_dir="${FLATSHIFT_INSTALL_DIR:-$HOME/.local/bin}"
version="${FLATSHIFT_VERSION:-latest}"

fail() {
  printf 'flatshift install: %s\n' "$1" >&2
  exit 1
}

detect_target() {
  case "$(uname -s)" in
    Darwin) os="apple-darwin" ;;
    Linux) os="unknown-linux-musl" ;;
    *) fail "unsupported system: $(uname -s)" ;;
  esac

  arch="$(uname -m)"
  # A shell running under Rosetta reports x86_64 on Apple silicon.
  if [ "$os" = "apple-darwin" ] && [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = "1" ]; then
    arch="arm64"
  fi
  case "$arch" in
    arm64 | aarch64) arch="aarch64" ;;
    x86_64 | amd64) arch="x86_64" ;;
    *) fail "unsupported architecture: $arch" ;;
  esac

  printf '%s-%s' "$arch" "$os"
}

download() {
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --proto '=https' --tlsv1.2 -o "$2" "$1"
  elif command -v wget >/dev/null 2>&1; then
    wget -q --https-only -O "$2" "$1"
  else
    fail "curl or wget is required"
  fi
}

verify() {
  if command -v sha256sum >/dev/null 2>&1; then
    (cd "$1" && sha256sum -c "$2" >/dev/null)
  elif command -v shasum >/dev/null 2>&1; then
    (cd "$1" && shasum -a 256 -c "$2" >/dev/null)
  else
    fail "sha256sum or shasum is required"
  fi
}

main() {
  target="$(detect_target)"
  archive="flatshift-$target.tar.gz"
  if [ "$version" = "latest" ]; then
    base="https://github.com/$repo/releases/latest/download"
  else
    base="https://github.com/$repo/releases/download/v${version#v}"
  fi

  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT

  download "$base/$archive" "$tmp/$archive" || fail "no release found for $target"
  download "$base/$archive.sha256" "$tmp/$archive.sha256" || fail "checksum not found for $target"
  verify "$tmp" "$archive.sha256" || fail "checksum mismatch for $archive"

  tar -xzf "$tmp/$archive" -C "$tmp"
  mkdir -p "$install_dir"
  install -m 755 "$tmp/flatshift" "$install_dir/flatshift"

  printf 'Installed %s to %s\n' "$("$install_dir/flatshift" --version)" "$install_dir/flatshift"
  case ":$PATH:" in
    *":$install_dir:"*) ;;
    *) printf 'Add %s to your PATH to run flatshift.\n' "$install_dir" ;;
  esac
  printf 'Run this script again to update.\n'
}

main "$@"
