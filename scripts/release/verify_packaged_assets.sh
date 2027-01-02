#!/usr/bin/env bash
set -euo pipefail

tag="${1:?usage: verify_packaged_assets.sh <tag> [dist_dir]}"
dist_dir="${2:-dist}"

platform="$(uname -s | tr '[:upper:]' '[:lower:]')"
arch="$(uname -m)"
case "$arch" in
  x86_64|amd64) arch="x86_64" ;;
  arm64|aarch64) arch="arm64" ;;
esac

archive="${dist_dir}/sandwalk-${tag}-${platform}-${arch}.tar.gz"
checksum="${archive}.sha256"

test -f "$archive"
test -f "$checksum"

(
  cd "$dist_dir"
  checksum_name="$(basename "$checksum")"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum -c "$checksum_name"
  else
    shasum -a 256 -c "$checksum_name"
  fi
)

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
tar -xzf "$archive" -C "$tmp"
pkg="${tmp}/sandwalk-${tag}-${platform}-${arch}"
test -x "${pkg}/bin/sandwalk"
test -x "${pkg}/bin/swq"
test -x "${pkg}/bin/sandwalk-fetch-domain-api"
test -x "${pkg}/bin/sandwalk-fetch-web"
test -f "${pkg}/share/sandwalk/skills/deep-research/SKILL.md"
test -f "${pkg}/share/sandwalk/skills/swq/SKILL.md"
"${pkg}/bin/sandwalk" about | grep -q '"ok":true'
"${pkg}/bin/swq" -version >/dev/null

if [[ "${CI:-}" == "true" && "$platform" == "darwin" ]]; then
  for b in "${pkg}/bin/sandwalk" "${pkg}/bin/swq" "${pkg}/bin/sandwalk-fetch-domain-api"; do
    if otool -L "$b" | grep -E 'homebrew|opt/local'; then
      echo "ERROR: macOS release binary $b must not depend on non-system dylibs" >&2
      exit 1
    fi
  done
fi
