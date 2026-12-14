# S6: Metric sources and their accuracy

> Now part of the MacBridgeLab package, see [`Lab/README.md`](../README.md). Commands written `mblab …` run the lab tool: `xcrun swift run --package-path Lab mblab …` from the repository root. Names were updated when the spikes were merged; the findings are as recorded.

- **Question:** Which macOS sources give correct CPU, memory, network, disk and power figures, defined the way Activity Monitor defines them, and what does sampling cost? (FR-05, docs 4.8–4.9, R-02, R-19)
- **Status:** **Passed** on Apple silicon (2026-12-13), including a side-by-side check against Activity Monitor (about 98% agreement). Intel Mac not tested (none available).

## Tool

`mblab metrics` (S6 commands of the lab tool):

| Command | What it does |
|---|---|
| `report` | Reads every metric from the agent's sources and compares each with Apple's tools at the same moment (`top`, `vm_stat`, `netstat`, `df`, `pmset`) |
| `loadtest` | Busies a known number of cores; allocates a known amount of random memory |
| `cost [s]` | CPU time per source, then the Balanced sampling schedule (docs 4.9) for *s* seconds |
| `watch` | Activity Monitor-style figures every 2 s, to compare by eye |

Reference tools are used only to check; the agent never runs them.

## Sources and definitions

| Metric | Source (Tier 1, ADR-018) | Definition |
|---|---|---|
| CPU % total and per core | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` | (user + nice + system) ÷ all ticks between two samples. Ticks are 32-bit and wrap: differences use wrapping subtraction. First sample after start: unavailable. |
| Core layout | `hw.perflevel0/1.logicalcpu` | Performance and efficiency cores (here 5 + 6) |
| Memory Used | `host_statistics64(HOST_VM_INFO64)`, page size from `host_page_size` | **App Memory** (anonymous − purgeable) + **Wired** + **Compressed** (pages held by the compressor), as in Activity Monitor. Cached files (file-backed + purgeable) are separate. |
| Memory pressure | `kern.memorystatus_vm_pressure_level` | 1 normal, 2 warning, 4 critical, as macOS reports it |
| Swap used | `vm.swapusage` | – |
| Network bytes | **Interface MIB**: `CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, <index>, IFDATA_GENERAL` | Full 64-bit `ifi_ibytes` / `ifi_obytes`; rate = difference ÷ interval |
| Disk capacity | `URLResourceValues`: total, available, available for important usage | "Available" matches `df`; "important usage" adds purgeable space, as Finder shows |
| Disk I/O | IOKit `IOBlockStorageDriver` → `Statistics` | Bytes read/written, summed over drives |
| Battery | `IOPSCopyPowerSourcesInfo` | current ÷ max capacity, charging, power source |
| Thermal | `ProcessInfo.thermalState` | nominal / fair / serious / critical |

## Results (MacBook, Apple silicon, 11 cores, 18 GB, macOS 26.7.3)

| Check | Result |
|---|---|
| CPU busy vs `top` over the same interval | **pass**: 42.6% vs 38.8% (`top` itself adds load; tolerance 10 points) |
| CPU with 2 busy threads on 11 cores | **pass**: 58.6% vs ≈ 61% expected; cores near 100% detected |
| App memory, wired, compressed vs `vm_stat` (idle and under load) | **pass**: within 0.2% |
| Our process grew by the allocated 512 MB of random data | **pass**: +512.3 MB |
| Network bytes vs `netstat` | **pass**: 49.41 GB / 9.42 GB, identical |
| Disk available vs `df` | **pass** |
| Battery vs `pmset` | **pass**: 95% / 95% |
| Sampling cost, Balanced profile, 60 s | **pass**: **0.145% of one core**, 9.4 MB resident (target < 0.5%, doc 1.8) |
| `mblab metrics watch` next to Activity Monitor (CPU System/User/Idle; Memory Used, App, Wired, Compressed, Pressure), checked by the user | **pass**: about 98% agreement. The remaining gap is expected: the two tools sample at different moments and over different intervals (Activity Monitor refreshes every few seconds), and round differently |

Cost of one read (CPU time): CPU 0.20 ms, memory 0.07 ms, network 0.38 ms, disk I/O 0.79 ms, battery 0.18 ms, **disk capacity 17–28 ms**.

## Findings

1. **`NET_RT_IFLIST2` counters are truncated to 32 bits.** Docs 4.8 named it as the 64-bit source. On macOS 26 its `if_data64` byte counters came back as the true value mod 2³² (53,034,514,616 read as 1,494,907,064), so they wrap every 4 GiB; R-19 would have happened anyway. The interface MIB (`IFMIB_IFDATA`) returns the full values and matches `netstat`. Docs 4.8 and R-19 are corrected.
2. **Disk capacity "for important usage" is expensive** (17–28 ms each). Read it only on the slow schedule (every 30–60 s, as 4.9 already says), never per second.
3. **A memory test must use incompressible data.** A block filled with one repeated byte compresses to almost nothing and never shows as app memory; random data does.
4. **The system's "Memory Used" can't be checked by allocating memory on a live Mac.** While 512 MB stayed resident in our process, the system total rose by only 42–180 MB because other apps' memory was compressed or released at the same time. Accuracy is shown instead by matching `vm_stat` under load and by our own footprint; matching Activity Monitor is your side-by-side check.
5. Swift 6 note: C globals such as `mach_task_self_` work as-is; a top-level mutable `var` in a command-line tool is main-actor-isolated.

## Steps for you

1. `mblab metrics watch`.
2. Open Activity Monitor. Compare the CPU tab's **System / User / Idle** and the Memory tab's **Memory Used, App Memory, Wired Memory, Compressed, Memory Pressure** with the lines printed every 2 s. Expect the same values within normal second-to-second movement.
3. Optional: `mblab metrics report` and `loadtest` (the load test briefly uses 2 cores and 512 MB).

## Decision

Sources and definitions above are adopted for `AgentMonitoring` (Phase 2), with the interface MIB for network counters. For Phase 2's exit criteria, accuracy is tested automatically against `vm_stat`/`netstat`/`df`/`pmset` and a known CPU load; the widget shows values as the agent reports them, with their capture time. Pending: an Intel Mac if one becomes available.
