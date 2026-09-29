# prometheus-node-exporter-lua-wifi-scanner

Lua collector implementation of the WiFi scan metrics also available through the cron/textfile project in `../wifi-scanner/`. It scans configured OpenWrt radios and exposes visible AP metrics via the `prometheus-node-exporter-lua` framework.

---

## 🔧 Requirements

- OpenWrt with `prometheus-node-exporter-lua` installed
- `iwinfo` command available on the device (used to query wireless scan results)
- `iw` and `ip` commands for resolving radios and managing runtime scanner interfaces
- A dedicated scan-only radio is recommended to avoid disrupting client service

---

## 🚀 Features

- Configurable list of OpenWrt radios to scan (UCI), defaulting to `radio0`
- Reuses an existing interface on each radio's PHY, or creates a runtime managed `pnescanN` interface if none exists
- Exposes per-visible-AP metrics (signal, channel) and scan counts

---

## 📦 Installation

### Manual (quick test)

```sh
# as root on OpenWrt
# Install the collector
cp files/usr/lib/lua/prometheus-collectors/wifi_scanner.lua /usr/lib/lua/prometheus-collectors/

# Preferred: install the global prometheus-node-exporter-lua example config
cp files/etc/config/prometheus-node-exporter-lua /etc/config/prometheus-node-exporter-lua

# (Optional) legacy package-specific example config
cp files/etc/config/prometheus-node-exporter-lua-wifi-scanner /etc/config/prometheus-node-exporter-lua-wifi-scanner

/etc/init.d/prometheus restart
```

> Note: the package `Makefile` in this repo installs the collector and the example UCI config when built as an OpenWrt package.

### Building/Packaging (OpenWrt)

1. Add this folder to your feeds or copy it into `package/` in your OpenWrt build tree.
2. Run `./scripts/feeds update -a && ./scripts/feeds install -a` if using feeds.
3. Build the package via `make package/prometheus-node-exporter-lua-wifi-scanner/compile V=s` and install the resulting ipk on the router.

---

## ⚙️ Configuration

**Preferred (global) config** — place options in the same `prometheus-node-exporter-lua` main UCI section so global settings and addon settings live together:

Example `/etc/config/prometheus-node-exporter-lua` (recommended):

```text
config prometheus-node-exporter-lua 'main'
    option listen_interface 'lan'
    option listen_port '9100'
    #option cert '/etc/uhttpd.crt'
    #option key '/etc/uhttpd.key'

    # Optional: OpenWrt radio names as a comma-separated list
    option wifi_scanner_ifaces 'radio0,radio1'
```

**Legacy / package-specific config (still supported)** — if you prefer a package-specific file the collector also reads:

```text
config settings 'settings'
  option ifaces 'radio0,radio1'
```

If neither configuration is present, the collector scans `radio0`. Each configured radio is resolved to its PHY. An existing interface on that PHY is reused; if none exists, the collector creates and brings up a runtime managed interface named `pnescanN`, where `N` is the PHY number. It is not written to UCI and disappears when the wireless subsystem restarts.

> Caution: Running active scans on a radio that serves clients can disrupt connectivity; prefer scanning-only radios.

---

## 📊 Exported metrics

| Metric | Type | Labels | Description |
| --- | ---: | --- | --- |
| `wifi_scan_total` | gauge | `iface` | Number of visible APs found by the most recent scan on `iface` |
| `wifi_scan_essid_signal_dbm` | gauge | `iface`, `essid`, `bssid` | Signal strength (dBm) of a visible AP |
| `wifi_scan_essid_channel` | gauge | `iface`, `essid`, `bssid` | Channel number of a visible AP |
| `wifi_scan_essid_channel_frequency_mhz` | gauge | `iface`, `essid`, `bssid` | Channel center frequency in MHz |
| `wifi_scan_essid_bandwidth_mhz` | gauge | `iface`, `essid`, `bssid` | Channel bandwidth in MHz (e.g., 20, 40, 80) |
| `wifi_scan_quality` | gauge | `iface`, `essid`, `bssid` | Raw quality value from iwinfo (e.g., 55/70 -> 55) |
| `wifi_scan_quality_percent` | gauge | `iface`, `essid`, `bssid` | Quality converted to percentage (0-100) |
| `wifi_scan_last_success_unix_timestamp` | gauge | `iface` | Unix timestamp when the last successful scan returned results |

**Labels added to per-AP metrics:** `mode`, `band`, `encryption`, `ht_secondary_offset` (in addition to `iface`, `essid`, `bssid`).

All metric names prefix with `node_` to match other node-exporter metrics.

---

## 🔍 Prometheus configuration example

If Prometheus already scrapes your node exporter, no special Prometheus config is required — the collector's metrics will appear with other node exporter metrics. If you need an example job:

```yaml
scrape_configs:
  - job_name: 'openwrt-node'
    static_configs:
      - targets: ['your-router.local:9100']
    metrics_path: /metrics
```

You can then filter the WiFi metrics in PromQL or Grafana dashboards.

---

## 🧪 Local testing policy

This repository intentionally omits unit tests and fixtures by default. Add local testing artifacts only on explicit request.

---

## 🛠️ Development notes

- Collector code: `files/usr/lib/lua/prometheus-collectors/wifi_scanner.lua`
- No test artifacts or fixtures are included in this repository by policy.
- The collector reads UCI via `uci get` (via shell). If you need to validate parsing locally, do so with ad-hoc scripts on a device.

---

## ⚠️ Troubleshooting

- `iwinfo` scan may require root and can take several seconds per interface.
- Prefer dedicated scan radios; misconfiguring a serving radio may interrupt client connectivity.
- If you see no metrics, check provider logs and ensure the `prometheus` service is restarted after installing the collector.

---

## Contributing

Contributions are welcome. Open an issue describing the feature or bug, then create a branch and a PR. Tests are optional and not required by default.

---

## License: BSD 3-Clause
