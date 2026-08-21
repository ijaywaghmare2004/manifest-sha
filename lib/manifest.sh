#!/usr/bin/env bash
# Shared helpers for the manifest CLI.

manifest_default_excludes=(
  ".git"
  ".cache"
  "node_modules"
  ".local/share/Trash"
  "Library/Caches"
)

manifest_usage() {
  cat <<'EOF'
Usage: bin/manifest <command> [options]

Commands:
  generate   Write a checksum manifest for a directory tree.
  verify     Check files against an existing manifest.
  help       Show this message.

Generate options:
  --root DIR        Directory to scan (default: $HOME).
  --output FILE     Manifest path (default: ./manifest.sha256).
  --exclude GLOB    Skip a relative path or directory; repeatable.
  --config FILE     Read simple key = "value" defaults from a TOML file.

Verify options:
  --root DIR        Directory that contains the files (default: $HOME).
  --manifest FILE   Manifest to verify (required).
  --config FILE     Read simple key = "value" defaults from a TOML file.
EOF
}

manifest_require_dir() {
  local dir="$1"
  if [ ! -d "$dir" ]; then
    printf 'error: not a directory: %s\n' "$dir" >&2
    return 2
  fi
}

manifest_hash_file() {
  local file="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$file" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$file" | awk '{print $1}'
  else
    printf 'error: need sha256sum or shasum\n' >&2
    return 127
  fi
}

manifest_is_excluded() {
  local rel="$1"
  shift
  local pattern
  for pattern in "$@"; do
    case "$rel" in
      "$pattern"|"$pattern"/*) return 0 ;;
    esac
  done
  return 1
}

manifest_load_config() {
  local file="$1"
  local line key value
  if [ ! -f "$file" ]; then
    printf 'error: config not found: %s\n' "$file" >&2
    return 2
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      ''|'#'*|'['*) continue ;;
    esac
    case "$line" in
      *=*) ;;
      *) continue ;;
    esac
    key="${line%%=*}"
    value="${line#*=}"
    key="${key//[[:space:]]/}"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    value="${value%\"}"
    value="${value#\"}"
    case "$key" in
      exclude) manifest_config_excludes+=("$value") ;;
      algorithm) manifest_config_algorithm="$value" ;;
    esac
  done < "$file"
}

manifest_generate() {
  local root="${HOME}"
  local output=""
  local config=""
  local excludes=("${manifest_default_excludes[@]}")
  local file rel hash tmp
  manifest_config_excludes=()
  manifest_config_algorithm="sha256"

  while [ "$#" -gt 0 ]; do
    case "$1" in
      --root) [ "$#" -ge 2 ] || { printf 'error: --root needs a value\n' >&2; return 2; }; root="$2"; shift 2 ;;
      --output) [ "$#" -ge 2 ] || { printf 'error: --output needs a value\n' >&2; return 2; }; output="$2"; shift 2 ;;
      --exclude) [ "$#" -ge 2 ] || { printf 'error: --exclude needs a value\n' >&2; return 2; }; excludes+=("$2"); shift 2 ;;
      --config) [ "$#" -ge 2 ] || { printf 'error: --config needs a value\n' >&2; return 2; }; config="$2"; shift 2 ;;
      *) printf 'error: unknown generate option: %s\n' "$1" >&2; return 2 ;;
    esac
  done

  manifest_require_dir "$root" || return $?
  if [ -n "$config" ]; then
    manifest_load_config "$config" || return $?
    if [ "${#manifest_config_excludes[@]}" -gt 0 ]; then
      excludes+=("${manifest_config_excludes[@]}")
    fi
  fi
  if [ -z "$output" ]; then
    output="$PWD/manifest.sha256"
  fi

  tmp="$(mktemp "${TMPDIR:-/tmp}/manifest.XXXXXX")" || return 1
  while IFS= read -r -d '' file; do
    rel="${file#"$root"/}"
    if manifest_is_excluded "$rel" "${excludes[@]}"; then
      continue
    fi
    hash="$(manifest_hash_file "$file")" || { rm -f "$tmp"; return 1; }
    printf '%s  %s\n' "$hash" "$rel" >> "$tmp"
  done < <(find "$root" -type f -print0 2>/dev/null)

  sort -k2 "$tmp" > "$output"
  rm -f "$tmp"
  printf 'wrote %s\n' "$output"
}

manifest_verify() {
  local root="${HOME}"
  local manifest=""
  local config=""
  local line hash rel file actual total=0 failed=0
  manifest_config_excludes=()
  manifest_config_algorithm="sha256"

  while [ "$#" -gt 0 ]; do
    case "$1" in
      --root) [ "$#" -ge 2 ] || { printf 'error: --root needs a value\n' >&2; return 2; }; root="$2"; shift 2 ;;
      --manifest) [ "$#" -ge 2 ] || { printf 'error: --manifest needs a value\n' >&2; return 2; }; manifest="$2"; shift 2 ;;
      --config) [ "$#" -ge 2 ] || { printf 'error: --config needs a value\n' >&2; return 2; }; config="$2"; shift 2 ;;
      *) printf 'error: unknown verify option: %s\n' "$1" >&2; return 2 ;;
    esac
  done

  manifest_require_dir "$root" || return $?
  if [ -n "$config" ]; then
    manifest_load_config "$config" || return $?
  fi
  if [ -z "$manifest" ]; then
    printf 'error: --manifest is required\n' >&2
    return 2
  fi
  if [ ! -f "$manifest" ]; then
    printf 'error: manifest not found: %s\n' "$manifest" >&2
    return 2
  fi

  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      ''|'#'*) continue ;;
    esac
    case "$line" in
      *'  '*) ;;
      *) printf 'malformed line: %s\n' "$line" >&2; failed=$((failed + 1)); continue ;;
    esac
    hash="${line%%  *}"
    rel="${line#*  }"
    case "$rel" in
      /*|..|../*|*/..|*/../*) printf 'unsafe path: %s\n' "$rel" >&2; failed=$((failed + 1)); continue ;;
    esac
    total=$((total + 1))
    file="$root/$rel"
    if [ ! -f "$file" ]; then
      printf 'missing: %s\n' "$rel" >&2
      failed=$((failed + 1))
      continue
    fi
    actual="$(manifest_hash_file "$file")" || { failed=$((failed + 1)); continue; }
    if [ "$actual" != "$hash" ]; then
      printf 'mismatch: %s\n' "$rel" >&2
      failed=$((failed + 1))
    fi
  done < "$manifest"

  printf 'verified %d files, %d failed\n' "$total" "$failed"
  [ "$failed" -eq 0 ]
}
