#!/usr/bin/env zsh
# install.sh - install a short `mw` command that runs macwild from anywhere.
#
# Usage:
#   ./install.sh              # picks a writable dir on PATH (e.g. /opt/homebrew/bin)
#   ./install.sh DIR          # install into a specific directory on PATH
set -e

emulate -L zsh

sha256_of() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print tolower($1)}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print tolower($1)}'
  else
    return 1
  fi
}

script_path="${0:A}"
src="${script_path:h}/macwild.zsh"
tmp_script=""
tmp_sums=""
cleanup_install_tmp() {
  [[ -n "$tmp_script" ]] && rm -f -- "$tmp_script" 2>/dev/null
  [[ -n "$tmp_sums" ]] && rm -f -- "$tmp_sums" 2>/dev/null
}

if [[ "${script_path:t}" != "install.sh" || ! -f "$src" ]]; then
  data_root="${XDG_DATA_HOME:-$HOME/.local/share}"
  if [[ -n "${XDG_DATA_HOME:-}" && "$XDG_DATA_HOME" != /* ]]; then
    data_root="$PWD/$XDG_DATA_HOME"
  fi
  data_dir="${data_root}/macwild"
  base_url="${MACWILD_BASE_URL:-https://raw.githubusercontent.com/zatahta/macwild/main}"
  case "$base_url" in
    https://*) ;;
    *) print -u2 -- "install.sh: refusing non-HTTPS base URL: $base_url"; exit 1 ;;
  esac
  if ! mkdir -p -- "$data_dir" 2>/dev/null; then
    print -u2 -- "install.sh: could not create $data_dir"
    exit 1
  fi
  if ! command -v curl >/dev/null 2>&1; then
    print -u2 -- "install.sh: macwild.zsh not found locally and curl is unavailable for download."
    exit 1
  fi
  if ! command -v shasum >/dev/null 2>&1 && ! command -v sha256sum >/dev/null 2>&1; then
    print -u2 -- "install.sh: shasum or sha256sum is required to verify the download."
    exit 1
  fi
  tmp_script="$(mktemp "$data_dir/macwild.zsh.XXXXXX")" || { print -u2 -- "install.sh: could not create temp file in $data_dir"; exit 1; }
  tmp_sums="$(mktemp "$data_dir/macwild-sums.XXXXXX")" || { cleanup_install_tmp; print -u2 -- "install.sh: could not create temp file in $data_dir"; exit 1; }
  trap cleanup_install_tmp EXIT INT TERM
  print -r -- "Downloading macwild.zsh from GitHub..."
  if ! curl -fsSL --retry 3 -o "$tmp_script" "$base_url/macwild.zsh"; then
    print -u2 -- "install.sh: failed to download macwild.zsh. Check internet access and retry."
    exit 1
  fi
  if ! curl -fsSL --retry 3 -o "$tmp_sums" "$base_url/SHA256SUMS"; then
    print -u2 -- "install.sh: failed to download SHA256SUMS for verification."
    exit 1
  fi
  expected_hash="$(awk '$2=="macwild.zsh" || $2=="*macwild.zsh" {print tolower($1); exit}' "$tmp_sums")"
  actual_hash="$(sha256_of "$tmp_script" || true)"
  if [[ ! "$expected_hash" =~ '^[0-9a-f]{64}$' || "$actual_hash" != "$expected_hash" ]]; then
    print -u2 -- "install.sh: SHA-256 verification failed for macwild.zsh."
    exit 1
  fi
  mv -f -- "$tmp_script" "$data_dir/macwild.zsh"
  tmp_script=""
  rm -f -- "$tmp_sums" 2>/dev/null
  tmp_sums=""
  src="$data_dir/macwild.zsh"
fi
trap - EXIT INT TERM
chmod +x "$src"

choose_dir() {
  local requested="${1:-}" d parent
  if [[ -n "$requested" ]]; then
    print -r -- "$requested"
    return
  fi
  for d in /usr/local/bin /opt/homebrew/bin "$HOME/.local/bin"; do
    if [[ -d "$d" && -w "$d" && ":$PATH:" == *":$d:"* ]]; then
      print -r -- "$d"
      return
    fi
  done
  for d in /usr/local/bin /opt/homebrew/bin "$HOME/.local/bin"; do
    parent="${d:A:h}"
    if [[ -w "$d" ]] || [[ -d "$parent" && -w "$parent" ]]; then
      mkdir -p -- "$d" 2>/dev/null && { print -r -- "$d"; return; }
    fi
  done
  print -r -- "$HOME/.local/bin"
}

dest_dir="$(choose_dir "${1:-}")"
if ! mkdir -p -- "$dest_dir" 2>/dev/null; then
  print -u2 -- "install.sh: cannot create directory: $dest_dir"
  exit 1
fi

target="${dest_dir%/}/mw"
if [[ -e "$target" && ! -L "$target" ]]; then
  print -u2 -- "install.sh: $target already exists (not a symlink); refusing to overwrite."
  print -u2 -- "            Remove it first or run: ./install.sh <another-dir-on-PATH>"
  exit 1
fi

ln -sf -- "$src" "$target"
print -r -- "Installed: $target -> $src"

case ":$PATH:" in
  *":${dest_dir%/}:"*) ;;
  *)
    print -r -- "Note: ${dest_dir%/} is not in your PATH."
    print -r -- "Add this to ~/.zshrc: export PATH=\"${dest_dir%/}:\$PATH\""
    ;;
esac

print -r -- "Run it with: mw"
print -r -- "Examples:   mw --deep --redact   |   mw --output ~/Desktop/mac-report"
