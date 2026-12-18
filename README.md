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
  - `sudo` for `bputil` Secure Boot details and `powermetrics` thermal pressure/sensor readings when exposed by the Mac. Everything else works without root.

## Quick start

Fresh Mac with no repo downloaded — one-line install (downloads `macwild.zsh` over HTTPS, verifies it against `SHA256SUMS`, and adds the `mw` command to PATH):

```zsh
curl -fsSL https://raw.githubusercontent.com/zatahta/macwild/main/install.sh | zsh
```

Or from a cloned repo:

```zsh
./install.sh               # one-time: adds the short `mw` command to your PATH
mw                         # full audit
mw --deep                  # deeper check (non-redacted, real identifiers)
mw --deep --redact         # deeper check, identifiers masked
mw --output ~/Desktop/mac-report           # non-redacted reports (.log/.json/.html/.csv)
mw --redact --output ~/Desktop/mac-report  # redacted reports (identifiers masked)
mw --storage-test          # auto-sized storage speed test + score
mw --ram-test              # RAM bandwidth + integrity pattern test + score
mw --stress-test           # 30s all-core CPU stress test + score
mw --benchmark             # storage + RAM + CPU tests + overall device score
```

Or run directly without installing: `git clone https://github.com/zatahta/macwild.git && cd macwild && ./macwild.zsh` (same options).
See **Options** below for `--no-benchmark`, `--bench-size`, colors and optional `sudo` extras.

**Dependencies:** macwild needs no external runtime files — it uses built-in macOS tools and embeds its C benchmark helper source (compiled on demand with the system `clang` when Xcode Command Line Tools are present). Optional tools: `smartctl` / `memtester` (installed via Homebrew only with your permission when interactive; skipped in non-interactive runs, under `sudo`, or with `--no-prompt`) and `sudo` for `bputil`/`powermetrics` extras. Remote `install.sh` requires HTTPS and verifies `macwild.zsh` against `SHA256SUMS` before installing; its temporary files are cleaned by trap.

## Options

| Option | What it does |
|---|---|
| `--deep` | Adds installed apps, launch agents/daemons, system extensions, third-party kexts, listening ports, network route/DNS, shares, printers, VPNs and top processes. |
| `--redact` | Masks serial numbers, hardware UUID/UDID, battery/SSD/Bluetooth/Wi-Fi MAC, computer/host names, user names and home paths, UUIDs, IPv4 addresses, camera/audio device personal names, and more in terminal and all file outputs. |
| `-o DIR`, `--output DIR` | Writes `<DeviceName>_YYYYMMDD-HHMMSS.{log,json,html,csv}` into `DIR` (e.g. `Zobaers-MacBook-Air_20261215-193455.log`; uses `REDACTED` when `--redact` is set). |
| `--storage-test` | Test-only mode: auto-sized temp-file storage speed test (write direct + read direct) with a storage score. |
| `--storage-size SIZE` | Optional storage test size override: e.g. `2G`, `2048M` or `2048` (64-16384 MiB; `G` multiplies by 1024, so `2G` = 2048 MiB). Default is auto by storage type. |
| `--no-prompt` | Never prompt interactively (skips the optional memtester Homebrew install prompt). |
| `--ram-test` | Test-only mode: RAM stats, copy-bandwidth benchmark and pattern/copy integrity check with a RAM score. |
| `--stress-test` | Test-only mode: all-core CPU stress test with early/late throughput comparison and CPU score. |
| `--stress-seconds N` | CPU stress duration in seconds (5-600, default 30). |
| `--benchmark` | Runs storage + RAM + CPU tests and reports an overall device score. |
| `--no-benchmark` | Skips the temporary-file drive speed test. |
| `--bench-size MB` | Benchmark file size in MiB, 16-2048 (default 256). |
| `--no-color` / `--color` | Disable or force ANSI colors (also honors `NO_COLOR`). |
| `-h`, `--help` | Show help. |
| `-V`, `--version` | Show version. |

## Benchmark tests & score scale

Benchmark flags run **only** the requested tests (not the full audit), write a temporary file that is deleted on exit, and can also export reports with `--output`. GPU stress is intentionally **not** included (no app/root install required).

| Score | Rating |
|---|---|
| 85-100 | Excellent |
| 70-84 | Very Good |
| 55-69 | Good |
| 40-54 | Average |
| 25-39 | Below Average |
| 0-24 | Bad |

**Reference scores:** MacBook Air M2 (8 GB, macOS 27.2.1): **57 (Good)** · Samsung Galaxy S20 5G (Android 16): **42 (Average)**. Scores are a relative performance index calibrated against those reference devices; compare devices using the same flags/tool.

### Automatic storage test size & drive details

`--storage-test` (and storage test in `--benchmark`) detects storage type and picks temp-file size automatically: HDD 256 MiB (under 500 MB), eMMC 1024 MiB (1 GiB), UFS 3072 MiB (3 GiB), NVMe 5120 MiB (5 GiB). For any other/unknown type a 64 MiB write probe picks 256/1024/3072/5120 MiB by speed (< 80 / < 250 / < 700 / ≥ 700 MB/s). Temporary test and probe files in `$TMPDIR` (or `/tmp`) are deleted after testing (also on interrupt). Override with `--storage-size`.

Storage output lists drive type, model, serial, NAND maker (when exposed; usually `N/A` on macOS for Apple SSDs), controller, vendor and firmware. On Apple Silicon the internal Apple SSD reports as NVMe with the `Apple SSD Controller`.

Other useful checks to learn more about hardware condition: `mw --deep` (NVMe SMART wear/temp/unsafe shutdowns, battery health, panics, security), `sudo mw --deep --no-benchmark` (thermal pressure/sensor readings via the Apple Silicon `thermal` sampler), and `memtester` for a deeper RAM pattern test (the script offers to install it via Homebrew with your permission when interactive; otherwise it skips only that optional section).

## Read-only by design

- Audit mode changes nothing. Benchmark flags (`--storage-test`, `--ram-test`, `--stress-test`, `--benchmark`) are opt-in tests; they write only a temporary file in `$TMPDIR` (or `/tmp`) deleted by a cleanup trap, and stress the CPU for the chosen duration.
- The only writes are:
  1. the temporary test file in `$TMPDIR` (or `/tmp`), removed by a cleanup trap on exit or interrupt;
  2. report files you explicitly request with `--output`;
  3. if you explicitly approve it at the interactive prompt (never when `--no-prompt`, under `sudo`, or non-interactive), `brew install memtester` for an optional deeper RAM pattern test.
- **No network requests** are made by macwild itself and no telemetry is sent (Homebrew is only contacted if you explicitly approve the optional interactive memtester install prompt; use `--no-prompt` to guarantee no prompt). Apple warranty/coverage is *not* looked up online — verify the serial at [checkcoverage.apple.com](https://checkcoverage.apple.com/) yourself.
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
| Stability & Logs | Uptime/load, swap, memory free, kernel panics (30d) + latest, diagnostic reports (30d, including Retired), sleep/wake failures, shutdown causes, thermal warnings, optional powermetrics thermal pressure/sensor readings as root. |
| Display & Hardware | Displays, Wi-Fi, Bluetooth, built-in/external audio, cameras (model IDs only), Thunderbolt/USB4 buses, USB devices. |
| Deep Check | Only with `--deep`. Apps, launch agents/daemons, system extensions, third-party kexts, listening TCP ports, route/DNS, shares, printers, VPN services, top processes. |
| Summary | Overall verdict (`LOOKS HEALTHY` / `REVIEW` / `ATTENTION NEEDED`), issues, warnings, findings and key metrics. |

### Exit codes

- `0` — no issues detected in audit mode (warnings may still be present; see Summary). Benchmark modes also exit `0`.
- `3` — at least one issue detected by macwild's checks in audit mode.
- `1` — invalid arguments, unsupported platform (non-macOS / Intel), or a fatal setup error.

## Privacy and `--redact`

Without `--redact`, reports contain real identifiers (serials, hardware UUID/UDID, hostname, user names, MAC/IP addresses, share paths, etc.) just like the machine reports them.

With `--redact`, macwild masks:

- platform serial number, hardware UUID, provisioning UDID, model-configuration serials discovered at runtime
- battery serial, SSD serial, Wi-Fi/Bluetooth MAC addresses
- computer name, hostname variants, invoking user name and full name, `/Users/<name>` paths
- UUIDs (including profile/VPN identifiers), IPv4 addresses (gateway, DNS, etc.), MAC addresses
- camera/audio names containing the user's full name, share point names/paths

Names are replaced longest-first with `[REDACTED]` (so paths become `[REDACTED]/Public` rather than partial matches), generic factory names such as `MacBook Air`, `user` or `admin` are never masked, UUIDs with `[REDACTED-UUID]`, MACs with `[REDACTED-MAC]`, and IPv4/IPv6 addresses with `[REDACTED-IP]` (4-part version strings in version/model/firmware fields are left intact). This applies retroactively to every record before rendering the terminal output and all exported files.

## Optional extras

```zsh
brew install smartmontools   # enables deeper NVMe SMART metrics (temperature, % used, TB written, hours)
sudo ./macwild.zsh --deep --no-benchmark   # adds bputil security mode preview and powermetrics thermal pressure/readings
```

## Tested on

- MacBook Air (M2, `Mac14,2`, 8 GB), macOS 27.2.1 (26B131) — full, deep, redacted, JSON/CSV/HTML export runs verified.

## Credits

- `gowild` (Windows counterpart): https://github.com/zatahta/gowild
- License: MIT (see `LICENSE`).
