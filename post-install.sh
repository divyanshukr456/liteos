#!/usr/bin/env bash
# Apply LiteOS tuning to an EXISTING Ubuntu/Lubuntu/Xubuntu install.
# Usage: sudo ./post-install.sh [--remove-snap] [--with-office]
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run with sudo"; exit 1; }
KIT=$(cd "$(dirname "$0")" && pwd)
export DEBIAN_FRONTEND=noninteractive

echo "==> Installing tuning packages"
apt-get update
apt-get install -y --no-install-recommends rsync zram-tools earlyoom tlp thermald \
  i965-va-driver vainfo mpv htop ncdu pciutils hdparm yad smartmontools
apt-get install -y --no-install-recommends preload || echo "preload unavailable, skipping"

echo "==> Copying config (skipping live-ISO-only files)"
rsync -a --exclude='etc/lightdm' --exclude='etc/skel' --exclude='etc/motd' \
  --exclude='usr/share/applications/liteos-install.desktop' \
  --exclude='etc/firefox' --exclude='usr/lib/firefox' --exclude='usr/share/plymouth' --exclude='etc/apt/preferences.d/mozilla-firefox.pref' \
  "$KIT/config/overlay/" /

echo "==> Disabling unneeded services"
for s in ModemManager cups-browsed apport whoopsie avahi-daemon NetworkManager-wait-online; do
  systemctl disable --now "$s.service" 2>/dev/null || true
  systemctl mask "$s.service" 2>/dev/null || true
done
systemctl enable --now zramswap earlyoom tlp preload liteos-maintenance.timer 2>/dev/null || true
systemctl daemon-reload
sysctl --system >/dev/null
modprobe bfq 2>/dev/null || true
udevadm control --reload && udevadm trigger --subsystem-match=block || true

echo "==> fstab: noatime,commit=60 on ext4 (backup at /etc/fstab.liteos.bak)"
cp -n /etc/fstab /etc/fstab.liteos.bak
echo "==> First-boot tuning service enabled; it will run once after reboot."
# /usr/local/sbin/liteos-firstboot is provided as a systemd oneshot service
# (condition: !boot=casper) — do NOT invoke interactively here.

for arg in "$@"; do
  case "$arg" in
    --remove-snap)
      echo "==> Removing snapd (this also removes snap apps such as the snap Firefox)"
      snap list 2>/dev/null | awk 'NR>1{print $1}' | grep -vE '^(core|bare|snapd|gtk-common|gnome|mesa)' | xargs -r -n1 snap remove || true
      apt-get purge -y snapd || true ;;
    --with-office)
      echo "==> Installing LibreOffice (Writer, Calc, Impress)"
      /usr/local/bin/liteos-office all ;;
  esac
done
echo "Done. Reboot, then verify with docs/README.md section 5."
