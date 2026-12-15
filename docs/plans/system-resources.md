# System page (CPU, battery, power, disks, cleanup) — Implementation Plan
Status: Implemented · Date: 2026-12-15 · Type: Feature · Tracking: #127 (tasks #128–#137)
Design: https://claude.ai/artifact/MkUQRkD1DwipQzCugpdB5q

## 1. Summary
"RAM and storage" becomes the **System** page: overview tiles, then tabs (Overview, CPU, Storage,
Cleanup, Power & battery). Desktop (Linux) only and this machine only; hidden on Android through
`Capabilities.hasSystemMonitor`.

## 2. Requirements (from the interview)
- CPU: total and 30 min history, per core, top processes/containers (by app, Docker project or process), temperature, frequency.
- Battery: percent, state, time left, health (full vs design, cycles), title-bar glance, low-battery alert.
- Power: the best available reading, always labelled with its source (battery discharge rate, or CPU package via RAPL).
- Disks: every mounted local disk, low-space alerts per mount, folder-size explorer.
- Cleanup: caches and Trash, developer-tool caches, idle-project build folders, system (root) items, large-file finder.
  Caches are deleted for good; picked files go to the Trash. Weekly auto-clean of the Safe group.
- History in memory only (about 30 minutes). The agent governor can also pause on sustained CPU.

## 3. Sources (Linux)
| What | Where |
|---|---|
| CPU total, per core | `/proc/stat` deltas |
| Processes | `/proc/<pid>/stat`; container id from `/proc/<pid>/cgroup` → compose project via the Docker API |
| Temperature, frequency | `/sys/class/hwmon` (coretemp/k10temp/zenpower), thermal zones; `scaling_cur_freq` |
| Battery | `/sys/class/power_supply/*/uevent` (`energy_*` µWh, or `charge_*` µAh × voltage) |
| Power | battery `power_now` while discharging; else RAPL `energy_uj` deltas (root-only since CVE-2020-8694) |
| Disks | `/proc/self/mounts` + `df -P -B1`; folder sizes with `du -x -B1` at low priority (cancel kills it) |
| Large files | `find -xdev -size +N -atime +D -printf` |
| Trash | `gio trash`, falling back to the freedesktop Trash spec |

## 4. Safety rules for cleanup
- Only paths from the catalog (`core/src/system/cleanup_rules.dart`); each target is resolved (symlinks
  followed) and must stay inside its category root. Protected: `$HOME` itself, `.ssh`, `.gnupg`, keyrings,
  WorkPulse's own data, anything outside `$HOME` except via the helper.
- A symlink inside a cache is removed as a link; its target is never followed.
- App caches skip apps that are running and browser profiles.
- Idle projects: only under `workspaceRoots`, no commit for N days (default 30), and only folders git ignores
  (`node_modules`, `build`, `.dart_tool`, `target`, …).
- Docker: stopped containers, dangling images, build cache. Volumes are never cleaned here.
- System items go through `pkexec /usr/lib/workpulse/wp-system-helper` (polkit `auth_admin`), with a fixed
  sub-command list (`apt-clean`, `autoremove`, `journal-vacuum <MB>`, `snap-prune`, `rapl-readable on|off`),
  batched so one cleanup asks for the password once.

## 5. Settings (Settings › System)
Disk warning (per mount, with an ignore list), battery warning (default 15%), title-bar glance (on),
weekly auto-clean (Sunday 03:00, caught up when missed, skipped on low battery), idle-project age,
journal cap (200 MB), large-file defaults (500 MB, 90 days). Agents: "Pause while the CPU is busy"
(above 90% for a minute).

## 6. Layout
- Core: models `models/system.dart`, `models/cleanup.dart`; parsers in `src/system/` (`cpu`, `power`,
  `storage`, `history`, `cleanup_rules`); ports `SystemDetailsSource`, `DiskScanner`, `DiskCleaner`,
  `PrivilegedHelper`; fakes in `fakes/system_fakes.dart`; alerts in `notify/notification_rules.dart`.
- App adapters: `lib/features/usage/data/` (`system_monitor`, `system_details`, `disk_tools`,
  `auto_clean_scheduler`). UI: `lib/features/usage/presentation/` (`system_page` + one file per tab),
  `lib/core/shell/system_glance.dart`, `lib/features/settings/presentation/system_settings_section.dart`.
- Packaging: `packaging/wp-system-helper`, `packaging/dev.workpulse.system-helper.policy` (installed by `build-deb.sh`).
