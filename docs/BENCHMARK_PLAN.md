# Phase 11: Benchmark & Optimize LiteOS

**Target Hardware:**
- CPU: Intel Core i3 2nd Generation (Sandy Bridge)
- RAM: 2 GB DDR3
- Storage: 128 GB HDD (5400 RPM typical)
- GPU: Intel HD Graphics 2000/3000 (integrated)

**Goal:** Achieve responsive daily use within hardware constraints, not chase unrealistic numbers.

---

## Benchmark Methodology

### When to Run

1. **Fresh Install**: Boot LiteOS, let it idle for 5 minutes, run `before` benchmark
2. **After Optimization**: Apply optimizations, reboot, run `after` benchmark
3. **Comparison**: Review both reports side-by-side

### Execution

```bash
# On target hardware (root required)
cd /path/to/liteos-kit
sudo ./benchmark/liteos-bench.sh before
# ... apply optimizations ...
sudo ./optimize/liteos-optimize.sh
sudo reboot
# After reboot...
sudo ./benchmark/liteos-bench.sh after
```

---

## Metrics Definition

### 1. Idle RAM Usage
- **What**: Memory consumed by the OS + desktop at rest (no user apps)
- **How**: `free -m` after 2 minutes of idle
- **Target**: < 450 MB used
- **Acceptable**: < 600 MB
- **Red Flag**: > 600 MB (investigate heavy services)

### 2. Idle CPU Usage
- **What**: Average CPU utilization when no user activity occurs
- **How**: Sample /proc/stat over 30 seconds
- **Target**: < 5% idle usage
- **Acceptable**: < 10%
- **Red Flag**: Sustained > 10% (runaway process or misconfigured service)

### 3. Boot Time
- **What**: Time from GRUB selection to usable desktop
- **How**: `systemd-analyze` + manual stopwatch verification
- **Target**: < 40 seconds
- **Acceptable**: < 60 seconds (HDD-bound systems vary widely)
- **Red Flag**: > 2 minutes (investigate failing services)

### 4. Desktop Startup Time
- **What**: Time from LightDM login to desktop ready
- **How**: LightDM session log timestamps
- **Target**: < 15 seconds after login prompt
- **Acceptable**: < 25 seconds

### 5. Application Launch Time
- **What**: Time from click to first visible frame
- **How**: `/usr/bin/time` or manual measurement
- **Apps tested**: Terminal, Browser, Text Editor, File Manager
- **Target**: < 3 seconds for lightweight apps
- **Acceptable**: < 5 seconds
- **Red Flag**: > 10 seconds (swap thrashing likely)

### 6. Swap Usage
- **What**: Amount of swap space actively used
- **How**: `swapon --show` + `/proc/meminfo`
- **Target**: Minimal (< 50 MB) during normal use
- **Note**: ZRAM swap is preferred over disk swap (much faster)

### 7. ZRAM Usage
- **What**: ZRAM compression stats and effectiveness
- **How**: `zramctl` + `/sys/block/zram0/mm_stat`
- **Target**: zram0 present with zstd algorithm
- **Verification**: `zramctl` shows active device with size ~60-75% RAM

### 8. Disk Read/Write Performance
- **What**: Sequential and random I/O throughput
- **How**: `hdparm -t` (read), `dd` (write), optional `fio` (random)
- **HDD Typical Range**: 60-110 MB/s sequential read
- **Target I/O Scheduler**: bfq for HDD (smooth desktop behavior)

### 9. Browser Memory Consumption
- **What**: RSS memory footprint of web browser
- **How**: Headless launch + RSS measurement
- **Firefox Expected**: 150-300 MB baseline (with optimizations)
- **Mitigation**: Tab unloading, reduced content processes

### 10. Multitasking Responsiveness
- **What**: System ability to handle concurrent tasks
- **How**: Load average, process count, brief CPU stress test
- **Target**: Load average < 2.0 on dual-core CPU
- **Test**: Opening browser + editor + terminal simultaneously

---

## Optimization Guidelines

### Safe Changes (Recommended)

| Change | Rationale | Risk |
|--------|-----------|------|
| Disable Avahi/CUPS/Bluetooth | Reduce background services | Low (reversible) |
| ZRAM at 75% | More compression buffer | Low |
| BFQ scheduler | Smooth I/O on HDD | None (already configured) |
| noatime mount option | Reduces HDD writes | Low |
| earlyoom at 6%/30% | Prevent hard freezes | Low |
| Preload (already installed) | learns app patterns | Low |

### Cautious Changes (Review First)

| Change | Rationale | Risk |
|--------|-----------|------|
| Disable thermald | May reduce thermal throttling | Medium (check temps) |
| Reduce journald limits | Free RAM (already set to 30/50MB) | Low |
| Disable IPv6 | Faster DNS resolution | Medium (depends on network) |

### Not Recommended

| Change | Why |
|--------|-----|
| Heavy GUI effects removal | Already minimal with LXQt + Openbox |
| Disabling NetworkManager | Breaks networking management |
| Aggressive swappiness reduction | ZRAM makes swappiness=100 safe |
| Removing libreoffice | User-installed on demand per docs |

---

## Expected Results for Target Hardware

Based on similar configurations (Core i3 2nd gen, 2GB RAM, HDD):

| Metric | Expected Range | Notes |
|--------|---------------|-------|
| Idle RAM | 350–500 MB | LXQt + Openbox efficient |
| Boot Time | 30–50 s | HDD-bound, varies by disk age |
| App Launch | 2–5 s | Depends on whether swapped |
| Browser (idle) | 150–250 MB | With our optimizations |
| Multitasking Load | < 1.5 avg | Manageable on dual-core |

---

## Deliverables

1. `benchmark/liteos-bench.sh` — Comprehensive benchmark script
2. `optimize/liteos-optimize.sh` — Safe post-benchmark optimizations
3. Reports in `/var/log/liteos-bench/` on target hardware
4. This document — methodology reference

---

## Notes

- All benchmarks require root for accurate I/O measurements
- Run `before` benchmark before making changes
- Reboot between before/after tests for clean state
- Real hardware results will vary from QEMU/emulator tests
- Do not compare against SSD-based systems (unfair disadvantage)
