#!/usr/bin/env zsh
# macwild - read-only audit, hardware inventory, diagnostics and drive benchmark
# built to check new, used and refurbished Apple Silicon MacBooks.
#
# Pure zsh, no dependencies required. Optional: smartctl (smartmontools)
# for deeper NVMe SMART data, and sudo/powermetrics for live SoC temperatures.
#
# License: MIT

emulate -L zsh

VERSION="1.0.0"
APP_NAME="macwild"

# ---------------------------------------------------------------------------
# Defaults / globals
# ---------------------------------------------------------------------------
REDACT=0
DEEP=0
BENCH=1
BENCH_SIZE_MB=256
OUTDIR=""
COLOR_MODE="auto"
COLOR_ON=0

RUN_USER="${SUDO_USER:-$USER}"
RUN_HOME="$HOME"
TARGET_UID=""
BENCH_TMP=""

STAMP="$(date '+%Y%m%d-%H%M%S')"
GEN_HUMAN="$(date '+%Y-%m-%d %H:%M:%S %Z')"
GEN_ISO="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

# Report records (parallel arrays, 1-indexed)
typeset -a SECTION_ORDER
typeset -A SECTION_SEEN
CUR_SEC=""
typeset -a REC_SEC REC_KIND REC_LABEL REC_VALUE

# Profiler / system caches
SP_HW=""
SP_POWER=""
SP_DISPLAY=""
SP_STORAGE=""
SP_NVME=""
SP_SOFTWARE=""
SP_WIFI=""
SP_AUDIO=""
SP_CAMERA=""
SP_TB=""
SP_USB=""
SP_BT=""

# Summary values
SUMMARY_ISSUES=0
SUMMARY_WARNINGS=0
SUMMARY_FINDINGS=()

# Redaction terms (literal identifiers discovered at runtime)
typeset -a REDACT_TERMS

# ---------------------------------------------------------------------------
# Basic helpers
# ---------------------------------------------------------------------------
die() {
  print -u2 -r -- "${APP_NAME}: $1"
  exit 1
}

have() {
  (( $+commands[$1] ))
}

trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  print -r -- "$s"
}

sanitize_device_tag() {
  local s="$1"
  s="$(printf '%s' "$s" | LC_ALL=C tr -d $'\047\042' | LC_ALL=C sed -E 's/[^A-Za-z0-9._-]+/-/g; s/^-+//; s/-+$//; s/-+/-/g')"
  [[ -n "$s" ]] || s="device"
  print -r -- "$s"
}

add_term() {
  local t="$1"
  t="$(trim "$t")"
  [[ ${#t} -ge 3 ]] || return 0
  local existing
  for existing in "${REDACT_TERMS[@]}"; do
    [[ "$existing" == "$t" ]] && return 0
  done
  REDACT_TERMS+=("$t")
}

# Extract "Key: value" from any indented text block (system_profiler,
# diskutil, smartctl, ...). Matches the first line whose trimmed text starts
# with "Key:".
kv_get() {
  local text="$1" key="$2"
  printf '%s\n' "$text" | awk -v key="$key" '
    {
      line = $0
      sub(/^[ \t]+/, "", line)
      sub(/[ \t]+$/, "", line)
      if (index(line, key ":") == 1) {
        v = substr(line, length(key) + 2)
        sub(/^[ \t]+/, "", v)
        print v
        exit
      }
    }'
}

count_lines() {
  awk 'END { print NR }'
}

join_lines() {
  awk '
    {
      gsub(/^[ \t]+/, "")
      gsub(/[ \t]+$/, "")
      if ($0 == "") next
      if (NR > 1 && printed) printf ", "
      printf "%s", $0
      printed = 1
    }
    END { if (printed) printf "\n" }'
}

# ---------------------------------------------------------------------------
# Report record helpers
# ---------------------------------------------------------------------------
section() {
  CUR_SEC="$1"
  if [[ -z "${SECTION_SEEN[$CUR_SEC]:-}" ]]; then
    SECTION_SEEN[$CUR_SEC]=1
    SECTION_ORDER+=("$CUR_SEC")
  fi
}

_sanitize_value() {
  local v="$1"
  v="${v//$'\n'/ }"
  v="${v//$'\r'/ }"
  v="${v//$'\t'/ }"
  v="$(trim "$v")"
  print -r -- "$v"
}

row() {
  local label="$1" value="${2:-N/A}"
  [[ -n "$value" ]] || value="N/A"
  value="$(_sanitize_value "$value")"
  REC_SEC+=("$CUR_SEC")
  REC_KIND+=("row")
  REC_LABEL+=("$label")
  REC_VALUE+=("$value")
}

note() {
  local value
  value="$(_sanitize_value "$1")"
  REC_SEC+=("$CUR_SEC")
  REC_KIND+=("note")
  REC_LABEL+=("")
  REC_VALUE+=("$value")
}

subhead() {
  local value
  value="$(_sanitize_value "$1")"
  REC_SEC+=("$CUR_SEC")
  REC_KIND+=("sub")
  REC_LABEL+=("")
  REC_VALUE+=("$value")
}

raw() {
  local value
  value="$(_sanitize_value "$1")"
  REC_SEC+=("$CUR_SEC")
  REC_KIND+=("raw")
  REC_LABEL+=("")
  REC_VALUE+=("$value")
}

# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
usage() {
  cat <<'EOF'
macwild - read-only audit, hardware inventory, diagnostics and drive
benchmark built to check new, used and refurbished Apple Silicon MacBooks.

Usage:
  macwild [options]

Options:
  --deep              Include installed apps, launch agents/daemons, system
                      extensions, third-party kexts, listening ports, network
                      details, shares, printers, VPN services and live load.
  --redact            Mask serial numbers, UUIDs, hostname, user names, home
                      paths, IP/MAC addresses and other identifiers in all
                      output (terminal and files).
  -o, --output DIR    Write reports to DIR: .log, .json, .html and .csv.
  --no-benchmark      Skip the temporary-file drive speed test.
  --bench-size MB     Benchmark file size in MiB (16-2048, default 256).
  --no-color          Disable ANSI colors (also honors NO_COLOR).
  --color             Force ANSI colors even when not writing to a TTY.
  -h, --help          Show this help and exit.
  -V, --version       Show version and exit.

Examples:
  macwild
  macwild --deep --redact
  macwild --output ~/Desktop/mac-report
  macwild --deep --no-benchmark --output ~/Desktop/mac-report

Read-only by design: the only writes are a temporary benchmark file that is
deleted on exit and optional report files you ask for with --output.
No network requests are made. Apple Silicon Macs only.
EOF
}

parse_args() {
  while (( $# )); do
    case "$1" in
      --deep)
        DEEP=1
        ;;
      --redact)
        REDACT=1
        ;;
      -o|--output)
        shift
        [[ -n "${1:-}" ]] || die "--output requires a directory"
        OUTDIR="$1"
        ;;
      --output=*)
        OUTDIR="${1#*=}"
        [[ -n "$OUTDIR" ]] || die "--output requires a directory"
        ;;
      --no-benchmark)
        BENCH=0
        ;;
      --bench-size)
        shift
        [[ -n "${1:-}" ]] || die "--bench-size requires a value in MiB"
        BENCH_SIZE_MB="$1"
        ;;
      --bench-size=*)
        BENCH_SIZE_MB="${1#*=}"
        ;;
      --no-color)
        COLOR_MODE="never"
        ;;
      --color)
        COLOR_MODE="always"
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      -V|--version)
        print -r -- "${APP_NAME} ${VERSION}"
        exit 0
        ;;
      --)
        shift
        break
        ;;
      -*)
        die "unknown option: $1 (try --help)"
        ;;
      *)
        die "unexpected argument: $1 (try --help)"
        ;;
    esac
    shift
  done

  if (( $# )); then
    die "unexpected argument: $1 (try --help)"
  fi

  [[ "$BENCH_SIZE_MB" == <-> ]] || die "--bench-size must be an integer between 16 and 2048"
  (( BENCH_SIZE_MB >= 16 && BENCH_SIZE_MB <= 2048 )) || die "--bench-size must be between 16 and 2048"
}

preflight() {
  [[ "$(uname -s)" == "Darwin" ]] || die "macwild supports macOS only."

  local arm64
  arm64="$(sysctl -n hw.optional.arm64 2>/dev/null)"
  [[ "$arm64" == "1" ]] || die "macwild supports Apple Silicon Macs only (this is an Intel Mac or not arm64-capable)."

  local cmds=(sw_vers uname sysctl system_profiler ioreg pmset diskutil defaults find stat awk sed grep perl)
  local c
  for c in "${cmds[@]}"; do
    have "$c" || die "required command not found: $c"
  done

  if [[ "${COLOR_MODE}" == "always" ]]; then
    COLOR_ON=1
  elif [[ "${COLOR_MODE}" == "never" || -n "${NO_COLOR:-}" || ! -t 1 ]]; then
    COLOR_ON=0
  else
    COLOR_ON=1
  fi

  # When run under sudo, report on the invoking user's files as well.
  if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
    RUN_USER="${SUDO_USER}"
    local h
    h="$(dscl . -read "/Users/${RUN_USER}" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
    [[ -d "$h" ]] && RUN_HOME="$h"
  fi
  TARGET_UID="$(id -u "$RUN_USER" 2>/dev/null || true)"

  trap cleanup EXIT INT TERM
}

cleanup() {
  if [[ -n "${BENCH_TMP:-}" && -e "$BENCH_TMP" ]]; then
    rm -f -- "$BENCH_TMP" 2>/dev/null
  fi
}

init_redaction_terms() {
  local host short_host full_name comp_name
  host="$(hostname 2>/dev/null)"
  short_host="${host%.local}"
  add_term "$host"
  add_term "$short_host"
  add_term "$(hostname -s 2>/dev/null)"
  add_term "$RUN_USER"
  add_term "$USER"
  add_term "/Users/${RUN_USER}"
  add_term "${HOME}"
  full_name="$(id -F "$RUN_USER" 2>/dev/null)"
  add_term "$full_name"
  comp_name="$(kv_get "$SP_SOFTWARE" "Computer Name")"
  add_term "$comp_name"
  # Diagnostic report filenames often use computer name with spaces removed
  add_term "${comp_name// /}"
  add_term "${comp_name// /-}"
  add_term "${comp_name// /_}"
  add_term "${comp_name//[^A-Za-z0-9-]/}"
}

collect_profiler_data() {
  SP_HW="$(system_profiler SPHardwareDataType 2>/dev/null)"
  SP_POWER="$(system_profiler SPPowerDataType 2>/dev/null)"
  SP_DISPLAY="$(system_profiler SPDisplaysDataType 2>/dev/null)"
  SP_STORAGE="$(system_profiler SPStorageDataType 2>/dev/null)"
  SP_NVME="$(system_profiler SPNVMeDataType 2>/dev/null)"
  SP_SOFTWARE="$(system_profiler SPSoftwareDataType 2>/dev/null)"
  SP_WIFI="$(system_profiler SPAirPortDataType 2>/dev/null)"
  SP_AUDIO="$(system_profiler SPAudioDataType 2>/dev/null)"
  SP_CAMERA="$(system_profiler SPCameraDataType 2>/dev/null)"
  SP_TB="$(system_profiler SPThunderboltDataType 2>/dev/null)"
  SP_USB="$(system_profiler SPUSBDataType 2>/dev/null)"
  SP_BT="$(system_profiler SPBluetoothDataType 2>/dev/null)"

  # Add identifiers from these blocks to the redaction term list now so
  # redaction applied later covers every section retroactively.
  add_term "$(kv_get "$SP_HW" "Serial Number (system)")"
  add_term "$(kv_get "$SP_HW" "Hardware UUID")"
  add_term "$(kv_get "$SP_HW" "Provisioning UDID")"
  add_term "$(kv_get "$SP_NVME" "Serial Number")"
  add_term "$(kv_get "$SP_POWER" "Serial Number")"
  add_term "$(kv_get "$SP_NVME" "Model Number")"
}

# ---------------------------------------------------------------------------
# Section: Identity
# ---------------------------------------------------------------------------
collect_identity() {
  section "Identity"

  local model_name model_id model_num chip cores mem_bytes mem_gb gpu
  model_name="$(kv_get "$SP_HW" "Model Name")"
  model_id="$(kv_get "$SP_HW" "Model Identifier")"
  [[ -n "$model_id" ]] || model_id="$(sysctl -n hw.model 2>/dev/null)"
  model_num="$(kv_get "$SP_HW" "Model Number")"
  chip="$(kv_get "$SP_HW" "Chip")"
  [[ -n "$chip" ]] || chip="$(sysctl -n machdep.cpu.brand_string 2>/dev/null)"
  cores="$(kv_get "$SP_HW" "Total Number of Cores")"
  mem_bytes="$(sysctl -n hw.memsize 2>/dev/null)"
  mem_gb=""
  if [[ "$mem_bytes" == <-> ]]; then
    mem_gb="$(awk -v b="$mem_bytes" 'BEGIN { printf "%.0f GB (%d bytes)", b / 1073741824, b }')"
  fi
  gpu="$(kv_get "$SP_DISPLAY" "Total Number of Cores")"

  row "Model Name" "$model_name"
  row "Model Identifier" "$model_id"
  row "Model Number" "$model_num"
  row "Chip" "$chip"
  row "CPU Cores" "$cores"
  if [[ -n "$gpu" ]]; then
    row "GPU Cores" "$gpu"
  fi
  row "Memory" "$mem_gb"

  local p_cores e_cores
  p_cores="$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null)"
  e_cores="$(sysctl -n hw.perflevel1.physicalcpu 2>/dev/null)"
  if [[ "$p_cores" == <-> && "$e_cores" == <-> ]]; then
    row "Core Layout" "${p_cores} performance + ${e_cores} efficiency"
  fi

  local os_ver os_build kernel
  os_ver="$(sw_vers -productVersion 2>/dev/null)"
  os_build="$(sw_vers -buildVersion 2>/dev/null)"
  kernel="$(uname -r 2>/dev/null)"
  row "macOS Version" "${os_ver} (${os_build})"
  row "Kernel" "Darwin ${kernel} ($(uname -m))"
  row "Boot Mode" "$(kv_get "$SP_SOFTWARE" "Boot Mode")"
  row "Time Since Boot" "$(kv_get "$SP_SOFTWARE" "Time since boot")"
  row "Computer Name" "$(kv_get "$SP_SOFTWARE" "Computer Name")"
  row "Serial Number" "$(kv_get "$SP_HW" "Serial Number (system)")"
  row "Hardware UUID" "$(kv_get "$SP_HW" "Hardware UUID")"
  row "Provisioning UDID" "$(kv_get "$SP_HW" "Provisioning UDID")"
  row "Architecture" "Apple Silicon (arm64)"
}

# ---------------------------------------------------------------------------
# Section: Battery
# ---------------------------------------------------------------------------
collect_battery() {
  section "Battery"

  local batt_out batt_head batt_line source charge state remaining
  batt_out="$(pmset -g batt 2>/dev/null)"
  batt_head="$(printf '%s\n' "$batt_out" | sed -n '1p')"
  batt_line="$(printf '%s\n' "$batt_out" | sed -n '2p')"
  source="$(printf '%s' "$batt_head" | sed -nE "s/^Now drawing from '(.*)'/\1/p")"
  [[ -n "$source" ]] || source="N/A"
  charge="$(printf '%s' "$batt_line" | awk -F';' '{print $1}' | grep -oE '[0-9]+%' | head -1)"
  state="$(printf '%s' "$batt_line" | awk -F';' '{gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
  remaining="$(printf '%s' "$batt_line" | awk -F';' '{gsub(/^[ \t]+|[ \t]+$/, "", $3); print $3}' | sed -E 's/ present: (true|false)$//')"

  local ioreg_bat batdata design full nominal cycles batt_serial wear wear_num
  ioreg_bat="$(ioreg -rn AppleSmartBattery 2>/dev/null)"
  batdata="$(printf '%s\n' "$ioreg_bat" | grep -m1 '"BatteryData" =' 2>/dev/null)"
  design="$(printf '%s' "$batdata" | sed -nE 's/.*"DesignCapacity"=([0-9]+).*/\1/p')"
  full="$(printf '%s' "$batdata" | sed -nE 's/.*"AppleRawMaxCapacity"=([0-9]+).*/\1/p')"
  [[ -n "$full" ]] || full="$(printf '%s' "$batdata" | sed -nE 's/.*"FullChargeCapacity"=([0-9]+).*/\1/p')"
  nominal="$(printf '%s' "$batdata" | sed -nE 's/.*"NominalChargeCapacity"=([0-9]+).*/\1/p')"
  cycles="$(kv_get "$SP_POWER" "Cycle Count")"
  [[ -n "$cycles" ]] || cycles="$(printf '%s' "$ioreg_bat" | sed -nE 's/.*"CycleCount" = ([0-9]+).*/\1/p' | head -1)"
  batt_serial="$(printf '%s\n' "$ioreg_bat" | sed -nE 's/.*"Serial" = "([^"]+)".*/\1/p' | head -1)"
  add_term "$batt_serial"

  wear="N/A"
  wear_num=""
  if [[ "$design" == <-> && "$full" == <-> ]]; then
    wear_num="$(awk -v d="$design" -v f="$full" 'BEGIN { if (d > 0) printf "%.1f", (d - f) / d * 100 }')"
    [[ -n "$wear_num" ]] && wear="${wear_num}% (computed from raw capacity)"
  fi

  row "Power Source" "$source"
  row "Charge Level" "$charge"
  row "State" "$state"
  row "Time Remaining / Estimate" "$remaining"
  row "Condition" "$(kv_get "$SP_POWER" "Condition")"
  row "Maximum Capacity (Apple)" "$(kv_get "$SP_POWER" "Maximum Capacity")"
  row "Computed Wear" "$wear"
  if [[ -n "$design" ]]; then
    row "Design Capacity" "${design} mAh"
  fi
  if [[ -n "$full" ]]; then
    row "Full Charge Capacity" "${full} mAh"
  fi
  if [[ -n "$nominal" ]]; then
    row "Nominal Charge Capacity" "${nominal} mAh"
  fi
  row "Cycle Count" "$cycles"
  row "Battery Serial" "$batt_serial"
  row "Battery Installed" "$(printf '%s\n' "$ioreg_bat" | sed -nE 's/.*"BatteryInstalled" = ([A-Za-z]+).*/\1/p' | head -1)"

  local ac_connected ac_charging wattage
  ac_connected="$(kv_get "$SP_POWER" "Connected")"
  ac_charging="$(kv_get "$SP_POWER" "Charging")"
  wattage="$(kv_get "$SP_POWER" "Wattage")"
  row "AC Charger Connected" "$ac_connected"
  row "AC Charger Charging" "$ac_charging"
  if [[ -n "$wattage" ]]; then
    row "AC Charger Wattage" "$wattage"
  fi

  BAT_WEAR_NUM="${wear_num}"
  BAT_CONDITION="$(kv_get "$SP_POWER" "Condition")"
  BAT_CYCLES="$cycles"
}

# ---------------------------------------------------------------------------
# Section: Storage (+ smartctl)
# ---------------------------------------------------------------------------
collect_storage() {
  section "Storage"

  local dinfo dev_node vol_name fs smart_status protocol container total free
  dinfo="$(diskutil info / 2>/dev/null)"
  dev_node="$(kv_get "$dinfo" "Device Node")"
  vol_name="$(kv_get "$dinfo" "Volume Name")"
  fs="$(kv_get "$dinfo" "File System Personality")"
  smart_status="$(kv_get "$dinfo" "SMART Status")"
  STORAGE_SMART_STATUS="$smart_status"
  protocol="$(kv_get "$dinfo" "Protocol")"
  container="$(kv_get "$dinfo" "APFS Container")"
  total="$(kv_get "$dinfo" "Container Total Space")"
  free="$(kv_get "$dinfo" "Container Free Space")"

  row "Boot Volume" "${vol_name} (${dev_node})"
  row "File System" "$fs"
  row "APFS Container" "$container"
  row "Protocol" "$protocol"
  row "SMART Status (diskutil)" "$smart_status"
  row "Total Space" "$total"
  row "Free Space" "$free"

  local total_b free_b used_pct
  total_b="$(printf '%s' "$total" | sed -nE 's/.*\(([0-9]+) [Bb]ytes\).*/\1/p')"
  free_b="$(printf '%s' "$free" | sed -nE 's/.*\(([0-9]+) [Bb]ytes\).*/\1/p')"
  if [[ "$total_b" == <-> && "$free_b" == <-> ]]; then
    used_pct="$(awk -v t="$total_b" -v f="$free_b" 'BEGIN { if (t > 0) printf "%.1f%%", (t - f) / t * 100 }')"
    row "Space Used" "$used_pct"
  fi

  # Physical SSD from NVMe profiler
  local ssd_model ssd_cap ssd_fw ssd_serial trim bsd_name
  ssd_model="$(kv_get "$SP_NVME" "Model")"
  ssd_cap="$(kv_get "$SP_NVME" "Capacity")"
  ssd_fw="$(kv_get "$SP_NVME" "Revision")"
  ssd_serial="$(kv_get "$SP_NVME" "Serial Number")"
  trim="$(kv_get "$SP_NVME" "TRIM Support")"
  bsd_name="$(kv_get "$SP_NVME" "BSD Name")"
  [[ -n "$bsd_name" ]] || bsd_name="disk0"
  add_term "$ssd_serial"

  row "SSD Model" "$ssd_model"
  row "SSD Capacity" "$ssd_cap"
  row "SSD Firmware" "$ssd_fw"
  row "SSD Serial" "$ssd_serial"
  row "TRIM Support" "$trim"
  row "NVMe SMART (profiler)" "$(kv_get "$SP_NVME" "S.M.A.R.T. status")"

  SMART_OK=0
  SMART_USED=""
  SMART_USED_NUM=""
  SMART_TEMP=""
  SMART_MEDIA_ERRORS=""
  SMART_SPARE=""

  if have smartctl; then
    local smart_out overall
    smart_out="$(smartctl -a "/dev/${bsd_name}" 2>&1)"
    overall="$(printf '%s\n' "$smart_out" | sed -nE 's/^SMART overall-health self-assessment test result: //p' | head -1)"
    if [[ -n "$overall" ]]; then
      row "NVMe SMART (smartctl)" "$overall"
      SMART_TEMP="$(kv_get "$smart_out" "Temperature")"
      SMART_SPARE="$(kv_get "$smart_out" "Available Spare")"
      SMART_USED="$(kv_get "$smart_out" "Percentage Used")"
      SMART_USED_NUM="${SMART_USED%%\%*}"
      row "NVMe Temperature" "$SMART_TEMP"
      row "NVMe Available Spare" "$SMART_SPARE"
      row "NVMe Percentage Used" "$SMART_USED"
      row "NVMe Data Units Read" "$(kv_get "$smart_out" "Data Units Read")"
      row "NVMe Data Units Written" "$(kv_get "$smart_out" "Data Units Written")"
      row "NVMe Power On Hours" "$(kv_get "$smart_out" "Power On Hours")"
      row "NVMe Power Cycles" "$(kv_get "$smart_out" "Power Cycles")"
      row "NVMe Unsafe Shutdowns" "$(kv_get "$smart_out" "Unsafe Shutdowns")"
      SMART_MEDIA_ERRORS="$(kv_get "$smart_out" "Media and Data Integrity Errors")"
      row "NVMe Media Errors" "$SMART_MEDIA_ERRORS"
      row "NVMe Error Log Entries" "$(kv_get "$smart_out" "Error Information Log Entries")"
      row "NVMe Critical Warning" "$(kv_get "$smart_out" "Critical Warning")"
      [[ "$overall" == *PASSED* ]] && SMART_OK=1
    else
      local err_line
      err_line="$(printf '%s\n' "$smart_out" | grep -iE 'permission|root|not supported|failed|error' | head -1)"
      note "smartctl could not read NVMe SMART data${err_line:+: ${err_line}}"
      [[ "$smart_status" == "Verified" ]] && SMART_OK=1
    fi
  else
    note "smartctl not installed -- NVMe wear/temperature/power-on-hours unavailable. Install smartmontools for deeper SMART data."
    if [[ "$smart_status" == "Verified" ]]; then
      SMART_OK=1
    fi
  fi
}

# ---------------------------------------------------------------------------
# Section: Drive benchmark
# ---------------------------------------------------------------------------
_dd_line() {
  printf '%s\n' "$1" | grep 'bytes transferred in' | tail -1
}

_dd_mbs() {
  local line="$1" bps
  bps="$(printf '%s\n' "$line" | sed -nE 's/.*\(([0-9]+) bytes\/sec\).*/\1/p' | head -1)"
  [[ -n "$bps" ]] || return 1
  awk -v b="$bps" 'BEGIN { printf "%.0f", b / 1000000 }'
}

_dd_secs() {
  local line="$1"
  printf '%s\n' "$line" | sed -nE 's/.*bytes transferred in ([0-9.]+) secs.*/\1/p' | head -1
}

collect_benchmark() {
  section "Drive Benchmark"

  if (( ! BENCH )); then
    note "Benchmark skipped (--no-benchmark)."
    BENCH_READ_MBS=""
    BENCH_WRITE_MBS=""
    return
  fi

  local dir="${TMPDIR:-/tmp}"
  dir="${dir%/}"
  [[ -d "$dir" ]] || dir="/tmp"

  local avail_mb
  avail_mb="$(df -m "$dir" 2>/dev/null | awk 'NR==2 { print $4 }')"
  if [[ "$avail_mb" != <-> ]]; then
    avail_mb=0
  fi
  if (( avail_mb < BENCH_SIZE_MB + 256 )); then
    note "Benchmark skipped: not enough free space in ${dir} (need $((BENCH_SIZE_MB + 256)) MiB free)."
    BENCH_READ_MBS=""
    BENCH_WRITE_MBS=""
    return
  fi

  BENCH_TMP="${dir}/${APP_NAME}-bench-$$-${RANDOM}.tmp"
  row "Test Size" "${BENCH_SIZE_MB} MiB"

  local out wline wsecs wmbs rd_ms rline rsecs rmbs
  local write_direct=1 read_direct=1

  # Write test: direct I/O + fsync
  out="$(LC_ALL=C dd if=/dev/zero of="$BENCH_TMP" bs=1m count="$BENCH_SIZE_MB" oflag=direct conv=fsync 2>&1)"
  wline="$(_dd_line "$out")"
  if [[ -z "$wline" ]]; then
    write_direct=0
    out="$(LC_ALL=C dd if=/dev/zero of="$BENCH_TMP" bs=1m count="$BENCH_SIZE_MB" conv=fsync 2>&1)"
    wline="$(_dd_line "$out")"
  fi
  wsecs="$(_dd_secs "$wline")"
  wmbs=""
  if [[ -n "$wline" ]]; then
    wmbs="$(_dd_mbs "$wline")"
    row "Write Speed" "${wmbs} MB/s (${wsecs} sec, $((BENCH_SIZE_MB * 1048576 / 1000000)) MB)"
  else
    note "Write benchmark failed in ${dir}."
  fi

  sync 2>/dev/null

  # Read test: direct I/O (bypasses page cache)
  out="$(LC_ALL=C dd if="$BENCH_TMP" of=/dev/null bs=1m count="$BENCH_SIZE_MB" iflag=direct 2>&1)"
  rline="$(_dd_line "$out")"
  if [[ -z "$rline" ]]; then
    read_direct=0
    out="$(LC_ALL=C dd if="$BENCH_TMP" of=/dev/null bs=1m count="$BENCH_SIZE_MB" 2>&1)"
    rline="$(_dd_line "$out")"
  fi
  rsecs="$(_dd_secs "$rline")"
  rmbs=""
  if [[ -n "$rline" ]]; then
    rmbs="$(_dd_mbs "$rline")"
    row "Read Speed" "${rmbs} MB/s (${rsecs} sec)"
  else
    note "Read benchmark failed."
  fi

  if (( write_direct && read_direct )); then
    row "I/O Mode" "Direct I/O (unbuffered/uncached)"
  else
    row "I/O Mode" "Partial buffered fallback (direct I/O unsupported on this volume)"
  fi
  note "Temporary benchmark file is deleted on exit."

  BENCH_READ_MBS="${rmbs:-}"
  BENCH_WRITE_MBS="${wmbs:-}"
  cleanup
  BENCH_TMP=""
}

# ---------------------------------------------------------------------------
# Section: Ownership & Locks
# ---------------------------------------------------------------------------
collect_ownership() {
  section "Ownership & Locks"

  local act_lock fmm_raw fmm_status profiles_status dep mdm
  act_lock="$(kv_get "$SP_HW" "Activation Lock Status")"
  fmm_raw="$(defaults read /Library/Preferences/com.apple.FindMyMac FMMEnabled 2>/dev/null)"
  case "$fmm_raw" in
    1|true|YES) fmm_status="Enabled" ;;
    0|false|NO) fmm_status="Disabled" ;;
    *) fmm_status="Unknown (may require admin)" ;;
  esac

  profiles_status="$(profiles status -type enrollment 2>/dev/null)"
  dep="$(kv_get "$profiles_status" "Enrolled via DEP")"
  mdm="$(kv_get "$profiles_status" "MDM enrollment")"
  [[ -n "$dep" ]] || dep="Unknown"
  [[ -n "$mdm" ]] || mdm="Unknown"

  row "Activation Lock" "$act_lock"
  row "Find My Mac" "$fmm_status"
  row "DEP Enrollment" "$dep"
  row "MDM Enrollment" "$mdm"

  local prof_list prof_count prof_names
  prof_list="$(profiles list -type configuration 2>/dev/null)"
  prof_count="$(printf '%s\n' "$prof_list" | grep -c 'profileIdentifier:' 2>/dev/null)"
  [[ "$prof_count" == <-> ]] || prof_count=0
  prof_names="$(profiles show -type configuration 2>/dev/null | sed -nE 's/^.*attribute: name: //p' | sort -u | join_lines)"
  if (( prof_count > 0 )); then
    row "Configuration Profiles" "${prof_count} installed${prof_names:+: ${prof_names}}"
  else
    row "Configuration Profiles" "None"
  fi

  note "Activation Lock and MDM/DEP must be cleared by the current owner before erasing or reselling."
  note "Apple warranty/coverage is not checked online; verify the serial at checkcoverage.apple.com."

  ACTIVATION_LOCK="$act_lock"
  MDM_ENROLLED="$mdm"
  DEP_ENROLLED="$dep"
}

# ---------------------------------------------------------------------------
# Section: Security
# ---------------------------------------------------------------------------
collect_security() {
  section "Security"

  local sip_raw sip authenticated_root fv_raw fv gk_raw gk
  sip_raw="$(csrutil status 2>/dev/null)"
  sip="$(printf '%s' "$sip_raw" | sed -nE 's/^System Integrity Protection status: ([A-Za-z]+).*/\1/p')"
  [[ -n "$sip" ]] || sip="$sip_raw"
  authenticated_root="$(csrutil authenticated-root status 2>/dev/null | sed -nE 's/^Authenticated Root status: ([A-Za-z]+).*/\1/p')"

  fv_raw="$(fdesetup status 2>/dev/null)"
  case "$fv_raw" in
    *"FileVault is On"*) fv="On" ;;
    *"FileVault is Off"*) fv="Off" ;;
    *) fv="${fv_raw:-Unknown}" ;;
  esac

  gk_raw="$(spctl --status 2>/dev/null)"
  case "$gk_raw" in
    *"assessments enabled"*) gk="Enabled" ;;
    *"assessments disabled"*) gk="Disabled" ;;
    *) gk="${gk_raw:-Unknown}" ;;
  esac

  local fw_raw fw stealth_raw stealth
  fw_raw="$(/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate 2>/dev/null)"
  case "$fw_raw" in
    *"Firewall is enabled"*) fw="Enabled" ;;
    *"Firewall is disabled"*) fw="Disabled" ;;
    *) fw="${fw_raw:-Unknown}" ;;
  esac
  stealth_raw="$(/usr/libexec/ApplicationFirewall/socketfilterfw --getstealthmode 2>/dev/null)"
  case "$stealth_raw" in
    *"Stealth mode enabled"*|*"stealth mode is on"*) stealth="Enabled" ;;
    *"Stealth mode disabled"*|*"stealth mode is off"*) stealth="Disabled" ;;
    *) stealth="Unknown" ;;
  esac

  row "System Integrity Protection" "$sip"
  row "Authenticated Root" "${authenticated_root:-N/A}"
  row "FileVault" "$fv"
  row "Gatekeeper" "$gk"
  row "Application Firewall" "$fw"
  row "Firewall Stealth Mode" "$stealth"

  local secure_boot
  if (( EUID == 0 )) && have bputil; then
    secure_boot="$(bputil -d 2>/dev/null | awk '/Security Mode|Signed System Volume|Local Policy|Recovery OS/ {gsub(/^[ \t]+/, ""); print}' | head -4 | join_lines)"
    [[ -n "$secure_boot" ]] || secure_boot="See bputil output (available)"
    row "Secure Boot / Security Mode" "$secure_boot"
  else
    row "Secure Boot / Security Mode" "N/A (run with sudo for bputil details)"
  fi

  local xp_path xp_ver
  xp_path="/Library/Apple/System/Library/CoreServices/XProtect.app/Contents/Info.plist"
  if [[ -f "$xp_path" ]] && have plutil; then
    xp_ver="$(plutil -extract CFBundleShortVersionString raw "$xp_path" 2>/dev/null)"
  fi
  row "XProtect Version" "${xp_ver:-Unknown}"

  local ssh_listen
  ssh_listen="$(lsof -nP -iTCP:22 -sTCP:LISTEN 2>/dev/null | awk 'NR>1 {print $1}' | sort -u | join_lines)"
  if [[ -n "$ssh_listen" ]]; then
    row "Remote Login (SSH)" "Listening on port 22 (${ssh_listen})"
  else
    row "Remote Login (SSH)" "Not listening on port 22"
  fi

  local lock_raw lock_status
  if have sysadminctl; then
    lock_raw="$(sysadminctl -screenLock status 2>&1)"
    lock_status="$(printf '%s\n' "$lock_raw" | sed -nE 's/^.*screenLock (.*)$/\1/p' | head -1)"
    [[ -n "$lock_status" ]] || lock_status="Unknown"
  else
    lock_status="Unknown"
  fi
  row "Screen Lock" "$lock_status"

  local auto_dl auto_inst config_data critical auto_summary
  auto_dl="$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload 2>/dev/null)"
  auto_inst="$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates 2>/dev/null)"
  config_data="$(defaults read /Library/Preferences/com.apple.SoftwareUpdate ConfigDataInstall 2>/dev/null)"
  critical="$(defaults read /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall 2>/dev/null)"
  auto_summary=""
  [[ "$auto_dl" == 1 ]] && auto_summary+="download On"
  [[ "$auto_inst" == 1 ]] && auto_summary+="${auto_summary:+, }install macOS On"
  [[ "$config_data" == 1 ]] && auto_summary+="${auto_summary:+, }config data On"
  [[ "$critical" == 1 ]] && auto_summary+="${auto_summary:+, }critical On"
  [[ -n "$auto_summary" ]] || auto_summary="Off / unknown"
  row "Automatic Updates" "$auto_summary"

  SIP_STATUS="$sip"
  FILEVAULT_STATUS="$fv"
  GATEKEEPER_STATUS="$gk"
  FIREWALL_STATUS="$fw"
}

# ---------------------------------------------------------------------------
# Section: Stability & Logs
# ---------------------------------------------------------------------------
collect_stability() {
  section "Stability & Logs"

  local up load swap memfree
  up="$(uptime 2>/dev/null)"
  load="$(printf '%s' "$up" | sed -nE 's/^.*load averages?: //p')"
  row "Uptime" "$(printf '%s' "$up" | sed -nE 's/^.*up (.*), [0-9]+ users?.*$/up \1/p')"
  row "Load Averages" "${load:-N/A}"
  swap="$(sysctl -n vm.swapusage 2>/dev/null)"
  row "Swap Usage" "$swap"
  memfree="$(memory_pressure -Q 2>/dev/null | sed -nE 's/^System-wide memory free percentage: //p')"
  row "Memory Free" "$memfree"

  local panic_files panic_count latest_panic
  panic_files="$(find "$RUN_HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports -maxdepth 1 -type f \( -name '*.panic' -o -name 'panic-full*' -o -name '*.panic.ips' -o -name '*Kernel*panic*' \) -mtime -30 2>/dev/null)"
  panic_count=0
  [[ -n "$panic_files" ]] && panic_count="$(printf '%s\n' "$panic_files" | count_lines)"
  latest_panic="None in last 30 days"
  if (( panic_count > 0 )); then
    latest_panic="$(printf '%s\n' "$panic_files" | while IFS= read -r f; do
        [[ -f "$f" ]] && printf '%s|%s\n' "$(stat -f '%m' "$f" 2>/dev/null)" "$(stat -f '%Sm' -t '%Y-%m-%d %H:%M' "$f" 2>/dev/null)"
      done | sort -rn | head -1 | cut -d'|' -f2)"
    [[ -n "$latest_panic" ]] || latest_panic="Unknown date"
  fi

  local crash_count
  crash_count="$(find "$RUN_HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports -maxdepth 1 -type f \( -name '*.ips' -o -name '*.diag' \) -mtime -30 2>/dev/null | count_lines)"

  row "Kernel Panics (30d)" "$panic_count"
  row "Latest Kernel Panic" "$latest_panic"
  row "Diagnostic Reports (30d)" "$crash_count"

  local pmset_log wake_failures shutdowns
  pmset_log="$(pmset -g log 2>/dev/null)"
  wake_failures="$(printf '%s\n' "$pmset_log" | grep -Eic 'Wake Failure|Sleep Wake failure' 2>/dev/null)"
  [[ "$wake_failures" == <-> ]] || wake_failures=0
  row "Sleep/Wake Failures (log)" "$wake_failures"
  shutdowns="$(printf '%s\n' "$pmset_log" | grep -i 'shutdown cause' | tail -3 | sed -E 's/[[:space:]]+/ /g' | join_lines)"
  row "Recent Shutdown Causes" "${shutdowns:-None recorded}"

  local therm
  therm="$(pmset -g therm 2>/dev/null | grep -iE 'warning|CPU_Speed_Limit|Note:' | head -3 | sed -E 's/[[:space:]]+/ /g' | join_lines)"
  row "Thermal Warnings" "${therm:-None recorded}"

  if (( EUID == 0 )) && have powermetrics; then
    local pm_out cpu_t gpu_t fan
    pm_out="$(powermetrics --samplers smc -n 1 -i 200 2>/dev/null)"
    cpu_t="$(printf '%s\n' "$pm_out" | sed -nE 's/^CPU die temperature: (.*)$/\1/p' | head -1)"
    gpu_t="$(printf '%s\n' "$pm_out" | sed -nE 's/^GPU die temperature: (.*)$/\1/p' | head -1)"
    fan="$(printf '%s\n' "$pm_out" | sed -nE 's/^Fan: (.*)$/\1/p' | head -1)"
    [[ -n "$cpu_t" ]] && row "CPU Die Temperature" "$cpu_t"
    [[ -n "$gpu_t" ]] && row "GPU Die Temperature" "$gpu_t"
    [[ -n "$fan" ]] && row "Fan Speed" "$fan"
  else
    note "For live SoC die temperatures and fan speed, run: sudo mw --no-benchmark"
  fi

  PANIC_COUNT_30D="$panic_count"
  CRASH_COUNT_30D="$crash_count"
  WAKE_FAILURES="$wake_failures"
}

# ---------------------------------------------------------------------------
# Section: Display & Hardware
# ---------------------------------------------------------------------------
collect_hardware() {
  section "Display & Hardware"

  # Displays (awk parses the "Displays:" block of SPDisplaysDataType)
  local displays_raw line dname dval idx
  displays_raw="$(printf '%s\n' "$SP_DISPLAY" | awk '
    function emit() {
      if (name == "") return
      desc = ""
      if (dtype != "") desc = dtype
      if (res != "") desc = desc (desc != "" ? ", " : "") res
      if (ismo == "Yes") desc = desc (desc != "" ? ", " : "") "Main"
      if (conn != "") desc = desc (desc != "" ? ", " : "") conn
      if (mirror == "On") desc = desc (desc != "" ? ", " : "") "Mirroring"
      print name "|" desc
    }
    /^        [^ ].*:$/ {
      line = $0
      sub(/^ +/, "", line)
      sub(/:$/, "", line)
      if (line == "Displays") next
      emit()
      name = line; dtype = ""; res = ""; ismo = ""; conn = ""; mirror = ""
      next
    }
    name != "" && /^          / {
      line = $0
      sub(/^ +/, "", line)
      if (line ~ /^Display Type: /) { sub(/^Display Type: /, "", line); dtype = line }
      else if (line ~ /^Resolution: /) { sub(/^Resolution: /, "", line); res = line }
      else if (line ~ /^Main Display: /) { sub(/^Main Display: /, "", line); ismo = line }
      else if (line ~ /^Connection Type: /) { sub(/^Connection Type: /, "", line); conn = line }
      else if (line ~ /^Mirror: /) { sub(/^Mirror: /, "", line); mirror = line }
    }
    END { emit() }
  ')"
  if [[ -n "$displays_raw" ]]; then
    idx=1
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      dname="${line%%|*}"
      dval="${line#*|}"
      [[ -n "$dval" ]] || dval="Detected"
      row "Display ${idx}" "${dname}: ${dval}"
      (( idx++ ))
    done < <(printf '%s\n' "$displays_raw")
  else
    row "Display" "N/A"
  fi

  # Wi-Fi
  local wifi_card wifi_phy wifi_mac wifi_status wifi_channel wifi_phy_mode
  wifi_card="$(kv_get "$SP_WIFI" "Card Type")"
  wifi_phy="$(kv_get "$SP_WIFI" "Supported PHY Modes")"
  wifi_mac="$(kv_get "$SP_WIFI" "MAC Address")"
  wifi_status="$(kv_get "$SP_WIFI" "Status")"
  wifi_channel="$(kv_get "$SP_WIFI" "Channel")"
  wifi_phy_mode="$(kv_get "$SP_WIFI" "PHY Mode")"
  add_term "$wifi_mac"
  row "Wi-Fi Card" "$wifi_card"
  row "Wi-Fi Supported Modes" "$wifi_phy"
  row "Wi-Fi Status" "${wifi_status:-N/A}${wifi_phy_mode:+ (${wifi_phy_mode}${wifi_channel:+, channel ${wifi_channel}})}"
  row "Wi-Fi MAC Address" "$wifi_mac"

  # Bluetooth
  local bt_state bt_chip bt_addr
  bt_state="$(kv_get "$SP_BT" "State")"
  bt_chip="$(kv_get "$SP_BT" "Chipset")"
  bt_addr="$(kv_get "$SP_BT" "Address")"
  add_term "$bt_addr"
  row "Bluetooth" "State: ${bt_state:-N/A}, Chipset: ${bt_chip:-N/A}, Address: ${bt_addr:-N/A}"

  # Audio (built-in devices by name, external counted only)
  local audio_raw builtin_audio ext_audio aname atrans arole
  audio_raw="$(printf '%s\n' "$SP_AUDIO" | awk '
    /^        [^ ].*:$/ {
      line = $0
      sub(/^ +/, "", line)
      sub(/:$/, "", line)
      if (line == "Devices") next
      if (cur != "") print cur "|" trans "|" role
      cur = line; trans = ""; role = ""
      next
    }
    cur != "" && /^          / {
      line = $0
      sub(/^ +/, "", line)
      if (line ~ /^Transport: /) { sub(/^Transport: /, "", line); trans = line }
      if (line ~ /^Default Output Device: Yes/) role = role (role != "" ? "+" : "") "output"
      if (line ~ /^Default Input Device: Yes/) role = role (role != "" ? "+" : "") "input"
    }
    END { if (cur != "") print cur "|" trans "|" role }
  ')"
  builtin_audio=""
  ext_audio=0
  while IFS='|' read -r aname atrans arole; do
    [[ -n "$aname" ]] || continue
    if [[ "$atrans" == "Built-in" ]]; then
      builtin_audio+="${builtin_audio:+, }${aname}${arole:+ (${arole})}"
    else
      (( ext_audio++ ))
    fi
  done <<< "$audio_raw"
  row "Built-in Audio" "${builtin_audio:-N/A}"
  row "External Audio Devices" "${ext_audio} connected"

  # Cameras (model IDs only; unique IDs intentionally not reported)
  local cams_raw cams_summary m
  cams_raw="$(printf '%s\n' "$SP_CAMERA" | awk '
    /^    [^ ].*:$/ {
      line = $0
      sub(/^ +/, "", line)
      sub(/:$/, "", line)
      if (line == "Camera") next
      if (cur != "") print cur
      cur = line
      next
    }
    /^[ ]+Model ID: / {
      line = $0
      sub(/^ +Model ID: /, "", line)
      if (line != "") cur_model = line
    }
    END { if (cur != "") print cur }
  ')"
  cams_summary=""
  while IFS= read -r m; do
    [[ -n "$m" ]] || continue
    cams_summary+="${cams_summary:+, }${m}"
  done <<< "$cams_raw"
  row "Cameras" "${cams_summary:-N/A}"

  # Thunderbolt/USB4 buses and connected devices
  local tb_summary tb_devices
  tb_summary="$(printf '%s\n' "$SP_TB" | grep -c 'Thunderbolt/USB4 Bus' 2>/dev/null)"
  [[ "$tb_summary" == <-> ]] || tb_summary=0
  tb_devices="$(printf '%s\n' "$SP_TB" | sed -nE 's/^ *Device Name: //p' | grep -vx "$(kv_get "$SP_HW" "Model Name")" | sort -u | join_lines)"
  row "Thunderbolt/USB4 Buses" "${tb_summary} bus(es); devices: ${tb_devices:-none}"
  local usb_raw usb_names
  usb_raw="$(printf '%s\n' "$SP_USB" | sed -nE 's/^        ([^ ].*[^:]):$/\1/p' | grep -vE '^(USB|USB 3|USB 2|Bus)' | sort -u | join_lines)"
  row "USB Devices" "${usb_raw:-None detected}"
}

# ---------------------------------------------------------------------------
# Section: Deep
# ---------------------------------------------------------------------------
collect_deep() {
  section "Deep Check"

  # Installed applications
  local apps_all app_count apps_show
  apps_all="$(ls -1 /Applications 2>/dev/null | grep '\.app$' | sed 's/\.app$//')"
  app_count=0
  [[ -n "$apps_all" ]] && app_count="$(printf '%s\n' "$apps_all" | count_lines)"
  apps_show="$(printf '%s\n' "$apps_all" | head -40 | join_lines)"
  row "Applications (/Applications)" "${app_count} installed${apps_show:+: ${apps_show}}"

  # Launch agents / daemons
  local dir names count listing label
  local -a dir_specs
  dir_specs=(
    "${RUN_HOME}/Library/LaunchAgents|User Launch Agents"
    "/Library/LaunchAgents|Global Launch Agents"
    "/Library/LaunchDaemons|Global Launch Daemons"
  )
  local spec
  for spec in "${dir_specs[@]}"; do
    dir="${spec%%|*}"
    label="${spec#*|}"
    if [[ -d "$dir" ]]; then
      names="$(ls -1 "$dir" 2>/dev/null | grep '\.plist$' | sed 's/\.plist$//' | grep -v '^com\.apple\.' | sort)"
      count=0
      [[ -n "$names" ]] && count="$(printf '%s\n' "$names" | count_lines)"
      listing="$(printf '%s\n' "$names" | head -25 | join_lines)"
      row "$label" "${count} non-Apple${listing:+: ${listing}}"
    else
      row "$label" "Directory not present"
    fi
  done

  # System extensions
  local se_raw se_lines se_count se_show
  if have systemextensionsctl; then
    se_raw="$(systemextensionsctl list 2>/dev/null)"
    se_lines="$(printf '%s\n' "$se_raw" | grep -E '\([0-9]+\.[0-9]+' | sed -E 's/^[\t *]+//; s/[[:space:]]+/ /g' | grep -v '^teamID' | sort -u)"
    se_count=0
    [[ -n "$se_lines" ]] && se_count="$(printf '%s\n' "$se_lines" | count_lines)"
    se_show="$(printf '%s\n' "$se_lines" | head -8 | join_lines)"
    row "System Extensions" "${se_count} entr(ies)${se_show:+: ${se_show}}"
  else
    row "System Extensions" "N/A"
  fi

  # Third-party kernel extensions
  local kexts kext_count kext_show
  if have kmutil; then
    kexts="$(kmutil showloaded 2>/dev/null | sed -nE 's/^.*[[:space:]]([A-Za-z0-9_-]+\.[A-Za-z0-9_.-]+)[[:space:]]+\([^)]*\).*$/\1/p' | grep -v '^com\.apple\.' | sort -u)"
    kext_count=0
    [[ -n "$kexts" ]] && kext_count="$(printf '%s\n' "$kexts" | count_lines)"
    kext_show="$(printf '%s\n' "$kexts" | head -15 | join_lines)"
    row "Third-Party Kernel Extensions" "${kext_count} loaded${kext_show:+: ${kext_show}}"
  else
    row "Third-Party Kernel Extensions" "kmutil not available"
  fi

  # Listening TCP ports
  if have lsof; then
    local ports_raw ports_show ports_count
    ports_raw="$(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1 { n=split($9, a, ":"); print $1 ":" a[n] }' | sort -u)"
    ports_count=0
    [[ -n "$ports_raw" ]] && ports_count="$(printf '%s\n' "$ports_raw" | count_lines)"
    ports_show="$(printf '%s\n' "$ports_raw" | head -25 | join_lines)"
    row "Listening TCP Ports" "${ports_count}${ports_show:+: ${ports_show}}"
  else
    row "Listening TCP Ports" "lsof not available"
  fi

  # Network details
  local route_info gateway iface dns_raw dns_list
  route_info="$(route -n get default 2>/dev/null)"
  gateway="$(printf '%s\n' "$route_info" | awk '/gateway:/ {print $2; exit}')"
  iface="$(printf '%s\n' "$route_info" | awk '/interface:/ {print $2; exit}')"
  row "Default Route" "interface ${iface:-N/A}, gateway ${gateway:-N/A}"
  dns_raw="$(scutil --dns 2>/dev/null | sed -nE 's/^[[:space:]]*nameserver\[[0-9]+\] : //p' | sort -u)"
  dns_list="$(printf '%s\n' "$dns_raw" | join_lines)"
  row "DNS Servers" "${dns_list:-N/A}"

  # Share points
  if have sharing; then
    local shares
    shares="$(sharing -l 2>/dev/null | awk '
      /^name:/ { line=$0; sub(/^name:[ \t]*/, "", line); name=line }
      /^path:/ { line=$0; sub(/^path:[ \t]*/, "", line); path=line; if (name != "") print name " (" path ")"; name=""; path="" }
    ' | join_lines)"
    row "Share Points" "${shares:-None}"
  else
    row "Share Points" "sharing command not available"
  fi

  # Printers
  local printers pcount printer_list
  printers="$(lpstat -p 2>/dev/null | awk '{print $2}' | sort -u)"
  pcount=0
  [[ -n "$printers" ]] && pcount="$(printf '%s\n' "$printers" | count_lines)"
  printer_list="$(printf '%s\n' "$printers" | head -10 | join_lines)"
  row "Printers" "${pcount}${printer_list:+: ${printer_list}}"

  # VPN services
  local vpn_raw vpn_list
  vpn_raw="$(scutil --nc list 2>/dev/null | sed -E 's/^[[:space:]]+//; s/[[:space:]]+/ /g')"
  vpn_list="$(printf '%s\n' "$vpn_raw" | grep -v '^Available network' | join_lines)"
  row "VPN Services" "${vpn_list:-None}"

  # Live load snapshot (top 5 by CPU, process name without arguments)
  local top_procs="" tline tcpu tmem tcmd tbase
  while IFS= read -r tline; do
    [[ -n "$tline" ]] || continue
    tcpu="$(printf '%s' "$tline" | awk '{print $1}')"
    tmem="$(printf '%s' "$tline" | awk '{print $2}')"
    tcmd="$(printf '%s' "$tline" | sed -E 's/^[[:space:]]*[0-9.]+[[:space:]]+[0-9.]+[[:space:]]+//')"
    tbase="${tcmd##*/}"
    top_procs+="${top_procs:+; }${tbase} (${tcpu}% CPU, ${tmem}% MEM)"
  done < <(ps -Ao pcpu,pmem,comm -r 2>/dev/null | sed '1d' | head -5)
  row "Top Processes (CPU)" "${top_procs:-N/A}"
}

# ---------------------------------------------------------------------------
# Summary / scorecard
# ---------------------------------------------------------------------------
add_finding() {
  local level="$1" text="$2"
  SUMMARY_FINDINGS+=("[${level}] ${text}")
  if [[ "$level" == "ISSUE" ]]; then
    (( SUMMARY_ISSUES++ ))
  elif [[ "$level" == "WARN" ]]; then
    (( SUMMARY_WARNINGS++ ))
  fi
}

build_summary() {
  # Battery
  if [[ "${BAT_CONDITION:-}" == "Normal" ]]; then
    :
  elif [[ -n "${BAT_CONDITION:-}" ]]; then
    add_finding "ISSUE" "Battery condition is '${BAT_CONDITION}' (not Normal)"
  fi
  if [[ "${BAT_WEAR_NUM:-}" == <->* ]]; then
    local wear_i
    wear_i="${BAT_WEAR_NUM%%.*}"
    if (( wear_i >= 35 )); then
      add_finding "ISSUE" "Battery wear is ${BAT_WEAR_NUM}% (>= 35%)"
    elif (( wear_i >= 20 )); then
      add_finding "WARN" "Battery wear is ${BAT_WEAR_NUM}% (>= 20%)"
    fi
  fi

  # Storage
  if [[ "${SMART_OK:-0}" == "0" ]]; then
    add_finding "ISSUE" "Storage SMART health not confirmed (status: ${STORAGE_SMART_STATUS:-Unknown})"
  fi
  if [[ "${SMART_MEDIA_ERRORS:-}" == <-> ]] && (( SMART_MEDIA_ERRORS > 0 )); then
    add_finding "ISSUE" "NVMe media/data integrity errors: ${SMART_MEDIA_ERRORS}"
  fi
  if [[ "${SMART_USED_NUM:-}" == <-> ]] && (( SMART_USED_NUM >= 80 )); then
    add_finding "WARN" "NVMe percentage used is ${SMART_USED}"
  fi

  # Security posture
  case "${SIP_STATUS:-}" in
    *enabled*|*Enabled*) ;;
    *) add_finding "ISSUE" "System Integrity Protection is not enabled (${SIP_STATUS:-unknown})" ;;
  esac
  case "${FILEVAULT_STATUS:-}" in
    On) ;;
    *) add_finding "WARN" "FileVault is not On (${FILEVAULT_STATUS:-unknown})" ;;
  esac
  case "${GATEKEEPER_STATUS:-}" in
    Enabled) ;;
    *) add_finding "WARN" "Gatekeeper is not Enabled (${GATEKEEPER_STATUS:-unknown})" ;;
  esac
  case "${FIREWALL_STATUS:-}" in
    Enabled) ;;
    *) add_finding "WARN" "Application Firewall is not Enabled (${FIREWALL_STATUS:-unknown})" ;;
  esac

  # Ownership / locks
  case "${MDM_ENROLLED:-}" in
    No|no) ;;
    *) add_finding "WARN" "MDM enrollment: ${MDM_ENROLLED:-unknown} (device may be managed)" ;;
  esac
  case "${DEP_ENROLLED:-}" in
    No|no) ;;
    *) add_finding "WARN" "DEP enrollment: ${DEP_ENROLLED:-unknown}" ;;
  esac
  if [[ "${ACTIVATION_LOCK:-}" == "Enabled" ]]; then
    add_finding "INFO" "Activation Lock is Enabled (must be cleared by owner before resale or erase)"
  fi

  # Stability
  if [[ "${PANIC_COUNT_30D:-0}" =~ ^[0-9]+$ ]] && (( PANIC_COUNT_30D > 0 )); then
    add_finding "WARN" "Kernel panics in last 30 days: ${PANIC_COUNT_30D}"
  fi
  if [[ "${WAKE_FAILURES:-0}" =~ ^[0-9]+$ ]] && (( WAKE_FAILURES > 5 )); then
    add_finding "WARN" "Sleep/wake failures in power log: ${WAKE_FAILURES}"
  fi

  local verdict
  if (( SUMMARY_ISSUES > 0 )); then
    verdict="ATTENTION NEEDED"
  elif (( SUMMARY_WARNINGS > 0 )); then
    verdict="REVIEW"
  else
    verdict="LOOKS HEALTHY"
  fi
  VERDICT="$verdict"

  section "Summary"
  row "Overall Verdict" "$verdict"
  row "Issues" "${SUMMARY_ISSUES}"
  row "Warnings" "${SUMMARY_WARNINGS}"
  if (( ${#SUMMARY_FINDINGS[@]} == 0 )); then
    row "Findings" "No issues or warnings detected by macwild's checks."
  else
    local f
    for f in "${SUMMARY_FINDINGS[@]}"; do
      row "Finding" "$f"
    done
  fi
  row "Battery" "Condition: ${BAT_CONDITION:-N/A}, Wear: ${BAT_WEAR_NUM:-N/A}%, Cycles: ${BAT_CYCLES:-N/A}"
  local smart_summary="CHECK"
  [[ "${SMART_OK:-0}" == "1" ]] && smart_summary="PASS"
  row "Storage" "SMART: ${smart_summary}${SMART_USED:+, Used: ${SMART_USED}}, Media Errors: ${SMART_MEDIA_ERRORS:-N/A}"
  if [[ -n "${BENCH_READ_MBS:-}" || -n "${BENCH_WRITE_MBS:-}" ]]; then
    row "Drive Speed" "Read: ${BENCH_READ_MBS:-N/A} MB/s, Write: ${BENCH_WRITE_MBS:-N/A} MB/s"
  fi
  note "This is a read-only health and configuration snapshot, not a stress test or a guarantee. Always verify ownership/locks and coverage independently."
}

# ---------------------------------------------------------------------------
# Redaction
# ---------------------------------------------------------------------------
redact_line() {
  local s="$1" t
  for t in "${REDACT_TERMS[@]}"; do
    [[ -n "$t" ]] || continue
    s="${s//"$t"/[REDACTED]}"
  done
  # Regex pass: UUIDs, MAC addresses, IPv4 addresses
  s="$(printf '%s' "$s" | perl -0777 -pe '
    s/\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b/[REDACTED-UUID]/g;
    s/\b(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b/[REDACTED-MAC]/g;
    s/\b(?:\d{1,3}\.){3}\d{1,3}\b/[REDACTED-IP]/g;
  ' 2>/dev/null)"
  print -r -- "$s"
}

apply_redaction() {
  (( REDACT )) || return 0
  local i
  for (( i = 1; i <= ${#REC_VALUE[@]}; i++ )); do
    REC_VALUE[$i]="$(redact_line "${REC_VALUE[$i]}")"
  done
}

# ---------------------------------------------------------------------------
# Rendering: text
# ---------------------------------------------------------------------------
_build_text() {
  local color="$1"
  local reset="" bold="" cyan="" yellow="" red="" dim=""
  if (( color )); then
    reset=$'\e[0m'
    bold=$'\e[1m'
    cyan=$'\e[1;36m'
    yellow=$'\e[1;33m'
    red=$'\e[1;31m'
    dim=$'\e[2m'
  fi

  local bar="================================================================================"
  local thin="--------------------------------------------------------------------------------"
  local mode="Full audit"
  (( DEEP )) && mode+=" + Deep"
  (( REDACT )) && mode+=" + Redacted"
  (( BENCH )) || mode+=" (no benchmark)"

  printf '%s\n' "${cyan}${bar}${reset}"
  printf '%s\n' "${bold} ${APP_NAME} v${VERSION} - Apple Silicon MacBook audit${reset}"
  printf '%s\n' " Generated: ${GEN_HUMAN}"
  printf '%s\n' " Mode: ${mode}"
  printf '%s\n' "${cyan}${bar}${reset}"

  local sec i width label value padded kind
  for sec in "${SECTION_ORDER[@]}"; do
    printf '\n%s\n' "${cyan}[${sec}]${reset}"
    printf '%s\n' "${dim}${thin}${reset}"

    width=0
    for (( i = 1; i <= ${#REC_SEC[@]}; i++ )); do
      if [[ "${REC_SEC[$i]}" == "$sec" && "${REC_KIND[$i]}" == "row" ]]; then
        if (( ${#REC_LABEL[$i]} > width )); then
          width=${#REC_LABEL[$i]}
        fi
      fi
    done
    (( width > 32 )) && width=32
    (( width < 1 )) && width=1

    for (( i = 1; i <= ${#REC_SEC[@]}; i++ )); do
      [[ "${REC_SEC[$i]}" == "$sec" ]] || continue
      kind="${REC_KIND[$i]}"
      label="${REC_LABEL[$i]}"
      value="${REC_VALUE[$i]}"
      case "$kind" in
        row)
          padded="$(printf '%-*s' "$width" "$label")"
          local vcolor=""
          if [[ "$sec" == "Summary" && "$label" == "Overall Verdict" ]]; then
            if (( color )); then
              case "$value" in
                "LOOKS HEALTHY"*) vcolor=$'\e[1;32m' ;;
                "REVIEW"*) vcolor="${yellow}" ;;
                "ATTENTION NEEDED"*) vcolor="${red}" ;;
              esac
            fi
          fi
          printf '  %s%s%s : %s%s%s\n' "${bold}" "$padded" "${reset}" "${vcolor}" "$value" "${reset}"
          ;;
        note)
          printf '  %s* %s%s\n' "${dim}" "$value" "${reset}"
          ;;
        sub)
          printf '\n  %s-- %s --%s\n' "${bold}" "$value" "${reset}"
          ;;
        raw)
          printf '  %s\n' "$value"
          ;;
      esac
    done
  done

  printf '\n%s\n' "${dim}Generated by ${APP_NAME} v${VERSION} - read-only audit; no network requests; no telemetry.${reset}"
  printf '%s\n' "${dim}${bar}${reset}"
}

# ---------------------------------------------------------------------------
# Rendering: JSON / CSV / HTML
# ---------------------------------------------------------------------------
json_escape() {
  printf '%s' "$1" | perl -0777 -pe '
    s/\\/\\\\/g;
    s/"/\\"/g;
    s/\r//g;
    s/\t/\\t/g;
    s/\n/\\n/g;
    s/([\x00-\x08\x0b\x0c\x0e-\x1f])/sprintf("\\u%04x", ord($1))/ge;
  '
}

_build_json() {
  local redacted_bool="false"
  (( REDACT )) && redacted_bool="true"

  printf '{\n'
  printf '  "tool": "%s",\n' "$APP_NAME"
  printf '  "version": "%s",\n' "$VERSION"
  printf '  "generated": "%s",\n' "$GEN_ISO"
  printf '  "redacted": %s,\n' "$redacted_bool"
  printf '  "verdict": "%s",\n' "$(json_escape "${VERDICT:-}")"
  printf '  "sections": [\n'

  local sec i first_sec=1 first_rec
  for sec in "${SECTION_ORDER[@]}"; do
    (( first_sec )) || printf ',\n'
    first_sec=0
    printf '    {\n'
    printf '      "title": "%s",\n' "$(json_escape "$sec")"
    printf '      "items": [\n'
    first_rec=1
    for (( i = 1; i <= ${#REC_SEC[@]}; i++ )); do
      [[ "${REC_SEC[$i]}" == "$sec" ]] || continue
      (( first_rec )) || printf ',\n'
      first_rec=0
      printf '        {"kind": "%s", "label": "%s", "value": "%s"}' \
        "$(json_escape "${REC_KIND[$i]}")" \
        "$(json_escape "${REC_LABEL[$i]}")" \
        "$(json_escape "${REC_VALUE[$i]}")"
    done
    printf '\n      ]\n'
    printf '    }'
  done
  printf '\n  ]\n'
  printf '}\n'
}

csv_escape() {
  local s="$1"
  s="${s//\"/\"\"}"
  printf '"%s"' "$s"
}

_build_csv() {
  printf 'section,kind,label,value\n'
  local sec i
  for sec in "${SECTION_ORDER[@]}"; do
    for (( i = 1; i <= ${#REC_SEC[@]}; i++ )); do
      [[ "${REC_SEC[$i]}" == "$sec" ]] || continue
      printf '%s,%s,%s,%s\n' \
        "$(csv_escape "$sec")" \
        "$(csv_escape "${REC_KIND[$i]}")" \
        "$(csv_escape "${REC_LABEL[$i]}")" \
        "$(csv_escape "${REC_VALUE[$i]}")"
    done
  done
}

html_escape() {
  printf '%s' "$1" | perl -0777 -pe '
    s/&/&amp;/g;
    s/</&lt;/g;
    s/>/&gt;/g;
    s/"/&quot;/g;
  '
}

_build_html() {
  local mode="Full audit"
  (( DEEP )) && mode+=" + Deep"
  (( REDACT )) && mode+=" + Redacted"
  (( BENCH )) || mode+=" (no benchmark)"

  cat <<EOF
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${APP_NAME} report - $(html_escape "${GEN_HUMAN}")</title>
<style>
  :root { color-scheme: light dark; }
  body { font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", Arial, sans-serif; margin: 0; padding: 24px; line-height: 1.45; }
  .wrap { max-width: 1040px; margin: 0 auto; }
  header { border-bottom: 2px solid #8884; padding-bottom: 12px; margin-bottom: 20px; }
  h1 { margin: 0 0 6px; font-size: 1.5rem; }
  .meta { font-size: 0.9rem; opacity: 0.75; }
  .verdict { display: inline-block; margin-top: 10px; padding: 4px 10px; border-radius: 999px; font-weight: 600; font-size: 0.85rem; border: 1px solid #8886; }
  section { margin: 22px 0; }
  h2 { font-size: 1.1rem; margin: 0 0 8px; border-left: 4px solid #2f81f7; padding-left: 8px; }
  table { width: 100%; border-collapse: collapse; font-size: 0.9rem; }
  td { padding: 5px 8px; border-bottom: 1px solid #8883; vertical-align: top; }
  td.label { width: 32%; font-weight: 600; white-space: normal; }
  td.value { word-break: break-word; }
  tr.note td { font-style: italic; opacity: 0.8; }
  tr.sub td { font-weight: 700; padding-top: 12px; border-bottom: none; }
  tr.raw td { opacity: 0.85; }
  footer { margin-top: 28px; padding-top: 10px; border-top: 1px solid #8884; font-size: 0.8rem; opacity: 0.7; }
</style>
</head>
<body>
<div class="wrap">
<header>
  <h1>${APP_NAME} v${VERSION} - Apple Silicon MacBook audit</h1>
  <div class="meta">Generated: $(html_escape "${GEN_HUMAN}") &middot; Mode: $(html_escape "$mode")</div>
  <div class="verdict">Verdict: $(html_escape "${VERDICT:-N/A}")</div>
</header>
EOF

  local sec i kind label value
  for sec in "${SECTION_ORDER[@]}"; do
    printf '<section>\n<h2>%s</h2>\n<table>\n' "$(html_escape "$sec")"
    for (( i = 1; i <= ${#REC_SEC[@]}; i++ )); do
      [[ "${REC_SEC[$i]}" == "$sec" ]] || continue
      kind="${REC_KIND[$i]}"
      label="${REC_LABEL[$i]}"
      value="${REC_VALUE[$i]}"
      case "$kind" in
        row)
          printf '<tr><td class="label">%s</td><td class="value">%s</td></tr>\n' \
            "$(html_escape "$label")" "$(html_escape "$value")"
          ;;
        note)
          printf '<tr class="note"><td colspan="2">* %s</td></tr>\n' "$(html_escape "$value")"
          ;;
        sub)
          printf '<tr class="sub"><td colspan="2">-- %s --</td></tr>\n' "$(html_escape "$value")"
          ;;
        raw)
          printf '<tr class="raw"><td colspan="2">%s</td></tr>\n' "$(html_escape "$value")"
          ;;
      esac
    done
    printf '</table>\n</section>\n'
  done

  cat <<EOF
<footer>Generated by ${APP_NAME} v${VERSION} - read-only audit; no network requests; no telemetry.</footer>
</div>
</body>
</html>
EOF
}

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------
write_outputs() {
  [[ -n "$OUTDIR" ]] || return 0

  if ! mkdir -p -- "$OUTDIR" 2>/dev/null; then
    die "could not create output directory: $OUTDIR"
  fi

  local device_tag="REDACTED"
  if (( ! REDACT )); then
    local raw_name
    raw_name="$(hostname -s 2>/dev/null)"
    [[ -n "$raw_name" ]] || raw_name="$(hostname 2>/dev/null)"
    [[ -n "$raw_name" ]] || raw_name="device"
    device_tag="$(sanitize_device_tag "$raw_name")"
  fi
  local base="${OUTDIR%/}/${device_tag}_${STAMP}"
  local log_file="${base}.log"
  local json_file="${base}.json"
  local csv_file="${base}.csv"
  local html_file="${base}.html"

  _build_text 0 > "$log_file" || die "failed writing $log_file"
  _build_json > "$json_file" || die "failed writing $json_file"
  _build_csv > "$csv_file" || die "failed writing $csv_file"
  _build_html > "$html_file" || die "failed writing $html_file"

  print ""
  print -r -- "Reports written:"
  print -r -- "  $log_file"
  print -r -- "  $json_file"
  print -r -- "  $csv_file"
  print -r -- "  $html_file"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
main() {
  parse_args "$@"
  preflight
  collect_profiler_data
  init_redaction_terms

  collect_identity
  collect_battery
  collect_storage
  collect_benchmark
  collect_ownership
  collect_security
  collect_stability
  collect_hardware
  if (( DEEP )); then
    collect_deep
  fi
  build_summary

  apply_redaction

  _build_text "$COLOR_ON"
  write_outputs

  # Exit 0 for healthy/review, 3 when issues found (matches gowild-style
  # explicit reporting; callers can inspect $?).
  if (( SUMMARY_ISSUES > 0 )); then
    exit 3
  fi
  exit 0
}

main "$@"
