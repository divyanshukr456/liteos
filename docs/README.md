# LiteOS Build Kit

Lightweight Ubuntu 24.04 + LXQt for: Core i3 2nd gen, 2 GB RAM, 128 GB HDD, Intel iGPU.

**Status: build-tested in a sandbox; not tested on real hardware.**

What was actually run (Ubuntu 24.04 host, QEMU emulator, no GPU):
- The full package list resolves (about 930 packages) and installs; the real chroot setup script ran to the end.
- The ISO built and has both BIOS and UEFI boot records.
- It booted through GRUB (BIOS path): boot splash, casper live boot, autologin, zram swap, LightDM, then the LXQt desktop with the LiteOS wallpaper panel and the welcome screen / hardware check.
- Bugs found and fixed by that test: conflicting grub packages, missing window manager (Openbox), missing LXQt power management, a failing live-ISO checksum service, an untrusted installer icon, and Lubuntu branding in the installer.

NOT yet tested: UEFI boot, the Calamares install itself and booting the installed system, the dark theme (set, but the test boot showed the light panel; if so, change it in Preferences > LXQt Settings > Appearance), Wi-Fi, LibreOffice, Firefox (sandbox could not reach Mozilla's repo; Falkon is the fallback), real idle RAM and boot time, the xz-compressed final size. The installer still shows some Lubuntu text in its slideshow and web links.

## 1. Build the ISO

You need an Ubuntu 22.04/24.04 machine or VM with 12+ GB free disk and internet.
The 2 GB laptop is too weak to build on; use another PC or a VM.

    cd liteos-kit
    sudo ./build.sh                 # xz-compressed, smallest ISO (30-90 min)
    sudo COMP=gzip ./build.sh       # faster test build, bigger ISO

Output: `liteos.iso` and `liteos.iso.sha256`.

**No second PC? Two options:**
- **Build in the cloud (free):** put this folder's contents at the root of a new GitHub
  repository, open the **Actions** tab, run **Build LiteOS ISO**, then download the
  `liteos-iso` artifact when it finishes (~1-2 hours). The workflow is in `.github/workflows/build.yml`.
- **Fallback (Section 7):** install Lubuntu 24.04 and run `post-install.sh`.
  It gives most of the benefit.

## 2. Flash to USB (8 GB+)

- **Windows:** Rufus, select the ISO, **write in DD Image mode** when asked.
  Partition scheme: MBR for a 2011 laptop (BIOS/Legacy).
- **Any OS:** balenaEtcher, select ISO, select USB, Flash.
- **Linux:** `sudo dd if=liteos.iso of=/dev/sdX bs=4M status=progress conv=fsync`
  (double-check `sdX` with `lsblk`; the wrong one erases that disk).

Booting: tap F12 / Esc / F2 / F10 (varies by brand) at power-on and choose the USB.
2011 laptops are usually BIOS/Legacy; the ISO supports both BIOS and UEFI (no Secure Boot).
If Secure Boot exists, disable it. If the screen is black, choose
**Safe graphics (nomodeset)** in the boot menu.

## 3. Install (Calamares)

Boot the live session and double-click **Install LiteOS** on the desktop (the welcome screen has an Install button too).
Choose "Erase disk" for a clean install, or manual partitioning for dual boot.

## 4. Dual-boot and Windows backup checklist

- [ ] Copy Documents, Desktop, Downloads, browser bookmarks to an external drive.
- [ ] Note Wi-Fi passwords and software license keys.
- [ ] Windows: run `chkdsk C: /f`, then Disk Management -> shrink C: by 40+ GB.
- [ ] Disable Fast Startup (Power Options) and BitLocker if enabled.
- [ ] Install; pick "Install alongside" or manual partitions (ext4 `/`, no swap needed, zram is used).
- [ ] After install, check GRUB lists Windows (`sudo os-prober && sudo update-grub`).
- [ ] Honest note: with 2 GB RAM and an HDD, Linux-only is noticeably faster than dual boot is convenient; keep Windows only if you need it.

## 5. Verify: before vs after

Run on Windows 10 (Task Manager) and then on LiteOS, same conditions.

| Metric | Command (LiteOS) | Target |
|---|---|---|
| Idle RAM | `free -m` after 2 min idle | used < 450 MB |
| Boot time | `systemd-analyze` / `systemd-analyze blame` | < 40 s |
| Zram active | `zramctl` and `swapon --show` | zram0 present, prio 100 |
| Disk scheduler | `cat /sys/block/sda/queue/scheduler` | `[bfq]` |
| Disk speed | `sudo hdparm -t /dev/sda` | ~60-110 MB/s typical HDD |
| Mount opts | `findmnt /` | contains `noatime` |
| Video decode | `vainfo` then `mpv --hwdec=vaapi file.mp4` | VA-API profiles listed |
| Governor | `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor` | performance (AC) |

Idle RAM targets are estimates; LXQt typically lands around 350-500 MB.
Boot time depends heavily on how old the HDD is.

## 5b. Features added in v1.1 and v1.2

| Feature | What it does |
|---|---|
| Branding | Generated LiteOS wallpaper, dark LXQt theme with Breeze-dark icons, custom Plymouth boot splash |
| `liteos-info` | RAM, zram, boot time, disk scheduler, governor, top memory users (also in the menu: *LiteOS System Status*) |
| `sudo liteos-cleanup` | Clears apt cache, old journals, thumbnails, crash files |
| `sudo liteos-office [writer\|calc\|impress\|all]` | Installs LibreOffice on non-LiteOS installs (already included in the ISO) |
| `sudo liteos-wifi-fix` | Detects Broadcom Wi-Fi and installs the driver (needs wired/USB-tether internet) |
| `liteos-compositor on\|off` | Optional light desktop effects (picom, xrender); off by default |
| Firefox low-RAM defaults | 2 content processes, unloads idle tabs, memory-only cache, uBlock Origin, no telemetry |
| Welcome screen (v1.2) | First login shows a hardware check (CPU, RAM, zram, disk type, Wi-Fi, battery, temperature, video decode) with buttons for Fix Wi-Fi and System status. Reopen: *Welcome to LiteOS* in the menu |
| `liteos-hwcheck` (v1.2) | The same check in a terminal. Run with `sudo` to add disk (SMART) health |
| Auto update + cleanup (v1.2) | Weekly, background, see Section 5c |
| Security & Hardening (v1.3) | UFW firewall enabled by default, sysctl kernel hardening (ASLR, SYN flood, RP filter), unattended security upgrades, umask 027, admin sudoers, testdisk & rescue tools |
| LibreOffice preinstalled (v1.2) | Writer, Calc, Impress with GTK UI, Breeze style, spell check, no Java |
| Cloud build | GitHub Actions workflow builds the ISO without a second PC |

Wallpaper, theme and splash are applied by the ISO build only; `post-install.sh` installs the tools but leaves your current look alone.

## 5c. Automatic update and cleanup

A systemd timer (`liteos-maintenance.timer`) checks daily, 20 minutes after boot at the earliest,
and does real work at most every 7 days:

1. `apt update` and `apt full-upgrade` (security fixes, new kernels)
2. removes unused packages, clears the apt cache, shrinks logs to 30 MB, deletes thumbnail caches

Safety rules: runs only **on AC power**, only on the installed system (never the live USB),
skips quietly when offline and retries the next day, runs at lowest CPU and disk priority.

    sudo liteos-maintenance --now            # run it immediately
    cat /var/lib/liteos/maintenance.status   # last result (also shown by liteos-info)
    less /var/log/liteos-maintenance.log     # full log
    sudo nano /etc/liteos/maintenance.conf   # AUTO_UPGRADE=no for lists-only, UPGRADE_MODE=safe, etc.
    sudo systemctl disable --now liteos-maintenance.timer   # turn it off completely

If the status says "reboot recommended", reboot once to use the new kernel.

## 5d. LibreOffice notes

- Adds roughly 400 MB to the ISO (expect about 1.6-2 GB total). It does not use RAM until opened.
- On 2 GB RAM, open one LibreOffice app at a time and close the browser first.
- New users get low-resource defaults: no OpenCL, software rendering, 30 undo steps, autosave every 10 minutes.
  (Settings are written for new users only, and the Skia/OpenCL keys are untested on real hardware.
  If LibreOffice shows rendering glitches, use Tools > Options > LibreOffice > View and untick hardware acceleration.)
- Lighter alternatives if it is still too slow: `sudo apt install abiword gnumeric`.

## 6. Notes on what differs from the original plan

- **Governor:** Sandy Bridge uses `intel_pstate`, which has no `schedutil`. LiteOS uses
  `performance` on AC and `powersave` on battery (still dynamic).
- **Plymouth splash:** a simple logo splash written for the `script` plugin. It is untested on real hardware; if boot shows a blank screen, remove `splash` from the GRUB line.
- **picom/compositor:** none installed, so effects are off by default (fastest).
- **Secure Boot:** ISO GRUB is unsigned.

## 7. Troubleshooting

**Fallback if the ISO build fails:** install Lubuntu 24.04, boot it, then:

    sudo ./post-install.sh --remove-snap     # drop --remove-snap to keep snaps

**Wi-Fi not detected (Broadcom is common on 2011 laptops):**
connect Ethernet or USB tethering, then

    lspci -nn | grep -i network
    sudo liteos-wifi-fix                      # installs broadcom-sta-dkms automatically
    # alternative for older chips: sudo apt install bcmwl-kernel-source

Intel and Atheros cards work out of the box (firmware is included).

**Black screen / no display:** boot with `nomodeset` (Safe graphics entry). If it
works only with nomodeset, delete `/etc/X11/xorg.conf.d/20-intel.conf`.

**Won't boot from USB:** re-flash in DD mode, try another USB port (USB 2.0),
toggle Legacy/UEFI in BIOS, verify the checksum with `sha256sum -c liteos.iso.sha256`.

**Freezes under load:** `systemctl status earlyoom`, `zramctl`; close browser tabs;
Firefox tab unloading helps (`about:unloads`).

**Build errors:** read the last lines; most are a temporary mirror issue (just rerun) or
a renamed package (edit `config/packages.list`). Unmount leftovers: `sudo umount -lf work/chroot/{dev/pts,dev,proc,sys}`.

**Calamares won't start or fails:** run `sudo -E calamares -d` in a terminal and
read the log; the Lubuntu settings package (`calamares-settings-lubuntu`) is the known-good config.
