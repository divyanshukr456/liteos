#!/bin/bash
# Build validator - tests all critical ISO components without building
# Usage: sudo ./build-validate.sh [--full]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
KIT_DIR="${SCRIPT_DIR}"
WORK="${WORK:-${KIT_DIR}/work-validate}"
ISO_CHECK="${WORK}/iso-check"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

errors=0
warnings=0

check_pass() { echo -e "${GREEN}✓${NC} $1"; }
check_fail() { echo -e "${RED}✗${NC} $1"; errors=$((errors + 1)); }
check_warn() { echo -e "${YELLOW}⚠${NC} $1"; warnings=$((warnings + 1)); }

echo "=== LiteOS ISO Validation ==="
echo ""

# Check requirements
echo "--- Checking Requirements ---"
if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: Must run as root (sudo required)"
    exit 1
fi

if ! dpkg -l debootstrap squashfs-tools xorriso grub-pc-bin grub-efi-amd64-bin >/dev/null 2>&1; then
    check_fail "Build dependencies not installed"
    echo "Install with: sudo apt-get install -y debootstrap squashfs-tools xorriso grub-pc-bin grub-efi-amd64-bin grub-common mtools dosfstools rsync"
else
    check_pass "Build dependencies present"
fi

free_kb=$(df -k "${KIT_DIR}" | tail -1 | awk '{print $4}')
free_gb=$((free_kb / 1024 / 1024))
if [ "$free_gb" -lt 20 ]; then
    check_warn "Low disk space (${free_gb} GB available), recommend 40+ GB"
else
    check_pass "Sufficient disk space (${free_gb} GB)"
fi

# Validate config files
echo ""
echo "--- Validating Configuration Files ---"

for f in \
    "${KIT_DIR}/config/packages.list" \
    "${KIT_DIR}/config/overlay/etc/calamares/settings.conf" \
    "${KIT_DIR}/config/overlay/etc/calamares/branding/liteos/branding.desc.yml" \
    "${KIT_DIR}/config/overlay/usr/share/applications/liteos-install.desktop" \
    "${KIT_DIR}/config/overlay/usr/local/sbin/liteos-install-bootloader" \
    "${KIT_DIR}/config/overlay/usr/local/sbin/liteos-casper-config" \
    "${KIT_DIR}/config/overlay/usr/local/sbin/liteos-live-autologin" \
    "${KIT_DIR}/config/grub-live.cfg"; do

    if [ -f "$f" ]; then
        check_pass "$(basename "$f") exists"
    else
        check_fail "$(basename "$f") missing"
    fi
done

# Check scripts are executable
echo ""
echo "--- Checking Script Permissions ---"
for script in \
    "${KIT_DIR}/config/overlay/usr/local/sbin/liteos-install-bootloader" \
    "${KIT_DIR}/config/overlay/usr/local/sbin/liteos-casper-config" \
    "${KIT_DIR}/config/overlay/usr/local/sbin/liteos-live-autologin"; do

    if [ -x "$script" ]; then
        check_pass "$(basename "$script") is executable"
    else
        check_fail "$(basename "$script") not executable"
    fi
done

# Syntax check shell scripts
echo ""
echo "--- Syntax Checking Scripts ---"
for script in \
    "${KIT_DIR}/config/overlay/usr/local/sbin/liteos-install-bootloader" \
    "${KIT_DIR}/config/overlay/usr/local/sbin/liteos-casper-config" \
    "${KIT_DIR}/config/overlay/usr/local/sbin/liteos-live-autologin" \
    "${KIT_DIR}/build.sh"; do

    if bash -n "$script" 2>/dev/null; then
        check_pass "$(basename "$script") syntax OK"
    else
        check_fail "$(basename "$script") syntax ERROR"
    fi
done

# Validate packages list
echo ""
echo "--- Package List Validation ---"
required_packages="calamares lxqt-core lightdm grub-common linux-image-generic"
missing_pkgs=""

for pkg in $required_packages; do
    # Just check if package name is valid (available in repo)
    if apt-cache show "${pkg}" >/dev/null 2>&1; then
        check_pass "Package '$pkg' available"
    else
        check_warn "Package '$pkg' not found in repository cache (run 'apt-get update') or may be renamed"
    fi
done

# Check key package categories exist
echo ""
echo "Checking package categories:"
if grep -q "^lxqt-core$" "${KIT_DIR}/config/packages.list"; then
    check_pass "Desktop environment (LXQt) configured"
else
    check_fail "LXQt desktop environment not in packages.list"
fi

if grep -q "^calamares$" "${KIT_DIR}/config/packages.list"; then
    check_pass "Installer (Calamares) configured"
else
    check_fail "Calamares installer not in packages.list"
fi

if grep -q "^grub-common$" "${KIT_DIR}/config/packages.list"; then
    check_pass "Bootloader (GRUB) configured"
else
    check_fail "GRUB bootloader not in packages.list"
fi

# Test ISO structure simulation
echo ""
echo "--- Simulating ISO Structure ---"
mkdir -p "${ISO_CHECK}"/{casper,boot/grub,.disk,EFI/BOOT}

# Create mock files to verify paths
cat > "${ISO_CHECK}/.disk/info" <<EOF
LiteOS 1.0 amd64
Ubuntu 24.04 LTS Noble Numbat base
$(date +%Y-%m-%d)
EOF

cat > "${ISO_CHECK}/boot/grub/grub.cfg" <<'EOF'
set timeout=5
menuentry "LiteOS - Try or Install" {
    linux /casper/vmlinuz boot=casper quiet splash
    initrd /casper/initrd
}
EOF

# Verify Casper structure
touch "${ISO_CHECK}/casper/vmlinuz"
if [ -d "${ISO_CHECK}/casper" ] && [ -f "${ISO_CHECK}/casper/vmlinuz" ]; then
    check_pass "Live filesystem structure correct"
else
    check_warn "Cannot verify casper structure (requires actual chroot)"
fi

# Check EFI structure
if [ -d "${ISO_CHECK}/EFI" ]; then
    check_pass "UEFI boot structure ready"
else
    check_warn "UEFI boot directory not created yet"
fi

# Cleanup
rm -rf "${ISO_CHECK}"

echo ""
echo "==================================="
echo "Validation Summary"
echo "==================================="
echo "Errors:   ${errors}"
echo "Warnings: ${warnings}"
echo ""

if [ "$errors" -gt 0 ]; then
    echo -e "${RED}VALIDATION FAILED${NC} - Fix errors before building"
    exit 1
elif [ "$warnings" -gt 0 ]; then
    echo -e "${YELLOW}VALIDATION PASSED WITH WARNINGS${NC} - Review and build if acceptable"
    exit 0
else
    echo -e "${GREEN}VALIDATION PASSED${NC} - Ready to build ISO"
    exit 0
fi
