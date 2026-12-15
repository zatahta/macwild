# macwild

**macwild** is a read-only macOS audit, hardware inventory, diagnostics and drive-benchmark tool that runs from a single zsh script — **built to check new, used and refurbished Apple Silicon MacBooks** before you buy, sell or deploy them.

Run `./macwild.zsh` on an Apple Silicon MacBook and get a complete, cleanly formatted report: chip and model details, battery wear and cycles, SSD/NVMe health, drive speed test, ownership locks (Activation Lock, Find My, MDM/DEP), security posture, stability history, displays and connectivity. No installs, no dependencies, no agents, no telemetry sent anywhere.

## Built for new, used and refurbished MacBooks

Whether you are buying a second-hand MacBook Air, reselling a refurbished MacBook Pro, or validating a batch of new stock, macwild gives you the evidence a quick "About This Mac" screen never shows:

- **Battery honesty** — cycle count, Apple maximum capacity, design vs full-charge raw capacity, computed wear percentage and condition, so a "like new" MacBook with a worn battery is obvious.
- **Storage truth** — SSD model, firmware, serial (redactable), TRIM, SMART status, and via `smartctl` (optional): NVMe temperature, percentage used, data units read/written, power-on hours, unsafe shutdowns and media errors, plus a direct-I/O sequential read/write speed test (no page-cache illusions).
- **Ownership & locks** — Activation Lock, Find My Mac, DEP enrollment, MDM enrollment and installed configuration profiles. The things that block a used Mac from being erased and set up by a new owner.
- **Security baseline** — System Integrity Protection, Authenticated Root, FileVault, Gatekeeper, application firewall and stealth mode, XProtect version, SSH listener, screen lock and automatic updates.
- **Stability history** — kernel panics and diagnostic reports over the last 30 days with latest panic date, sleep/wake failure count, recent shutdown causes, uptime, load averages, swap and memory pressure.
- **Hardware & connectivity** — display model/resolution/main/connection, Wi-Fi card, modes, status, channel and MAC, Bluetooth state/chipset/address, built-in audio devices, cameras, Thunderbolt/USB4 buses and USB devices.
- **Deep check (`--deep`)** — installed apps, user/global launch agents and daemons, system extensions, third-party kernel extensions, listening TCP ports, default route and DNS, share points, printers, VPN services and a live top-process CPU snapshot.
- **Shareable proof** — `--output DIR` writes `.log`, `.json`, `.html` and `.csv`; add `--redact` to mask serials, UUIDs, hostnames, user names, home paths, IP/MAC addresses and other identifiers before sending a report to a buyer, seller or client.

> Not a stress test and not a benchmark for bragging rights — a fast, repeatable, read-only "is this MacBook healthy, locked, and what is it really?" check.

## Requirements

- **Apple Silicon Mac** (M1/M2/M3/M4 or later). Intel Macs are rejected with a clear message.
- macOS with the system `zsh` (built into macOS; developed and tested on macOS 27.2.1, model `Mac14,2` Apple M2).
- No Homebrew packages required. Uses macOS built-ins: `system_profiler`, `ioreg`, `pmset`, `diskutil`, `sysctl`, `csrutil`, `fdesetup`, `spctl`, `profiles`, `lsof`, `defaults`, and more.
- Optional:
  - `smartctl` (from `smartmontools`) for deeper NVMe SMART details. Without it macwild falls back to `diskutil`/system profiler SMART status and notes what is unavailable.
  - `sudo` for `bputil` Secure Boot details and `powermetrics` live SoC die temperatures/fan speed. Everything else works without root.

## Quick start

```zsh
chmod +x macwild.zsh

./macwild.zsh                          # full audit, interactive terminal report
./macwild.zsh --deep --redact          # plus apps/services/drivers/ports, identifiers masked
./macwild.zsh --output ~/Desktop/mac-report   # writes .log + .json + .html + .csv
./macwild.zsh --no-benchmark           # skip the temporary-file speed test
./macwild.zsh --deep --bench-size 512  # larger benchmark file (16-2048 MiB)
sudo ./macwild.zsh --deep --no-benchmark      # optional root extras (bputil, powermetrics)
```

> When running under `sudo`, macwild still reads the invoking user's profiles, audio and diagnostic data where possible, and `--redact` masks the invoking user's identifiers too.

## Options

| Option | What it does |
|---|---|
| `--deep` | Adds installed apps, launch agents/daemons, system extensions, third-party kexts, listening ports, network route/DNS, shares, printers, VPNs and top processes. |
| `--redact` | Masks serial numbers, hardware UUID/UDID, battery/SSD/Bluetooth/Wi-Fi MAC, computer/host names, user names and home paths, UUIDs, IPv4 addresses, camera/audio device personal names, and more in terminal and all file outputs. |
| `-o DIR`, `--output DIR` | Writes `macwild-YYYYMMDD-HHMMSS.{log,json,html,csv}` into `DIR`. |
| `--no-benchmark` | Skips the temporary-file drive speed test. |
| `--bench-size MB` | Benchmark file size in MiB, 16-2048 (default 256). |
| `--no-color` / `--color` | Disable or force ANSI colors (also honors `NO_COLOR`). |
| `-h`, `--help` | Show help. |
| `-V`, `--version` | Show version. |

## Read-only by design

- No system configuration is changed. No CPU/GPU/RAM stress tests.
- The only writes are:
  1. the temporary benchmark file in `$TMPDIR` (or `/tmp`), removed by a cleanup trap on exit or interrupt;
  2. report files you explicitly request with `--output`.
- **No network requests** are made and no telemetry is sent. Apple warranty/coverage is *not* looked up online — verify the serial at [checkcoverage.apple.com](https://checkcoverage.apple.com/) yourself.
- Camera unique IDs, audio device serials and raw EDID-like identifiers are not included. External audio device names are counted only, not listed.
- `--redact` is intended for reports shared with buyers/sellers/clients. Review the output before sharing anyway; it is a strong masking pass, not a guarantee against every possible identifier in app names or file paths.

## Sections

| Section | Contents |
|---|---|
| Identity | Model name/identifier/number, chip, CPU/GPU cores, P/E core layout, RAM, macOS version/build, kernel, boot mode, uptime, computer name, serial, hardware UUID, provisioning UDID. |
| Battery | Power source, charge, state, time remaining, condition, Apple maximum capacity, computed wear from raw capacities, design/full/nominal capacities, cycles, battery serial, AC charger state. |
| Storage | Boot volume, FS, APFS container, protocol, SMART status, space used, SSD model/capacity/firmware/serial, TRIM, optional smartctl NVMe health fields. |
| Drive Benchmark | Direct-I/O (`oflag=direct` / `iflag=direct`) write and read speed on a temporary file, size configurable. |
| Ownership & Locks | Activation Lock, Find My Mac, DEP, MDM, configuration profiles, resale/coverage reminders. |
| Security | SIP, Authenticated Root, FileVault, Gatekeeper, firewall + stealth mode, Secure Boot/bputil (root), XProtect version, SSH listener, screen lock, automatic updates. |
| Stability & Logs | Uptime/load, swap, memory free, kernel panics (30d) + latest, diagnostic reports (30d), sleep/wake failures, shutdown causes, thermal warnings, optional powermetrics temps/fan as root. |
| Display & Hardware | Displays, Wi-Fi, Bluetooth, built-in/external audio, cameras (model IDs only), Thunderbolt/USB4 buses, USB devices. |
| Deep Check | Only with `--deep`. Apps, launch agents/daemons, system extensions, third-party kexts, listening TCP ports, route/DNS, shares, printers, VPN services, top processes. |
| Summary | Overall verdict (`LOOKS HEALTHY` / `REVIEW` / `ATTENTION NEEDED`), issues, warnings, findings and key metrics. |

### Exit codes

- `0` — no issues detected (warnings may still be present; see Summary).
- `3` — at least one issue detected by macwild's checks.
- `1` — invalid arguments, unsupported platform (non-macOS / Intel), or a fatal setup error.

## Privacy and `--redact`

Without `--redact`, reports contain real identifiers (serials, hardware UUID/UDID, hostname, user names, MAC/IP addresses, share paths, etc.) just like the machine reports them.

With `--redact`, macwild masks:

- platform serial number, hardware UUID, provisioning UDID, model-configuration serials discovered at runtime
- battery serial, SSD serial, Wi-Fi/Bluetooth MAC addresses
- computer name, hostname variants, invoking user name and full name, `/Users/<name>` paths
- UUIDs (including profile/VPN identifiers), IPv4 addresses (gateway, DNS, etc.), MAC addresses
- camera/audio names containing the user's full name, share point names/paths

Names are replaced with `[REDACTED]`, UUIDs with `[REDACTED-UUID]`, MACs with `[REDACTED-MAC]`, IPv4 with `[REDACTED-IP]`. This applies retroactively to every record before rendering the terminal output and all exported files.

## Optional extras

```zsh
brew install smartmontools   # enables deeper NVMe SMART metrics (temperature, % used, TB written, hours)
sudo ./macwild.zsh --deep --no-benchmark   # adds bputil security mode preview and powermetrics die temps/fan
```

## Tested on

- MacBook Air (M2, `Mac14,2`, 8 GB), macOS 27.2.1 (26B131) — full, deep, redacted, JSON/CSV/HTML export runs verified.

## Credits

- `gowild` (Windows counterpart): https://github.com/zatahta/gowild
- License: MIT (see `LICENSE`).
