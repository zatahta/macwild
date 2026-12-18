#!/usr/bin/env zsh
# install.sh - install a short `mw` command that runs macwild from anywhere.
#
# Usage:
#   ./install.sh              # picks a writable dir on PATH (e.g. /opt/homebrew/bin)
#   ./install.sh DIR          # install into a specific directory on PATH
set -e

emulate -L zsh

script_path="${0:A}"
src="${script_path:h}/macwild.zsh"
if [[ "${script_path:t}" != "install.sh" || ! -f "$src" ]]; then
  data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/macwild"
  if ! mkdir -p -- "$data_dir" 2>/dev/null; then
    print -u2 -- "install.sh: could not create $data_dir"
    exit 1
  fi
  if ! command -v curl >/dev/null 2>&1; then
    print -u2 -- "install.sh: macwild.zsh not found locally and curl is unavailable for download."
    exit 1
  fi
  print -r -- "Downloading macwild.zsh from GitHub..."
  if ! curl -fsSL --retry 3 -o "$data_dir/macwild.zsh.tmp" "https://raw.githubusercontent.com/zatahta/macwild/main/macwild.zsh"; then
    rm -f -- "$data_dir/macwild.zsh.tmp" 2>/dev/null
    print -u2 -- "install.sh: failed to download macwild.zsh. Check internet access and retry."
    exit 1
  fi
  mv -f -- "$data_dir/macwild.zsh.tmp" "$data_dir/macwild.zsh"
  src="$data_dir/macwild.zsh"
fi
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
