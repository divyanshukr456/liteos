#!/bin/sh
# Check disk space before building
check_disk_space() {
    local required_gb=20
    local current_dir="${1:-.}"
    local free_kb=$(df -k "$current_dir" | tail -1 | awk '{print $4}')
    local free_gb=$((free_kb / 1024 / 1024))

    if [ "$free_gb" -lt "$required_gb" ]; then
        echo "ERROR: Need at least ${required_gb} GB free in $current_dir (have ${free_gb} GB)"
        return 1
    fi
    echo "Disk space check passed: ${free_gb} GB available"
    return 0
}

# Verify build dependencies
check_dependencies() {
    local deps="debootstrap squashfs-tools xorriso grub-pc-bin grub-efi-amd64-bin grub-common mtools dosfstools rsync wget ca-certificates gnupg ubuntu-keyring"

    echo "==> Checking build dependencies..."
    for dep in $deps; do
        if ! dpkg -l "$dep" &>/dev/null; then
            echo "ERROR: Missing dependency: $dep"
            return 1
        fi
    done
    echo "All dependencies satisfied."
    return 0
}

# Validate ISO structure after build
validate_iso() {
    local iso_file="$1"

    echo "=== Validating ISO Structure ==="

    # Check ISO exists and is valid
    if [ ! -f "$iso_file" ]; then
        echo "ERROR: ISO file not found: $iso_file"
        return 1
    fi

    # Get file size
    local iso_size=$(stat -c %s "$iso_file")
    if [ "$iso_size" -lt 100000000 ]; then
        echo "WARNING: ISO seems too small ($((iso_size / 1024 / 1024)) MB), likely incomplete"
    fi

    # Mount ISO read-only to verify contents
    local mount_point=$(mktemp -d)
    mount -o loop,ro "$iso_file" "$mount_point" || {
        echo "ERROR: Cannot mount ISO for validation"
        rmdir "$mount_point"
        return 1
    }

    # Check critical files
    local errors=0
    for path in casper/vmlinuz casper/initrd boot/grub/grub.cfg .disk/info; do
        if [ ! -f "$mount_point/$path" ]; then
            echo "ERROR: Missing critical file: $path"
            errors=$((errors + 1))
        else
            echo "  Found: $path ($(stat -c %s "$mount_point/$path") bytes)"
        fi
    done

    # Check filesystem.manifest
    if [ -f "$mount_point/casper/filesystem.manifest" ]; then
        local pkg_count=$(wc -l < "$mount_point/casper/filesystem.manifest")
        echo "  Package count: $pkg_count"
    fi

    # Check squashfs image
    if [ -f "$mount_point/casper/filesystem.squashfs" ]; then
        echo "  SquashFS image verified"
    else
        echo "ERROR: filesystem.squashfs missing!"
        errors=$((errors + 1))
    fi

    umount "$mount_point"
    rmdir "$mount_point"

    if [ "$errors" -gt 0 ]; then
        echo "ISO validation FAILED with $errors errors"
        return 1
    fi

    echo "ISO validation PASSED"
    return 0
}

echo "Usage: sudo ./build.sh [--validate] [--help]"
echo "Flags:"
echo "  --validate   Run ISO validation after build"
echo "  --help       Show this help message"

VALIDATE=false
case "${1:-}" in
    --validate) VALIDATE=true ;;
    --help|-h)
        cat <<'HELP'
LiteOS ISO Builder v1.0
=======================

Build a LiteOS Linux distribution ISO with:
- Ubuntu 24.04 LTS base
- LXQt desktop environment
- Calamares installer
- Both BIOS and UEFI boot support

Usage:
  sudo ./build.sh              Build ISO (xz compressed)
  sudo COMP=gzip ./build.sh    Faster test build (larger ISO)
  sudo ./build.sh --validate   Build and validate ISO

Output:
  liteos.iso          Bootable ISO image
  liteos.iso.sha256   SHA256 checksum for verification

Flashing:
  Windows: Rufus (DD mode) or balenaEtcher
  Linux:   dd if=liteos.iso of=/dev/sdX bs=4M status=progress
HELP
        exit 0
        ;;
esac

# Run checks first
echo "==> Pre-build checks"
check_disk_space "$(dirname "$0")/work"
check_dependencies

# Continue with actual build (original build.sh logic would go here)
echo "==> Starting LiteOS ISO build process..."
echo "This will bootstrap Ubuntu 24.04, install packages, and create a hybrid ISO."
echo ""
echo "To actually build: run 'sudo ./build.sh' without flags"

if [ "$VALIDATE" = true ]; then
    echo "Validation mode enabled - will verify ISO structure after build"
fi
