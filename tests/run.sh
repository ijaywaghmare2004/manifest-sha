#!/usr/bin/env bash
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=../lib/manifest.sh
. "$REPO_ROOT/lib/manifest.sh"

failures=0
fail() { printf 'not ok - %s\n' "$1" >&2; failures=$((failures + 1)); }
ok() { printf 'ok - %s\n' "$1"; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/manifest-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/home/docs" "$tmp/home/.cache"
printf 'alpha\n' > "$tmp/home/docs/a.txt"
printf 'beta\n' > "$tmp/home/docs/b.txt"
printf 'ignored\n' > "$tmp/home/.cache/skip.txt"

out="$tmp/manifest.sha256"
if manifest_generate --root "$tmp/home" --output "$out" >/dev/null; then
  ok "generate writes a manifest"
else
  fail "generate writes a manifest"
fi

if [ -f "$out" ] && [ "$(wc -l < "$out" | tr -d ' ')" -eq 2 ]; then
  ok "generate includes only non-excluded files"
else
  fail "generate includes only non-excluded files"
fi

if manifest_verify --root "$tmp/home" --manifest "$out" >/dev/null; then
  ok "verify accepts a clean tree"
else
  fail "verify accepts a clean tree"
fi

printf 'tampered\n' > "$tmp/home/docs/a.txt"
if manifest_verify --root "$tmp/home" --manifest "$out" >/dev/null 2>&1; then
  fail "verify rejects changed content"
else
  ok "verify rejects changed content"
fi

rm "$tmp/home/docs/b.txt"
if manifest_verify --root "$tmp/home" --manifest "$out" >/dev/null 2>&1; then
  fail "verify reports missing files"
else
  ok "verify reports missing files"
fi

cat > "$tmp/custom.toml" <<'EOF'
[manifest]
algorithm = "sha256"
exclude = "docs"
EOF
if manifest_generate --root "$tmp/home" --output "$tmp/config.sha256" --config "$tmp/custom.toml" >/dev/null; then
  if ! grep -q 'docs/' "$tmp/config.sha256"; then
    ok "config excludes are applied"
  else
    fail "config excludes are applied"
  fi
else
  fail "config excludes are applied"
fi

mkdir -p "$tmp/home/space dir"
printf 'space\n' > "$tmp/home/space dir/file.txt"
manifest_generate --root "$tmp/home" --output "$tmp/space.sha256" >/dev/null
if manifest_verify --root "$tmp/home" --manifest "$tmp/space.sha256" >/dev/null; then
  ok "verify handles paths with spaces"
else
  fail "verify handles paths with spaces"
fi

printf 'unsafe\n' > "$tmp/unsafe.sha256"
printf '0000000000000000000000000000000000000000000000000000000000000000  ../escape\n' >> "$tmp/unsafe.sha256"
if manifest_verify --root "$tmp/home" --manifest "$tmp/unsafe.sha256" >/dev/null 2>&1; then
  fail "verify rejects unsafe paths"
else
  ok "verify rejects unsafe paths"
fi

if [ "$failures" -eq 0 ]; then
  printf 'all tests passed\n'
else
  printf '%d tests failed\n' "$failures" >&2
  exit 1
fi
