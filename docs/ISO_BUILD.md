# LiteOS ISO Build Guide

This document provides complete instructions for building the LiteOS Linux distribution ISO.

## Prerequisites

### Host System Requirements
- Ubuntu 22.04 or 24.04 LTS (recommended: clean VM)
- Root access (`sudo`)
- x86_64 architecture

### Disk Space
- **Minimum**: 20 GB free space
- **Recommended**: 40 GB (for build cache and testing)

### Build Dependencies

```bash
# Install required packages
sudo apt-get update
sudo apt-get install -y \
    debootstrap \
    squashfs-tools \
    xorriso \
    grub-pc-bin \
    grub-efi-amd64-bin \
    grub-common \
    mtools \
    dosfstools \
    rsync \
    wget \
    ca-certificates \
    gnupg \
    ubuntu-keyring
```

## Building the ISO

### Method 1: Standard Build (Production ISO)

```bash
cd liteos-kit
sudo ./build.sh
```

**Output files:**
- `liteos.iso` - Bootable ISO image (~3-4 GB for xz compressed)
- `liteos.iso.sha256` - Checksum for verification

### Method 2: Fast Test Build

Use gzip compression for faster builds during development:

```bash
sudo COMP=gzip ./build.sh
```

**Note:** Gzip ISO will be larger (~5-6 GB) but builds significantly faster.

### Method 3: Custom Mirror

If you need to use a different Ubuntu mirror:

```bash
sudo MIRROR=http://archive.ubuntu.com/ubuntu ./build.sh
```

### Method 4: Custom Output Location

```bash
sudo OUT=/path/to/output/liteos.iso ./build.sh
```

## Verification Steps

### Step 1: Verify ISO Checksum

```bash
sha256sum -c liteos.iso.sha256
```

Expected output: `liteos.iso: OK`

### Step 2: Validate ISO Structure

```bash
# Mount ISO read-only to verify contents
sudo mkdir -p /mnt/liteos-test
sudo mount -o loop,ro liteos.iso /mnt/liteos-test

# Check critical files exist
ls -lh /mnt/liteos-test/casper/vmlinuz
ls -lh /mnt/liteos-test/casper/initrd
ls -lh /mnt/liteos-test/boot/grub/grub.cfg
cat /mnt/liteos-test/.disk/info
df -h /mnt/liteos-test/casper/filesystem.squashfs

# Unmount when done
sudo umount /mnt/liteos-test
sudo rmdir /mnt/liteos-test
```

### Step 3: Test Boot in QEMU

```bash
# BIOS boot test
qemu-system-x86_64 -m 2048 -boot d -cdrom liteos.iso -drive format=qcow2,file=test-disk.qcow2,size=10G -sdl

# UEFI boot test (requires OVMF)
qemu-system-x86_64 -m 2048 -boot d -cdrom liteos.iso -drive format=qcow2,file=test-disk.qcow2,size=10G \
    -bios /usr/share/OVMF/OVMF.fd
```

### Step 4: Live Desktop Checks

Once booted into the live session, verify:

1. **Desktop loads correctly:**
   ```bash
   # Check desktop environment
   loginctl show-session $(loginctl | grep "$(whoami)" | awk '{print $1}') -p Type
   
   # Verify LXQt running
   ps aux | grep lxqt | grep -v grep
   ```

2. **Network connectivity:**
   ```bash
   nmcli device status
   ping -c 3 archive.ubuntu.com
   ```

3. **Installer availability:**
   ```bash
   which calamares
   ls -la /usr/share/applications/liteos-install.desktop
   ```

4. **System utilities:**
   ```bash
   liteos-info
   liteos-hwcheck
   liteos-settings
   ```

5. **Storage tools:**
   ```bash
   gparted --version
   smartctl --version
   testdisk --version
   ```

## Flashing to USB

### Windows (balenaEtcher)
1. Download and install [balenaEtcher](https://etcher.balena.io/)
2. Select `liteos.iso`
3. Select your USB drive (⚠️ **all data will be erased**)
4. Click "Flash!"
5. Wait for completion and verification

### Windows (Rufus - DD Mode Recommended)
1. Download [Rufus](https://rufus.ie/)
2. Select `liteos.iso`
3. Choose "DD Image" mode when prompted (**not** "Write in ISO Image mode")
4. Click "Start"
5. Wait for completion

### Linux
```bash
# Identify your USB drive
lsblk

# Flash to USB (replace sdX with your device!)
sudo dd if=liteos.iso of=/dev/sdX bs=4M status=progress conv=fsync

# Sync and unmount
sync
sudo eject /dev/sdX
```

### macOS
```bash
# Identify disk (use diskutil list, look for removable)
# Warning: replace diskX with your actual disk identifier

sudo dd if=liteos.iso of=/dev/rdiskX bs=4m status=progress
sudo sync
```

## Testing After Installation

### Before First Reboot

After Calamares installation completes:

```bash
# Run post-installation verification
/usr/local/sbin/liteos-install-check

# Or manually check boot configuration
cat /boot/grub/grub.cfg | grep -E "menuentry|linux|initrd"
lsblk -f
findmnt -t ext4,ext3,ext2,xfs,btrfs,noatime
```

### BIOS vs UEFI Boot Verification

#### BIOS/MBR Systems:
```bash
# Check GRUB stage1 location
test -f /boot/grub/i386-pc/core.img && echo "BIOS GRUB: OK" || echo "BIOS GRUB: MISSING"

# Check MBR
dd if=/dev/sda bs=446 count=1 2>/dev/null | xxd | head -1
```

#### UEFI/GPT Systems:
```bash
# Check EFI binaries
ls -la /boot/efi/EFI/liteos/*.efi

# Check NVRAM entry (if uefi-boot-entry tool available)
efibootmgr -v | grep -i liteos
```

### First Boot Checklist

After installing and rebooting, verify:

1. **[ ] GRUB menu appears** within 10 seconds
2. **[ ] Desktop loads automatically** (light autologin)
3. **[ ] Network connects** via NetworkManager
4. **[ ] No errors in lightdm.log**
   ```bash
   grep -i error /var/log/lightdm/lightdm.log | tail -10
   ```
5. **[ ] All services started successfully**
   ```bash
   systemctl list-units --failed | head -20
   ```
6. **[ ] Disk scheduler is BFQ**
   ```bash
   cat /sys/block/sda/queue/scheduler
   ```
7. **[ ] zram swap active**
   ```bash
   zramctl && swapon --show
   ```
8. **[ ] Firewall enabled**
   ```bash
   sudo ufw status
   ```

## Troubleshooting

### Build Fails at Package Installation
```bash
# Check package repository
cat /etc/apt/sources.list
# Retry build - often temporary network issue
sudo ./build.sh
```

### ISO Builds But Won't Boot (BIOS)
- Try different USB port (USB 2.0 preferred for older systems)
- Disable Secure Boot in BIOS
- Ensure "Legacy/CSM" is enabled
- Recreate ISO with `COMP=gzip` for faster debugging

### ISO Builds But Won't Boot (UEFI)
- Verify UEFI mode is enabled in BIOS
- Check "Secure Boot" is disabled OR sign the bootloader
- Some systems require pressing F12/Esc to select boot device
- Use Rufus in "DD Image" mode for better UEFI compatibility

### Live Session Freezes or Black Screen
- Try "Safe graphics (nomodeset)" entry in GRUB
- If that works, the Intel iGPU driver needs firmed
- Remove `/etc/X11/xorg.conf.d/20-intel.conf` if blank screen persists

### Installer Not Visible
- Check desktop icons are visible
- Look for "Install LiteOS" on desktop
- Launch from terminal: `calamares -d` for debug output
- Check logs: `~/.cache/calamares/session.log`

### After Installation - No Boot
```bash
# Boot from USB again and chroot
sudo mount /dev/sda1 /mnt          # Replace sda1 with your root partition
sudo mount /dev/sda2 /mnt/boot     # If separate boot partition exists
sudo mount /dev/sda1 /mnt/boot/efi # For UEFI systems

sudo mount --bind /dev /mnt/dev
sudo mount --bind /proc /mnt/proc
sudo mount --bind /sys /mnt/sys

sudo chroot /mnt
update-grub
grub-install /dev/sda              # BIOS
# OR for UEFI:
grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=LiteOS
exit
sudo umount -R /mnt
reboot
```

## Repository Integrity

The ISO uses signed repositories for security. During the build:
1. Ubuntu keys are included via `ubuntu-keyring`
2. Mozilla's Firefox key is fetched separately (non-fatal if unavailable)
3. Snap repositories are explicitly blocked via `/etc/apt/preferences.d/no-snap.pref`

Verify keyring installation:
```bash
ls -la /usr/share/keyrings/ | grep -E "ubuntu|mozilla"
```

## Version Tracking

Check version information:
```bash
cat /etc/os-release
grep PRETTY_NAME /etc/os-release
lsb_release -a
```

Or query runtime:
```bash
liteos-info | head -5
```

## Cleanup

After successful build and testing:
```bash
# Clean build artifacts (keeps ~10 GB)
rm -rf work/chroot
rm -rf work/iso
# Keep the ISO for redistribution
```

Or full cleanup (saves disk space):
```bash
make clean
```

---

**Build completed.** Your ISO is ready for flashing and testing!

For issues, consult the main README.md or open an issue with:
- Build log snippet
- Error messages
- QEMU test output (if applicable)
