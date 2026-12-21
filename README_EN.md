# ChrootLinux

[中文](README.md) | [English](README_EN.md)

Run **Ubuntu 24.04.5 LTS / 26.04.1 LTS (arm64)** on Android as a real chroot, use it over SSH, and bridge Android's command-line tools (`am` / `pm` / `cmd` / `dumpsys` / `input` / `screencap` / `logcat`) into Linux.

- Supports Magisk / KernelSU / APatch
- Shares the Android kernel and binder, with no proot interception overhead
- The rootfs can be replaced as a whole; user data lives outside it and survives upgrades

## Features

- Persistence: `/root`, `/workspace`, `/usr/local` and `/opt` are bind-mounted from `/data/local/linux/`, so reinstalling keeps your data
- SSH host keys survive reinstalls, so clients never report a changed fingerprint
- Random port (20000–59999) and a 12-character random root password; connection info (`PORT`/`USER`/`PASS`) is stored in `chroot.conf`, and the module description is rendered from it
- The password can be changed anytime in the WebUI (the "修改" button to the right of the password row on the status page); it takes effect immediately without restarting SSH
- `/data` allow-list mounts: app directories are read-only, only `media` and `local/tmp` are writable
- `/dev/fd` and `/dev/stdin|stdout|stderr` symlinks are recreated inside the chroot automatically (`/dev` is a tmpfs, so `create_chroot_fd` restores them after every reboot; Ghidra, bash process substitution and friends depend on them)
- GPU device nodes (`kgsl-3d0` / `dri` / `dma_heap`) are created automatically, enabling Adreno hardware acceleration; Mesa Turnip/zink drivers have to be built following `docs/04.挂载体系.md`
- Vendor partitions (`system_ext` / `product` / `my_*` / `*_dlkm`) are mounted read-only, so `screencap` and `app_process` work
- First install deploys directly (no prompt); when a system already exists, the volume keys choose "upgrade / reinstall / module only": cross-version upgrades should reinstall the system, and the old rootfs is packed as a backup automatically
- Four WebUI pages: dashboard (CPU / GPU / memory / storage charts), status (address / account / logs), file manager, process manager
- The dashboard header shows SoC, CPU / GPU temperature, load and uptime live, plus disk read/write and network throughput
- The process manager supports "inside chroot / all processes" scopes; selected processes get TERM first, then KILL
- The WebUI shows the current chroot system version and manages RootFS backups (delete / roll back)
- RootFS backup and rollback are handled by `rootfs-bak.sh` and shared by the installer and the WebUI; the WebUI can also start a backup manually
- The installer stops a running chroot automatically; `/data/local/linux/.no_auto_stop` protects long-running jobs
- `set.sh` repairs DNS / SSH / Android compatibility groups in one go

## Installation

1. Install `ChrootLinux-Ubuntu24.04.5-LTS-arm64.zip` (Ubuntu 24.04.5 LTS) or `ChrootLinux-Ubuntu26.04.1-LTS-arm64.zip` (Ubuntu 26.04.1 LTS) in KernelSU / Magisk / APatch
2. After installation the module description shows `连接<IP>:<端口>,用户root,密码:<密码>` (the same connection info is kept in `chroot.conf` inside the module directory)
3. Connect:

```sh
ssh root@<IP> -p <PORT>
sftp -P <PORT> root@<IP>
```

## Daily operations

**KernelSU / APatch**: tap "Open" on the module card, then "Start / Stop" in the WebUI. The interface is dark frosted glass (large rounded cards + `backdrop-filter` blur + background light blobs) with a floating capsule navigation at the bottom and four tabs:

| Tab | Content |
|---|---|
| Dashboard | Four charts for CPU / GPU / memory / storage (last 2 minutes) + live cards (CPU / GPU / memory / storage / disk I/O / network) + SoC / CPU temperature / GPU temperature / load / uptime |
| Status | Connection address, username and password, system version, mount points, RootFS backups, SSH logs |
| Files | Browse chroot directories; preview / edit / create / rename / delete / upload |
| Processes | Process list inside the chroot or all processes; kill selected ones |

**Magisk** (which has no WebUI mechanism): use the scripts with the same names in the module directory.

```sh
# Start (also starts automatically on boot)
su -c 'sh /data/adb/modules/ChrootLinux/start-chroot-linux-ubuntu.sh'

# Stop
su -c 'sh /data/adb/modules/ChrootLinux/stop-chroot-linux-ubuntu.sh'

# One-shot repair inside the chroot
set.sh
```

Entry scripts are no longer copied to `/sdcard` (leftovers from older versions are removed by the installer).

**Uninstall**: remove the module in the root manager. `uninstall.sh` stops the chroot, unmounts every host mount, then deletes only the rootfs; `root_home` / `workspace` / `usr_local` / `opt` / `etc_ssh` / `bak` and sdcard user data are kept. To keep the rootfs as well (module only):

```sh
su -c 'touch /data/adb/modules/ChrootLinux/.keep_rootfs_on_uninstall'
```

## Directory layout

```
/data/local/linux/ubuntu      rootfs (replaceable)
/data/local/linux/root_home   → chroot /root
/data/local/linux/workspace   → chroot /workspace
/data/local/linux/usr_local   → chroot /usr/local
/data/local/linux/opt         → chroot /opt
/data/local/linux/etc_ssh     SSH host key backup
/data/adb/modules/ChrootLinux module itself (chroot.conf stores the port)
```

## Documentation

The full documentation lives in [`docs/`](docs/) (written in Chinese), numbered by structure with a summary as the last entry:

| # | Content |
|---|---|
| [01 Architecture](docs/01.整体架构.md) | Directory layout, file responsibilities, three execution chains, mount order |
| [02 Installation](docs/02.安装流程.md) | customize.sh flow, automatic fresh install, upgrade / reinstall / module-only modes, random port and password |
| [03 Start and stop](docs/03.启动与停止.md) | service / start / stop chains |
| [04 Mount system](docs/04.挂载体系.md) | dev, Android bridge, /data allow-list, vendor partitions, persistent areas, /dev/fd links |
| [05 Persistence](docs/05.持久化设计.md) | Five persistent directories, host key lifecycle |
| [06 SSH and networking](docs/06.SSH与网络.md) | Port, password, IP detection, sshd start strategy, DNS, compatibility groups |
| [07 Auto-stop and protection switch](docs/07.自动停止与保护开关.md) | How stop_running_chroot works and how it was measured |
| [08 Troubleshooting](docs/08.排障手册.md) | Quick-reference table and step-by-step fixes |
| [09 KernelSU WebUI](docs/09.KSU-WebUI.md) | Web control panel: four-tab floating nav, dashboard (charts / IO / network), status, start and stop, password change, file manager, process manager, module update mechanism |
| [10 Release and changelog](docs/10.发版与更新日志.md) | Release note generation, dual update channels, CHANGELOG conventions |
| [11 Summary](docs/11.总结.md) | Design trade-offs, capability list, known issues, evolution log |

## Requirements

- Android 11+ (tested on Android 16 / kernel 5.15.x-android13 / aarch64)
- Root: KernelSU / Magisk / APatch
- busybox (built into KernelSU Manager, or install the BusyBox module)
- aarch64

## Automated build and release

The repository ships GitHub Actions: pushing a `v*` tag builds both zips automatically and publishes them to the same release:

```text
ChrootLinux-Ubuntu24.04.5-LTS-arm64.zip   Ubuntu 24.04.5 LTS arm64
ChrootLinux-Ubuntu26.04.1-LTS-arm64.zip   Ubuntu 26.04.1 LTS arm64
```

Flow:

1. Create and push a tag: `git tag v1.0.0 && git push origin v1.0.0`
2. Actions validates that the tag matches `vX.Y.Z`
3. Actions writes the tag into `module.prop` inside the CI workspace:
   - `version=vX.Y.Z`
   - `versionCode=major×10000 + minor×100 + patch`
4. The matrix builds 24.04.5 / 26.04.1 in parallel: it downloads the matching `ubuntu-base-*-base-arm64.tar.gz` from Ubuntu and verifies it with `SHA256SUMS`; on x86_64 runners it installs qemu user mode and registers binfmt, preinstalls `openssh-server / openssl / python3 / ca-certificates / xvfb` inside the chroot, and finally packs `chroot-linux-ubuntu.tar.gz` as root
5. Each build writes a full version marker to `rootfs-version.txt`, and the `module.prop` description inside the zip shows the complete Ubuntu version
6. Zip names come from the matrix `ZIP_NAME` (`build-zip.py` reads `CHROOTLINUX_ZIP` first, then `ZIP_NAME`) so the two versions never overwrite each other
7. The release job checks out the tag, verifies it locally with `gh release create --verify-tag`, then creates the release and uploads both zips, `checksums.txt` and `update-24.json` / `update-26.json`
8. The "what's new" section of the release notes is the matching `CHANGELOG.md` section (a summary, shown first) plus the full commit list between the previous tag and this tag, with a `compare` link at the end, so users can see what changed before upgrading (see [10 Release and changelog](docs/10.发版与更新日志.md))

The rootfs `.tar.gz` therefore never needs to be committed: `chroot-linux-ubuntu.tar.gz` is generated by CI only and is listed in `.gitignore`.

## License and origin

This project is open source under **GPL-3.0**; see [`LICENSE`](LICENSE) for the full text.

Original repository: <https://github.com/Alien-Et/Android-ChrootLinux>  
Author: 👻阿飘 (Alien-Et)

Forks and redistributions must:

1. Credit the original repository and author above in the README, module description or release page;
2. Stay open source under GPL-3.0 with the **complete source code**, no closed-source distribution;
3. Keep `LICENSE`, `NOTICE.md` and the existing copyright notices;
4. State what you changed relative to upstream.

See [`NOTICE.md`](NOTICE.md) for details.
