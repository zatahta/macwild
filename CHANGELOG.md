# Changelog

All notable changes to macwild are documented here.

## [1.2.1] - 2026-12-19

### Fixed
- `powermetrics` now uses the supported `thermal` sampler on Apple Silicon (instead of invalid `smc`) and reports thermal pressure / available sensor readings.
- `SPUSBHostDataType` fallback on macOS 27 (where `SPUSBDataType` is removed) and updated USB device parsing.
- Storage size probe temp path is created with `mktemp` and propagated to cleanup correctly; probe/free-space guard runs before probing; probe writes verify byte size.
- Benchmarks verify `dd` exit status and complete file size before reporting speeds; partial/failing writes show failure instead of bogus speeds.
- Benchmark-mode `--redact` now collects profiler data first so Computer Name is masked; share point names and `$RUN_HOME` are registered for redaction; `::ffff:` IPv4-mapped addresses are masked; `--redact` skips both IPv4/IPv6 in version/model fields, uses word-bounded term replacement, and preserves generic/reserved names.
- Embedded CPU benchmark helper removes the `g_sink` data race and checks `pthread_create` results before joining.
- `csrutil` status preserves custom-configuration details and the SIP finding requires fully enabled; `SMART` media-error/percentage-used values are normalized before integer checks (commas/spaces); XProtect version reads `XProtect.bundle` (signature DB) and reports Remediator separately.
- SSH listener check adds a launchctl fallback when non-root `lsof` cannot see root-owned listeners; `dscl` home path preserves spaces; DiagnosticReports includes `Retired/`.
- AC charger connected/charging/wattage values are parsed from the AC Charger block; brew memtester failures show the error line instead of silent skip.
- CSV exports neutralize spreadsheet formula prefixes; `.github` offline check strips comments properly.

### Security / installers
- `install.sh` requires HTTPS, downloads via `mktemp` paths, verifies `SHA256SUMS`, cleans temp files via trap, and resolves relative `XDG_DATA_HOME` safely.

## [1.2.0] - 2026-12-18

### Added
- `install.sh`: installs a short `mw` command (symlink to `macwild.zsh`) into a writable directory on `PATH` so the audit can be started with just `mw` from any terminal.
- One-line remote install: `install.sh` can be piped from GitHub (`curl -fsSL https://raw.githubusercontent.com/zatahta/macwild/main/install.sh | zsh`) and downloads `macwild.zsh` into `~/.local/share/macwild` automatically; no manual repo download needed. Script remains dependency-free at runtime (built-in macOS tools; embedded C benchmark helper).
- `--no-prompt` to suppress the optional interactive memtester Homebrew install prompt.

### Changed
- Storage benchmark size is now automatic by detected storage type: HDD 256 MiB (under 500 MB), eMMC 1024 MiB (1 GiB), UFS 3072 MiB (3 GiB), NVMe 5120 MiB (5 GiB). Other/unknown storage runs a 64 MiB write probe and scales the file size by probe speed. `--storage-size` remains an optional manual override.
- Added drive detail reporting in Storage and Storage Speed Test sections: drive type, model, serial, NAND maker (when exposed), controller, vendor and firmware; storage serial joins `--redact` masking.
- README quick start condensed to the short `mw` workflow.
- Report files from `--output DIR` are now named `<DeviceName>_YYYYMMDD-HHMMSS.{log,json,html,csv}` (the Mac's hostname, sanitized for filenames) instead of `macwild-YYYYMMDD-HHMMSS.*`. Under `--redact` the device tag is `REDACTED`.

### Fixed
- `--storage-size 2G` now multiplies by 1024 (was treated as 2 MiB and rejected); values above 16384 MiB are rejected after conversion.
- `--redact` now replaces terms longest-first (fixes partial `/Users/[REDACTED]` paths), skips generic factory names such as `MacBook Air`/`user`/`admin`, redacts IPv6 addresses, validates IPv4 octets, and leaves 4-part version/firmware/model strings intact.
- Cameras report `Model ID` values only (e.g. `iPhone17,2`) instead of display names that could contain a person's name; `FaceTime HD Camera` etc. still work.
- `AC Charger Wattage` now reads `Wattage (W)` from `SPPowerDataType`; removed dead `SPNVMeDataType` `Model Number` lookup.
- `Thermal Warnings` filters out stock "No warning level has been recorded" notes and reports real `CPU_Speed_Limit` throttling instead of truncating at three note lines.
- Removed duplicate `SSD Model`/`SSD Firmware`/`SSD Serial` rows from Storage (kept in the drive detail block); added missing `Drive Firmware` to Storage Speed Test.
- CPU stress helper computes overall throughput from actual elapsed phase time, and `CPU_SCORE_CAP` now matches gowild's 60 Gops/s scale.
- Optional memtester prompt is skipped under `sudo`, in non-interactive runs, and with `--no-prompt`; `--help`/README clarify the optional Homebrew install exception.
- `install.sh` piped from GitHub only reuses a local `macwild.zsh` when invoked as a real `install.sh` script.
- Added `.gitattributes` (LF line endings), ignored new device-named report files, and expanded CI to parse/check `install.sh` and run a benchmark smoke test.

## [1.1.0] - 2026-12-16

### Added
- Test-only benchmark modes: `--storage-test` (2 GiB temp file, direct-I/O write/read, default `--storage-size 2G`), `--ram-test` (copy-bandwidth benchmark, integrity pattern test, memory pressure/swap, optional memtester if already installed or permission granted), `--stress-test` (`--stress-seconds` default 30, all-core CPU stress with early/late throughput stability) and `--benchmark` (all three tests).
- Shared score scale (Excellent/Very Good/Good/Average/Below Average/Bad), component scores and overall device score; calibrated reference scores: MacBook Air M2 = 57 (Good), Samsung Galaxy S20 5G (Android 16) = 42 (Average).
- GPU stress test intentionally skipped (no app/root install required); shown as Skipped in reports.
- README quick-start benchmark lines, options, score scale and extra hardware-condition suggestions.

## [1.0.0] - 2026-12-15

### Added
- Initial release: single-file zsh audit for Apple Silicon MacBooks, read-only by design.
- Sections: Identity, Battery, Storage (+ optional smartctl NVMe SMART), Drive Benchmark, Ownership & Locks, Security, Stability & Logs, Display & Hardware, Deep Check (`--deep`) and Summary scorecard.
- `--redact` identifier masking applied retroactively to terminal and all exported outputs (serials, UUID/UDID, hostname/user/home path, battery/SSD serials, Wi-Fi/Bluetooth MACs, IPv4, UUIDs, share paths, personal camera/audio names).
- `--output DIR` writes `.log`, `.json`, `.html` and `.csv` reports.
- `--no-benchmark` and `--bench-size MB` for the direct-I/O temporary-file drive benchmark with cleanup trap.
- Optional root extras: `bputil` Secure Boot details and `powermetrics` die temperatures/fan via `sudo`.
- Exit codes: `0` clean/warnings, `3` issues found, `1` setup/argument errors.
- Rejects unsupported platforms (non-macOS or Intel) with a clear message.
- README, MIT license, .gitignore and CI workflow.
