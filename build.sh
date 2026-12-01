#!/usr/bin/env bash
# LiteOS ISO builder. Run on Ubuntu 22.04/24.04 (or a VM):  sudo ./build.sh
# Method: debootstrap -> chroot setup -> squashfs -> casper live ISO via grub-mkrescue.
set -euo pipefail

DIST=noble                                   # Ubuntu 24.04 LTS
MIRROR=${MIRROR:-http://archive.ubuntu.com/ubuntu}
KIT=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$KIT/work}                      # scratch dir (~10 GB)
OUT=${OUT:-$KIT/liteos.iso}
COMP=${COMP:-xz}                             # xz = smallest; use gzip for a faster test build
CHROOT=$WORK/chroot
ISO=$WORK/iso

[[ $EUID -eq 0 ]] || { echo "Run as root: sudo ./build.sh"; exit 1; }
[[ $(uname -m) == x86_64 ]] || { echo "Needs an x86_64 build machine"; exit 1; }

mkdir -p "$WORK"
FREE_GB=$(df --output=avail -BG "$WORK" | tail -1 | tr -dc 0-9)
(( FREE_GB >= 12 )) || { echo "Need >= 12 GB free in $WORK (have ${FREE_GB} GB)"; exit 1; }

# ---- helper: unmount everything bound into the chroot (safe to call repeatedly)
unmount_chroot() {
  for m in dev/pts dev proc sys run; do
    if mountpoint -q "$CHROOT/$m" 2>/dev/null; then umount -lf "$CHROOT/$m" || true; fi
  done
}
trap unmount_chroot EXIT
unmount_chroot
rm -rf "$CHROOT" "$ISO"

echo "==> [1/7] Installing build dependencies"
apt-get update
apt-get install -y debootstrap squashfs-tools xorriso grub-pc-bin grub-efi-amd64-bin \
  grub-common mtools dosfstools rsync wget ca-certificates gnupg ubuntu-keyring

echo "==> [2/7] Bootstrapping minimal Ubuntu $DIST (takes a while)"
SCRIPT=/usr/share/debootstrap/scripts/$DIST
[[ -e $SCRIPT ]] || SCRIPT=/usr/share/debootstrap/scripts/gutsy   # older hosts lack the noble script
debootstrap --arch=amd64 --variant=minbase --components=main,restricted,universe,multiverse \
  "$DIST" "$CHROOT" "$MIRROR" "$SCRIPT"

echo "==> [3/7] Preparing chroot"
# Copy the whole overlay first: apt pins (block snapd, prefer Mozilla's Firefox deb),
# sysctl, zram, tlp, lightdm... Package conffiles are kept via --force-confold.
rsync -a "$KIT/config/overlay/" "$CHROOT/"
cp "$KIT/config/packages.list" "$CHROOT/tmp/packages.list"
cp /etc/resolv.conf "$CHROOT/etc/resolv.conf"
mount --bind /dev "$CHROOT/dev"
mount -t devpts devpts "$CHROOT/dev/pts"
mount -t proc proc "$CHROOT/proc"
mount -t sysfs sysfs "$CHROOT/sys"

cat > "$CHROOT/tmp/chroot-setup.sh" <<'CHROOT_EOF'
#!/bin/bash
# Runs INSIDE the new system.
set -eo pipefail
export DEBIAN_FRONTEND=noninteractive LC_ALL=C HOME=/root
APT="apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold"

# Do not let package installs start daemons inside the chroot
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d; chmod +x /usr/sbin/policy-rc.d

cat > /etc/apt/sources.list <<'EOS'
deb http://archive.ubuntu.com/ubuntu noble main restricted universe multiverse
deb http://archive.ubuntu.com/ubuntu noble-updates main restricted universe multiverse
deb http://security.ubuntu.com/ubuntu noble-security main restricted universe multiverse
EOS
echo liteos > /etc/hostname
echo "127.0.1.1 liteos" >> /etc/hosts

$APT update
$APT full-upgrade
grep -vE '^\s*(#|$)' /tmp/packages.list | xargs $APT install --no-install-recommends

# Firefox as a real .deb from Mozilla (non-fatal: Falkon is already installed)
if mkdir -p /etc/apt/keyrings && wget -qO /etc/apt/keyrings/packages.mozilla.org.asc https://packages.mozilla.org/apt/repo-signing-key.gpg; then
  echo "deb [signed-by=/etc/apt/keyrings/packages.mozilla.org.asc] https://packages.mozilla.org/apt mozilla main" > /etc/apt/sources.list.d/mozilla.list
  { $APT update && $APT install --no-install-recommends firefox; } || echo "WARN: Firefox not installed; using Falkon"
else
  echo "WARN: Mozilla repo unreachable; using Falkon"
fi

# Make sure snap never sneaks in
$APT purge snapd 2>/dev/null || true

# Locale
sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen; locale-gen; update-locale LANG=en_US.UTF-8

# Services: enable what we want, mask what we don't (boot time + RAM)
systemctl enable zramswap earlyoom tlp preload NetworkManager liteos-firstboot liteos-maintenance.timer liteos-ufw.service || true
for s in ModemManager cups-browsed apport whoopsie avahi-daemon bluetooth casper-md5check \
         NetworkManager-wait-online systemd-networkd-wait-online; do
  ln -sf /dev/null "/etc/systemd/system/$s.service"
done

# Branding (base-files upgrades can regenerate os-release; re-run if that happens)
sed -i 's/^PRETTY_NAME=.*/PRETTY_NAME="LiteOS 1.0 (Ubuntu 24.04 base)"/' /usr/lib/os-release
sed -i 's/^DISTRIB_DESCRIPTION=.*/DISTRIB_DESCRIPTION="LiteOS 1.0"/' /etc/lsb-release 2>/dev/null || true

# Installer: drop the OEM launcher
rm -f /usr/share/applications/calamares-launch-oem.desktop

# Tools executable + custom boot splash
chmod +x /usr/local/bin/liteos-* /usr/local/sbin/liteos-* 2>/dev/null || true
update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth \
  /usr/share/plymouth/themes/liteos/liteos.plymouth 200
update-alternatives --set default.plymouth /usr/share/plymouth/themes/liteos/liteos.plymouth

update-initramfs -u -k all

# Cleanup to keep the ISO small
rm -f /usr/sbin/policy-rc.d
$APT autoremove --purge
apt-get clean; rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/* /root/.cache
: > /etc/machine-id; rm -f /var/lib/dbus/machine-id
CHROOT_EOF
chmod +x "$CHROOT/tmp/chroot-setup.sh"

echo "==> [4/7] Installing packages + tuning inside chroot (takes a long time)"
chroot "$CHROOT" /bin/bash /tmp/chroot-setup.sh
rm -f "$CHROOT/tmp/chroot-setup.sh" "$CHROOT/etc/resolv.conf"
rsync -a "$KIT/config/overlay/" "$CHROOT/"      # make sure our config files win
unmount_chroot

echo "==> [5/7] Collecting kernel + building squashfs ($COMP)"
mkdir -p "$ISO"/{casper,boot/grub,.disk}
KERNEL=$(ls -1 "$CHROOT"/boot/vmlinuz-* | sort -V | tail -n1)
VER=${KERNEL##*/vmlinuz-}
cp "$KERNEL" "$ISO/casper/vmlinuz"
cp "$CHROOT/boot/initrd.img-$VER" "$ISO/casper/initrd"
chroot "$CHROOT" dpkg-query -W --showformat='${Package} ${Version}\n' > "$ISO/casper/filesystem.manifest"
printf '%s' "$(du -sx --block-size=1 "$CHROOT" | cut -f1)" > "$ISO/casper/filesystem.size"
mksquashfs "$CHROOT" "$ISO/casper/filesystem.squashfs" -noappend -comp "$COMP" -b 1M

echo "==> [6/7] Writing boot menu"
echo "LiteOS 1.0 amd64" > "$ISO/.disk/info"
cat > "$ISO/boot/grub/grub.cfg" <<'EOS'
set default=0
set timeout=5
menuentry "LiteOS - Try / Install" {
    linux /casper/vmlinuz boot=casper quiet splash ---
    initrd /casper/initrd
}
menuentry "LiteOS - Safe graphics (nomodeset)" {
    linux /casper/vmlinuz boot=casper nomodeset ---
    initrd /casper/initrd
}
EOS

echo "==> [7/7] Building hybrid BIOS+UEFI ISO"
grub-mkrescue -o "$OUT" "$ISO" -- -volid LITEOS
( cd "$(dirname "$OUT")" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256" )
echo; echo "DONE: $OUT  ($(du -h "$OUT" | cut -f1))"
echo "Flash it with balenaEtcher or Rufus (DD mode). See docs/README.md"
