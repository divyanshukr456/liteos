#!/bin/bash
# LiteOS Performance Benchmark Suite
# Phase 11 — Measure & optimize LiteOS on target hardware
# Target: Intel Core i3 2nd Gen, 2GB RAM, 128GB HDD, Intel iGPU
#
# Usage: sudo ./liteos-bench.sh [before|after]
# Run "before" after fresh boot, "after" post-optimization

set -euo pipefail

REPORT_DIR="/var/log/liteos-bench"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)
MODE="${1:-full}"
RESULTS_FILE="${REPORT_DIR}/results-${MODE}-${TIMESTAMP}.txt"
SUMMARY_FILE="${REPORT_DIR}/summary-${TIMESTAMP}.txt"

mkdir -p "$REPORT_DIR"

# Colors for terminal output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log() {
    echo -e "${BLUE}[INFO]${NC} $1" | tee -a "$RESULTS_FILE"
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $1" | tee -a "$RESULTS_FILE"
}

pass() {
    echo -e "${GREEN}[PASS]${NC} $1" | tee -a "$RESULTS_FILE"
}

fail() {
    echo -e "${RED}[FAIL]${NC} $1" | tee -a "$RESULTS_FILE"
}

section() {
    echo "" | tee -a "$RESULTS_FILE"
    echo "========================================" | tee -a "$RESULTS_FILE"
    echo "  $1" | tee -a "$RESULTS_FILE"
    echo "========================================" | tee -a "$RESULTS_FILE"
}

# ============================================================
# PRELIMINARY SYSTEM INFO
# ============================================================
system_info() {
    section "System Information"
    log "Hostname: $(hostname)"
    log "Kernel: $(uname -r)"
    log "CPU: $(lscpu | grep 'Model name' | sed 's/.*: //')"
    log "Cores: $(nproc)"
    log "RAM Total: $(grep MemTotal /proc/meminfo | awk '{print $2, $3}')"
    log "CPU Model ID: $(grep 'model name' /proc/cpuinfo | head -1 | cut -d: -f2)"
    log "Architecture: $(uname -m)"

    # Check if running on bare metal or VM
    if systemd-detect-virt --vm 2>/dev/null; then
        warn "Running in virtual machine — results may not reflect real hardware"
    fi

    echo "" >> "$RESULTS_FILE"
}

# ============================================================
# 1. IDLE RAM USAGE
# ============================================================
measure_idle_ram() {
    section "1. Idle RAM Usage"
    log "Waiting 120 seconds for system to stabilize..."
    sleep 120

    log "Memory status:"
    free -m | tee -a "$RESULTS_FILE"

    log "Detailed memory info:"
    grep -E 'MemTotal|MemFree|MemAvailable|Buffers|Cached|SwapTotal|SwapFree|Active|Inactive' /proc/meminfo | tee -a "$RESULTS_FILE"

    # Top memory consumers
    log "Top 10 memory-consuming processes:"
    ps aux --sort=-%mem | head -11 | tee -a "$RESULTS_FILE"

    # Record values for later comparison
    MEM_USED_KB=$(grep MemAvailable /proc/meminfo | awk '{print $2}')
    MEM_TOTAL_KB=$(grep MemTotal /proc/meminfo | awk '{print $2}')
    MEM_USED_MB=$(( (MEM_TOTAL_KB - MEM_USED_KB) / 1024 ))

    log "Effective idle RAM usage: ${MEM_USED_MB} MB"
    echo "IDLE_RAM_MB=${MEM_USED_MB}" >> "${RESULTS_FILE}.env"

    # Target check
    if [ "$MEM_USED_MB" -lt 450 ]; then
        pass "Idle RAM under 450MB target (${MEM_USED_MB} MB)"
    elif [ "$MEM_USED_MB" -lt 600 ]; then
        warn "Idle RAM slightly above target (${MEM_USED_MB} MB), acceptable"
    else
        fail "Idle RAM too high (${MEM_USED_MB} MB), optimization needed"
    fi
}

# ============================================================
# 2. IDLE CPU USAGE
# ============================================================
measure_idle_cpu() {
    section "2. Idle CPU Usage"
    log "Sampling CPU usage over 30 seconds..."

    # Record idle time multiple times
    local total_idle=0
    local iterations=3
    local iter_delay=10

    for i in $(seq 1 $iterations); do
        log "Sample $i/$iterations..."

        # Get initial and final CPU stats
        local start_idle=$(awk '/^cpu / {print $5}' /proc/stat)
        local start_total=$(awk '/^cpu / {print $1+$2+$3+$4+$5+$6+$7+$8}' /proc/stat)

        sleep $iter_delay

        local end_idle=$(awk '/^cpu / {print $5}' /proc/stat)
        local end_total=$(awk '/^cpu / {print $1+$2+$3+$4+$5+$6+$7+$8}' /proc/stat)

        local idle_delta=$((end_idle - start_idle))
        local total_delta=$((end_total - start_total))
        local idle_percent=$((idle_delta * 100 / total_delta))
        local cpu_percent=$((100 - idle_percent))

        log "CPU idle: ${idle_percent}%, used: ${cpu_percent}% (over ${iter_delay}s)"
        total_idle=$((total_idle + idle_percent))
    done

    local avg_idle=$((total_idle / iterations))
    local avg_cpu=$((100 - avg_idle))

    log "Average idle CPU: ${avg_idle}% (used: ${avg_cpu}%)"
    echo "IDLE_CPU_PERCENT=${avg_cpu}" >> "${RESULTS_FILE}.env"

    # List processes consuming CPU
    log "Top CPU-consuming processes:"
    ps aux --sort=-%cpu | head -11 | tee -a "$RESULTS_FILE"

    # Check for runaway processes
    local high_cpu_count=$(ps aux | awk '$3 > 5.0 {print}' | wc -l)
    if [ "$high_cpu_count" -gt 2 ]; then
        warn "${high_cpu_count} processes using >5% CPU at idle"
    else
        pass "No excessive CPU usage at idle"
    fi
}

# ============================================================
# 3. BOOT TIME
# ============================================================
measure_boot_time() {
    section "3. Boot Time Measurement"

    # Read from journal if available
    if command -v systemd-analyze &>/dev/null; then
        log "Systemd analyze boot time:"
        systemd-analyze | tee -a "$RESULTS_FILE"

        log "Top 10 longest boot services:"
        systemd-analyze blame 2>/dev/null | head -10 | tee -a "$RESULTS_FILE"

        log "Critical chain (time after unit starts):"
        systemd-analyze critical-chain 2>/dev/null | head -20 | tee -a "$RESULTS_FILE"
    fi

    # Try to get previous boot time from journal
    log "Previous boot analysis:"
    journalctl _BOOT_ID=$(journalctl --list-boots -1 -o json 2>/dev/null | jq -r '.[0]."boot-id"' 2>/dev/null || echo "") --timezone='::local' -n 3 2>/dev/null || true

    # Calculate from uptime as fallback
    local uptime_seconds=$(awk '{print $1}' /proc/uptime)
    log "Current uptime: ${uptime_seconds} seconds"

    # Try to get boot timestamp from last boot
    local last_boot=$(journalctl --list-boots 2>/dev/null | tail -1)
    log "Last boot entry: ${last_boot:-unknown}"
}

# ============================================================
# 4. DESKTOP STARTUP TIME
# ============================================================
measure_desktop_startup() {
    section "4. Desktop Startup Time"

    if command -v lxqt-session &>/dev/null; then
        log "Desktop environment: LXQt"

        # Check if we can time session startup
        local lxqt_version=$(lxqt-session --version 2>/dev/null || echo "unknown")
        log "LXQt version: ${lxqt_version}"

        # Count autostart items
        local auto_count=$(find /etc/xdg/autostart ~/.config/autostart 2>/dev/null | wc -l)
        log "Autostart entries: ${auto_count}"
        find /etc/xdg/autostart ~/.config/autostart -name "*.desktop" 2>/dev/null | sort | while read f; do
            log "  - $(basename "$f" .desktop)"
        done
    fi

    # Check LightDM login time from logs
    log "LightDM session timing:"
    journalctl -u lightdm --since "10 minutes ago" 2>/dev/null | grep -iE '(session opened|session closed|login)' | tail -5 || true
}

# ============================================================
# 5. APPLICATION LAUNCH TIME
# ============================================================
measure_app_launch_times() {
    section "5. Application Launch Times"

    local apps=(
        "xed:QTerminal"
        "falkon:Falkon Browser"
        "featherpad:FeatherPad"
        "pcmanfm-qt:PCManFM-QT"
        "thunar:Thunar File Manager"
    )

    log "Timing application launches (3 iterations each)..."

    for app_cmd in "${apps[@]}"; do
        local cmd="${app_cmd%%:*}"
        local name="${app_cmd##*:}"

        if command -v "$cmd" &>/dev/null; then
            log "--- Testing: ${name} (${cmd}) ---"

            local total_time=0
            for i in 1 2 3; do
                # Use /usr/bin/time to measure
                local elapsed=$({ time $cmd --display :999 2>/dev/null || timeout 5 $cmd --help >/dev/null 2>&1 || timeout 3 $cmd --version 2>/dev/null || true; } 2>&1 | awk '/real/ {print $2}')

                if [[ "$elapsed" =~ ^[0-9] ]]; then
                    total_time=$(echo "$total_time $elapsed" | awk '{printf "%.3f", $1+$2}')
                    log "  Run ${i}: ${elapsed}s"
                else
                    # Fallback: use bash time
                    local start=$(date +%s%N)
                    timeout 3 $cmd --version >/dev/null 2>&1 || true
                    local end=$(date +%s%N)
                    local diff=$(( (end - start) / 1000000 ))
                    local sec=$(echo "scale=3; $diff / 1000" | awk '{printf "%.3f", $1}')
                    total_time=$(awk "BEGIN {printf \"%.3f\", $total_time + $sec}")
                    log "  Run ${i}: ${sec}s"
                fi
            done

            local avg=$(echo "$total_time" | awk '{printf "%.3f", $1/3}')
            log "  Average launch time: ${avg}s"
        else
            log "  Skipped: ${name} (not found)"
        fi
    done
}

# ============================================================
# 6. SWAP USAGE
# ============================================================
measure_swap_usage() {
    section "6. Swap Usage Analysis"

    log "Swap configuration:"
    swapon --show 2>/dev/null || log "  No swap devices active"

    log "Swap memory info:"
    grep -E 'SwapTotal|SwapFree' /proc/meminfo | tee -a "$RESULTS_FILE"

    # ZRAM specific
    log "ZRAM status:"
    if command -v zramctl &>/dev/null; then
        zramctl | tee -a "$RESULTS_FILE"
    else
        log "  zramctl not available"
    fi

    # Check if zram is configured
    if lsmod 2>/dev/null | grep -q zram; then
        local zram_size=$(cat /sys/block/zram0/mm_stat 2>/dev/null | awk '{printf "compressed: %sB, orig: %sB, limit: %sB", $1, $2, $4}' || echo "unknown")
        log "  ZRAM block device: ${zram_size}"
    fi

    local swap_used_kb=$(grep 'SwapTotal' /proc/meminfo | awk '{print $2}')
    local swap_free_kb=$(grep 'SwapFree' /proc/meminfo | awk '{print $2}')
    local swap_actual_used=$(( (swap_used_kb - swap_free_kb) / 1024 ))

    log "Swap used: ${swap_actual_used} MB of ${swap_used_kb} MB total"
    echo "SWAP_USED_MB=${swap_actual_used}" >> "${RESULTS_FILE}.env"
    echo "SWAP_TOTAL_MB=${swap_used_kb}" >> "${RESULTS_FILE}.env"
}

# ============================================================
# 7. ZRAM USAGE
# ============================================================
measure_zram_usage() {
    section "7. ZRAM Usage"

    log "Checking ZRAM configuration and usage..."

    # Check kernel module
    if lsmod 2>/dev/null | grep -q zram; then
        pass "ZRAM kernel module loaded"
    else
        warn "ZRAM kernel module NOT loaded"
    fi

    # Check block device
    if [ -b /dev/zram0 ]; then
        pass "ZRAM block device exists"

        log "ZRAM device details:"
        cat /sys/block/zram0/compress_algorithm 2>/dev/null | tee -a "$RESULTS_FILE" || true
        cat /sys/block/zram0/disksize 2>/dev/null | tee -a "$RESULTS_FILE" || true

        if [ -f /sys/block/zram0/mm_stat ]; then
            log "ZRAM memory statistics:"
            local mem_eff=$(cat /sys/block/zram0/mm_stat)
            log "  Raw: ${mem_eff}"

            # Parse zram stats
            local orig_size=$(echo "$mem_eff" | awk '{print $2}')
            local comp_size=$(echo "$mem_eff" | awk '{print $1}')
            local mem_used=$(echo "$mem_eff" | awk '{print $3}')
            local max_comp=$(echo "$mem_eff" | awk '{print $4}')

            log "  Original size: $((orig_size / 1024 / 1024)) MB"
            log "  Compressed size: $((comp_size / 1024 / 1024)) MB"
            log "  Memory used: $((mem_used / 1024 / 1024)) MB"
            log "  Max compressed: $((max_comp / 1024 / 1024)) MB"

            if [ "$orig_size" -gt 0 ]; then
                local ratio=$(echo "$orig_size $comp_size" | awk '{printf "%.2f", $1/$2}')
                log "  Compression ratio: ${ratio}:1"
            fi
        fi
    else
        warn "ZRAM block device /dev/zram0 not found"
    fi

    # Check zramswap service
    if systemctl is-active zramswap@zram0.service &>/dev/null; then
        pass "zramswap service is active"
    else
        log "  zramswap service status: $(systemctl is-active zramswap@zram0.service 2>/dev/null || echo 'inactive')"
    fi
}

# ============================================================
# 8. DISK READ/WRITE PERFORMANCE
# ============================================================
measure_disk_performance() {
    section "8. Disk Read/Write Performance"

    local disk_device=$(lsblk -d -n -o NAME,ROTA 2>/dev/null | grep " 1$" | head -1 | awk '{print $1}' || echo "sda")

    log "Testing disk: /dev/${disk_device} ($(lsblk -d -n -o TYPE,SIZE /dev/${disk_device} 2>/dev/null || echo "unknown"))"

    # Determine if HDD or SSD
    local rotational=$(cat /sys/block/${disk_device}/queue/rotational 2>/dev/null || echo "1")
    if [ "$rotational" = "1" ]; then
        log "Disk type: HDD (spinning)"
    else
        log "Disk type: SSD"
    fi

    # Disk scheduler
    local scheduler=$(cat /sys/block/${disk_device}/queue/scheduler 2>/dev/null || echo "unknown")
    log "I/O Scheduler: ${scheduler}"

    # Sequential read with hdparm
    log ""
    log "Sequential Read Test (hdparm):"
    if command -v hdparm &>/dev/null && [ -w "/dev/${disk_device}" ]; then
        local read_result=$(sudo hdparm -t "/dev/${disk_device}" 2>&1 || echo "Failed")
        log "${read_result}"
    else
        warn "Cannot run hdparm (need root or device not writable)"
    fi

    # Sequential write test
    log ""
    log "Sequential Write Test (dd):"
    local write_test_file="/tmp/bench_write_test.$$"
    if [ -w "/tmp" ]; then
        dd if=/dev/zero of="${write_test_file}" bs=1M count=256 conv=fdatasync 2>&1 | tail -1 | tee -a "$RESULTS_FILE"
        rm -f "${write_test_file}"
    fi

    # Random I/O test with fio if available
    log ""
    log "Random I/O Test (fio) - requires fio package:"
    if command -v fio &>/dev/null; then
        local fio_result=$(sudo fio --name=randread --ioengine=posixaio --direct=1 --bs=4k --numjobs=4 \
            --size=256M --runtime=10 --rw=randread --group_reporting --output-format=json 2>/dev/null || echo "{}")
        local iops=$(echo "$fio_result" | jq '.jobs[0].read.iops // 0' 2>/dev/null || echo "0")
        local bw=$(echo "$fio_result" | jq '.jobs[0].read.bwind_k_bssum // 0' 2>/dev/null || echo "0")
        log "  Random Read IOPS: ${iops}"
        log "  Random Read BW: ${bw} KB/s"
    else
        warn "fio not installed — install with: sudo apt install fio"
    fi

    # Mount options check
    log ""
    log "Mount options for root filesystem:"
    findmnt / -o SOURCE,TARGET,FSTYPE,OPTIONS 2>/dev/null | tee -a "$RESULTS_FILE"

    local mount_opts=$(findmnt / -no OPTIONS 2>/dev/null || echo "")
    echo "DISK_DEVICE=${disk_device}" >> "${RESULTS_FILE}.env"
    echo "DISK_SCHEDULER=${scheduler}" >> "${RESULTS_FILE}.env"
    echo "DISK_MOUNT_OPTS=${mount_opts}" >> "${RESULTS_FILE}.env"
}

# ============================================================
# 9. BROWSER MEMORY CONSUMPTION
# ============================================================
measure_browser_memory() {
    section "9. Browser Memory Consumption"

    log "Testing Firefox memory usage..."

    # Check if Firefox is installed
    if ! command -v firefox &>/dev/null; then
        log "Firefox not installed, testing Falkon..."
        if ! command -v falkon &>/dev/null; then
            warn "No browser installed"
            return
        fi
        local browser="falkon"
        log "Browser: Falkon"
    else
        local browser="firefox"
        log "Browser: Firefox"
    fi

    log "Browser binary: $(which ${browser})"
    log "Version: $($browser --version 2>/dev/null || $browser -v 2>/dev/null || echo 'unknown')"

    # Test with about:blank or equivalent
    log ""
    log "Launching browser and measuring memory..."

    # For Firefox, use --headless mode to avoid display issues
    local start_time=$(date +%s)

    if [ "$browser" = "firefox" ]; then
        # Start Firefox headless
        $browser --headless --no-remote "about:blank" &
        local firefox_pid=$!
        sleep 5  # Wait for initialization

        # Measure RSS
        local rss=$(ps -p $firefox_pid -o rss= 2>/dev/null | tr -d ' ')
        if [ -n "$rss" ]; then
            local rss_mb=$((rss / 1024))
            log "Firefox base memory (about:blank): ${rss_mb} MB RSS"
        fi

        # Stop Firefox
        kill $firefox_pid 2>/dev/null || true
        wait $firefox_pid 2>/dev/null || true

    elif [ "$browser" = "falkon" ]; then
        # For Falkon, we can't easily test headless without display
        log "Falkon requires X11 display for measurement"
        log "Consider running: $browser about:blank then check memory with top/htop"
    fi

    echo "BROWSER_TESTED=${browser}" >> "${RESULTS_FILE}.env"
}

# ============================================================
# 10. MULTITASKING RESPONSIVENESS
# ============================================================
measure_multitasking() {
    section "10. Multitasking Responsiveness"

    log "Simulating multitasking workload..."

    # Check current load average
    local load_avg=$(cat /proc/loadavg)
    log "Current load average: ${load_avg}"

    # Check number of running processes
    local proc_count=$(ps aux | wc -l)
    log "Running processes: ${proc_count}"

    # System responsiveness test via sysbench if available
    log ""
    log "System CPU stress test (brief, 10 seconds)..."

    if command -v sysbench &>/dev/null; then
        sysbench cpu --threads=2 --time=5 run 2>&1 | tee -a "$RESULTS_FILE"
    else
        warn "sysbench not installed — install with: sudo apt install sysbench"
        log "Alternative: manual CPU load test available"
    fi

    # Check CPU frequency scaling
    log ""
    log "CPU Frequency Scaling:"
    for cpu in /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq; do
        local freq=$(cat "$cpu" 2>/dev/null || echo "0")
        local governor=$(dirname "$cpu" | xargs dirname | xargs dirname)/cpufreq/scaling_governor
        local gov_val=$(cat "$governor" 2>/dev/null || echo "unknown")
        log "  CPU: $(basename $(dirname $(dirname $cpu))) — ${freq} Hz, governor: ${gov_val}"
    done

    # Test I/O under load
    log ""
    log "I/O latency test (simple):"
    local start_ns=$(date +%s%N)
    dd if=/dev/zero of=/tmp/io_testfile bs=4k count=1024 2>/dev/null
    local end_ns=$(date +%s%N)
    local io_time=$(( (end_ns - start_ns) / 1000000 ))
    rm -f /tmp/io_testfile
    log "  4MB sequential write: ${io_time} ms"

    echo "LOAD_AVG=${load_avg}" >> "${RESULTS_FILE}.env"
    echo "PROC_COUNT=${proc_count}" >> "${RESULTS_FILE}.env"
}

# ============================================================
# OPTIMIZATION RECOMMENDATIONS
# ============================================================
analyze_and_recommend() {
    section "Analysis & Recommendations"

    log "Reading benchmark data..."

    # Source results if available
    if [ -f "${RESULTS_FILE}.env" ]; then
        source "${RESULTS_FILE}.env"
    fi

    log ""
    log "=== MEMORY ANALYSIS ==="
    if [ -n "${IDLE_RAM_MB:-}" ]; then
        log "Idle RAM used: ${IDLE_RAM_MB} MB"
        if [ "$IDLE_RAM_MB" -gt 600 ]; then
            log "RECOMMENDATION: Consider removing unnecessary services/packages"
            log "  - Disable unused systemd services: sudo systemctl disable <service>"
            log "  - Reduce autostart applications"
            log "  - Switch to lighter alternatives (e.g., Falkon instead of Firefox)"
        fi
    fi

    log ""
    log "=== SWAP/ZRAM ANALYSIS ==="
    if [ -n "${SWAP_USED_MB:-}" ] && [ -n "${SWAP_TOTAL_MB:-}" ]; then
        log "Swap used: ${SWAP_USED_MB} MB / ${SWAP_TOTAL_MB} MB"
        if [ "$SWAP_USED_MB" -gt 100 ]; then
            log "RECOMMENDATION: High swap usage indicates RAM pressure"
            log "  - Increase zram size: edit /etc/default/zramswap PERCENT=75"
            log "  - Enable earlyoom if not already active"
        fi
    fi

    log ""
    log "=== DISK ANALYSIS ==="
    if [ -n "${DISK_SCHEDULER:-}" ]; then
        log "Current scheduler: ${DISK_SCHEDULER}"
        if echo "${DISK_SCHEDULER}" | grep -q bfq; then
            log "GOOD: BFQ scheduler active (good for spinning disks)"
        elif echo "${DISK_SCHEDULER}" | grep -q mq-deadline; then
            log "GOOD: MQ-deadline scheduler active (good for SSDs)"
        else
            log "RECOMMENDATION: Consider setting scheduler"
            log "  - For HDD: sudo bash -c 'echo bfq > /sys/block/sda/queue/scheduler'"
            log "  - For SSD: sudo bash -c 'echo mq-deadline > /sys/block/sda/queue/scheduler'"
        fi
    fi

    log ""
    log "=== SERVICE ANALYSIS ==="
    log "Enabled systemd services (top by impact):"
    systemctl list-unit-files --type=service --state=enabled 2>/dev/null | \
        grep -vE '(systemd-|dbus|thermald|NetworkManager|polkit|udisks|accounts-daemon|power-button|logind)' | \
        head -20 | tee -a "$RESULTS_FILE"

    log ""
    log "=== TOP CPU SERVICES ==="
    log "Services with highest CPU usage at boot:"
    systemctl status --no-pager 2>/dev/null | head -50 || true
}

# ============================================================
# SUMMARY REPORT
# ============================================================
generate_summary() {
    section "SUMMARY REPORT"

    log "Benchmark Mode: ${MODE}"
    log "Date: $(date)"
    log "Host: $(hostname)"
    log "Kernel: $(uname -r)"

    log ""
    log "--- Key Metrics ---"
    log "Idle RAM Usage:     ${IDLE_RAM_MB:-N/A} MB"
    log "Idle CPU Usage:     ${IDLE_CPU_PERCENT:-N/A}%"
    log "Swap Used:          ${SWAP_USED_MB:-N/A} MB"
    log "Swap Total:         ${SWAP_TOTAL_MB:-N/A} MB"
    log "Load Average:       ${LOAD_AVG:-N/A}"
    log "Process Count:      ${PROC_COUNT:-N/A}"
    log "Disk Scheduler:     ${DISK_SCHEDULER:-N/A}"
    log "Browser Tested:     ${BROWSER_TESTED:-N/A}"

    log ""
    log "Full results saved to: ${RESULTS_FILE}"
    log "Environment vars saved to: ${RESULTS_FILE}.env"

    # Generate a human-readable summary
    cat > "${SUMMARY_FILE}" <<EOF
LiteOS Bench Summary — ${TIMESTAMP}
====================================

Target Hardware: Intel Core i3 2nd Gen, 2GB RAM, 128GB HDD, Intel iGPU

Metrics:
--------
Idle RAM Usage:     ${IDLE_RAM_MB:-N/A} MB
Idle CPU Usage:     ${IDLE_CPU_PERCENT:-N/A}%
Boot Time:          See detailed log
Desktop Startup:    See detailed log
App Launch Times:   See detailed log
Swap Used:          ${SWAP_USED_MB:-N/A} MB
ZRAM Active:        $(lsmod 2>/dev/null | grep zram && echo "YES" || echo "NO")
Disk Scheduler:     ${DISK_SCHEDULER:-N/A}
Browser Test:       ${BROWSER_TESTED:-N/A}
Multitasking Load:  ${LOAD_AVG:-N/A}

Files:
------
Detailed results: ${RESULTS_FILE}
Environment:      ${RESULTS_FILE}.env
This summary:     ${SUMMARY_FILE}

Notes:
------
$(if [ "${MODE}" = "before" ]; then echo "Run optimizations, then execute again with: sudo ./liteos-bench.sh after"; fi)
EOF

    log ""
    log "Summary written to: ${SUMMARY_FILE}"
}

# ============================================================
# MAIN EXECUTION
# ============================================================
main() {
    # Verify root
    if [ "$(id -u)" -ne 0 ]; then
        echo "This script must be run as root (sudo)"
        exit 1
    fi

    # Initialize results file
    echo "LiteOS Benchmark Report — ${MODE} — $(date)" > "$RESULTS_FILE"
    echo "Host: $(hostname)" >> "$RESULTS_FILE"
    echo "Kernel: $(uname -r)" >> "$RESULTS_FILE"
    echo "Date: $(date)" >> "$RESULTS_FILE"

    log "Starting LiteOS Performance Benchmark (${MODE})"
    log "Results will be saved to: ${RESULTS_FILE}"

    # Run measurements
    system_info
    measure_idle_ram
    measure_idle_cpu
    measure_boot_time
    measure_desktop_startup
    measure_app_launch_times
    measure_swap_usage
    measure_zram_usage
    measure_disk_performance
    measure_browser_memory
    measure_multitasking
    analyze_and_recommend
    generate_summary

    log ""
    log "Benchmark complete!"
    log "View summary: cat ${SUMMARY_FILE}"
    log "View full logs: less ${RESULTS_FILE}"
}

main "$@"
