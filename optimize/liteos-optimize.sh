#!/bin/bash
# LiteOS Post-Benchmark Optimization Script
# Apply safe optimizations based on benchmark results
# Target: Intel Core i3 2nd Gen, 2GB RAM, 128GB HDD

set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
    echo "This script must be run as root (sudo)"
    exit 1
fi

log() {
    echo "[OPTIMIZE] $1"
}

warn() {
    echo "[WARN] $1"
}

# ============================================================
# PHASE 1: Service Optimization
# ============================================================
log "Phase 1: Disabling non-essential services..."

# Services safe to disable on a desktop system with limited resources
declare -A SERVICES_TO_DISABLE=(
    ["avahi-daemon"]="Avahi mDNS/DNS-SD (not needed for most home users)"
    ["cups"]="CUPS printing (disable if no printer)"
    ["bluetooth"]="Bluetooth (disable if not using)"
    ["ModemManager"]="Modem manager (unnecessary for desktop)"
    ["thermald"]="Thermal management (may cause throttling on some systems)"
    ["whoopsie"]="Crash reporting to Ubuntu servers"
    ["apport"]="Apport crash reporting"
    ["ondemand"]="CPU frequency ondemand governor (we use performance/powersave)"
)

for svc in "${!SERVICES_TO_DISABLE[@]}"; do
    if systemctl is-enabled "${svc}.service" 2>/dev/null | grep -q enabled; then
        log "Disabling: ${svc} — ${SERVICES_TO_DISABLE[$svc]}"
        systemctl disable "${svc}.service" 2>/dev/null || true
        systemctl stop "${svc}.service" 2>/dev/null || true
    fi
done

# Keep essential services
log "Keeping essential services: systemd, NetworkManager, udisks2, polkit, logind"

# ============================================================
# PHASE 2: Kernel Parameters
# ============================================================
log "Phase 2: Tuning kernel parameters..."

# Create custom sysctl configuration
cat > /etc/sysctl.d/99-liteos-optimize.conf <<'EOF'
# LiteOS Optimized Kernel Parameters for 2GB RAM + HDD

# Memory management
vm.swappiness = 100           # Prefer zram swap over dropping cache
vm.vfs_cache_pressure = 50    # Keep directory/inode caches longer
vm.page-cluster = 0           # No swap read-ahead (fast for zram)
vm.dirty_ratio = 10           # Lower dirty ratio for smoother writes
vm.dirty_background_ratio = 5
vm.dirty_writeback_centisecs = 1500

# CPU/IO
kernel.nmi_watchdog = 0       # Disable watchdog (can cause spurious warnings)

# Network tuning for low RAM
net.core.rmem_default = 65536
net.core.wmem_default = 65536
net.core.rmem_max = 131072
net.core.wmem_max = 131072
EOF

sysctl -p /etc/sysctl.d/99-liteos-optimize.conf
log "Applied optimized kernel parameters"

# ============================================================
# PHASE 3: ZRAM Configuration
# ============================================================
log "Phase 3: Optimizing ZRAM..."

# Increase ZRAM size from 60% to 75% for better memory pressure handling
if [ -f /etc/default/zramswap ]; then
    sed -i 's/^PERCENT=.*/PERCENT=75/' /etc/default/zramswap
    log "Increased ZRAM size to 75% of RAM (~1.5GB)"
fi

# Recompress if already configured
if systemctl is-active zramswap@zram0.service &>/dev/null; then
    systemctl restart zramswap@zram0.service
    log "Restarted ZRAM swap service"
fi

# ============================================================
# PHASE 4: Filesystem Optimizations
# ============================================================
log "Phase 4: Filesystem optimizations..."

# Ensure noatime mount option for HDD
current_opts=$(findmnt / -no OPTIONS 2>/dev/null || echo "")
if ! echo "$current_opts" | grep -q noatime; then
    log "Adding noatime to root filesystem..."
    # Update /etc/fstab
    sed -i 's/\(\/[^ ]*\) \(ext4\) \(defaults\)/\1 \2 \3,noatime/' /etc/fstab 2>/dev/null || true
    log "Note: Reboot required for new mount options to take effect"
else
    log "noatime already enabled on root filesystem"
fi

# Set I/O scheduler for detected disks
for disk in /sys/block/sd* /sys/block/nvme*; do
    dev=$(basename "$disk")
    rotational=$(cat "${disk}/queue/rotational" 2>/dev/null || echo "1")
    if [ "$rotational" = "1" ]; then
        echo "bfq" > "${disk}/queue/scheduler" 2>/dev/null || true
        log "Set scheduler to 'bfq' for HDD: ${dev}"
    else
        echo "mq-deadline" > "${disk}/queue/scheduler" 2>/dev/null || true
        log "Set scheduler to 'mq-deadline' for SSD: ${dev}"
    fi
done

# ============================================================
# PHASE 5: Boot Service Optimization
# ============================================================
log "Phase 5: Optimizing boot services..."

# Identify slow-starting services
log "Slowest boot services (top 10):"
systemd-analyze blame 2>/dev/null | head -10 | while read line; do
    time=$(echo "$line" | awk '{print $1}')
    service=$(echo "$line" | awk '{print $2}')
    if echo "$time" | grep -qE '[0-9]+(min|s|ms)$'; then
        if [[ "$time" == *"min"* ]] || [[ "$time" =~ ^[0-9]+[sm]$ && $(echo "$time" | tr -d 's') -gt 2 ]] || [[ "$time" =~ ^[0-9]+ms$ && $(echo "$time" | tr -d 'ms') -gt 500 ]]; then
            warn "Slow service detected: ${service} (${time})"
            log "  Consider disabling or delaying: ${service}"
        fi
    fi
done

# ============================================================
# PHASE 6: Desktop Environment Tweaks
# ============================================================
log "Phase 6: Desktop environment optimizations..."

# Reduce LXQt panel update frequency (if config exists)
if [ -f ~/.config/lxqt/panel.conf ]; then
    log "Reducing panel refresh rate..."
    sed -i 's/refresh-interval=[0-9]*/refresh-interval=1000/' ~/.config/lxqt/panel.conf 2>/dev/null || true
fi

# Disable Desktop effects if not using compositor
if ! command -v picom &>/dev/null && [ -f /etc/xdg/lxqt/session.conf ]; then
    log "Desktop effects already disabled (no picom detected)"
fi

# ============================================================
# PHASE 7: Network Optimizations
# ============================================================
log "Phase 7: Network stack tuning..."

# Limit DNS lookups (can slow down app launches)
if [ -f /etc/gai.conf ]; then
    sed -i 's/^#precedence ::ffff:0:0:0:0/precedence ::ffff:0:0:0:0/' /etc/gai.conf 2>/dev/null || true
    log "Prioritized IPv4 for faster DNS resolution"
fi

# ============================================================
# FINAL STATUS
# ============================================================
log ""
log "============================================================"
log "Optimization Complete!"
log "============================================================"
log ""
log "Apply changes:"
log "  1. Reboot: sudo reboot"
log "  2. After reboot, run: sudo ./liteos-bench.sh after"
log ""
log "Monitor with:"
log "  - free -m          (memory)"
log "  - zramctl          (ZRAM status)"
log "  - systemd-analyze  (boot time)"
log ""
log "To revert changes:"
log "  git checkout -- /etc/sysctl.d/99-liteos-optimize.conf"
log "  # Then re-enable any disabled services as needed"
