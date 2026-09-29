# node-exporter-openwrt-addons

Prometheus metrics add-ons for OpenWrt routers. Each sub-project lives in its own top-level folder and targets a specific collection mechanism.

## Repository Structure

| Folder | Mechanism | Description |
|--------|-----------|-------------|
| `pingmetrics/` | Textfile collector (shell) | Cron-driven shell script that pings a set of IP targets and writes `.prom` files to `/var/prometheus/` for `prometheus-node-exporter` to scrape |
| `prometheus-node-exporter-lua-wifi-scanner/` | Lua collector module | UCI-configurable Lua module loaded by `prometheus-node-exporter-lua` that scans visible APs via `iwinfo` and exposes per-AP metrics |

## Sub-project Conventions

### pingmetrics

- Entry point: `pingmetrics/ping_metrics.sh` — plain POSIX sh, no external dependencies beyond standard OpenWrt utilities (`ping`, `awk`, `grep`).
- Output file: `/var/prometheus/ping_metrics.prom` (written atomically via a `.tmp` swap).
- Setup requires: `mkdir -p /var/prometheus` in `rc.local` and a `* * * * *` crontab entry.
- Target list is a space-separated `TARGETS` variable at the top of the script — edit there, do not add CLI argument parsing.
- Metrics written: `network_ping_loss_percent{target="..."}` and `network_ping_latency_ms{target="..."}` (gauge, textfile format). The WAN gateway is reported as an info metric `network_wan_gateway{gateway="..."}` only — it is not pinged.
- No Makefile, no UCI config, no Lua. Keep it shell-only.

### prometheus-node-exporter-lua-wifi-scanner

- Lua collector at `files/usr/lib/lua/prometheus-collectors/wifi_scanner.lua`.
- Exports `collect()` (returns array of `{ name, value, labels }`) and `scrape(metric)` (iterates `collect()` and calls `metric(name, 'gauge', labels, value)`).
- UCI config path: `/etc/config/prometheus-node-exporter-lua` (preferred global config) or `/etc/config/prometheus-node-exporter-lua-wifi-scanner` (legacy per-package).
- UCI option `wifi_scanner_ifaces`: comma-separated interface names, or `auto` (default: auto-detect any interface whose name contains `scan`).
- Metric prefix: `wifi_scan_`. All metrics are gauges. See `README.md` for the full metric table.
- Uses `iwinfo` for scan data — no kernel module assumptions beyond what iwinfo requires.
- Build: standard OpenWrt `Makefile` installs the Lua file to `$(1)/usr/lib/lua/prometheus-collectors/` and config examples to `$(1)/etc/config/`.

## General Guidelines

- **No tests or fixtures by default.** Do not add test files or CI workflows unless explicitly requested.
- **No persistent debug logs.** Collectors and scripts must not write debug output to disk during normal operation.
- **Label cardinality.** Keep label sets small; avoid per-client or per-associated-station cardinality. Sanitize label strings (strip newlines and tabs).
- **New sub-projects** should follow the structure of `prometheus-node-exporter-lua-wifi-scanner`: package folder named `prometheus-node-exporter-lua-<name>`, Lua collector at the standard path, `Makefile`, and `README.md` documenting UCI options and exported metrics.
- **Atomic writes.** Shell scripts that write `.prom` files must write to a `.tmp` file and `mv` into place to avoid partial scrapes.
