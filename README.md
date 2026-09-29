# node-exporter-openwrt-addons

Prometheus metrics add-ons for OpenWrt.

## Network metrics

| Folder | Collector | Purpose |
| --- | --- | --- |
| [`pingmetrics/`](pingmetrics/README.md) | Shell scripts + textfile collector | Network latency, loss, and WAN information; requires `prometheus-node-exporter-lua-textfile` to read the generated `.prom` files |

## WiFi scan metrics

Both projects below collect the same WiFi scan metrics from visible access points. They differ in how the metrics reach Prometheus:

| Project | Collection method | Output |
| --- | --- | --- |
| [`prometheus-node-exporter-lua-wifi-scanner/`](prometheus-node-exporter-lua-wifi-scanner/README.md) | Lua collector loaded by `prometheus-node-exporter-lua` | Exposes scan metrics directly through the node exporter |
| [`wifi-scanner/`](wifi-scanner/README.md) | Cron-driven shell script using the textfile collector | Requires `prometheus-node-exporter-lua-textfile` to read the same `wifi_scan_*` metric family written atomically to `/var/prometheus/wifi_scan_metrics.prom` |

Both accept comma-separated OpenWrt radio names such as `radio0,radio1`, default to `radio0`, resolve each radio to its PHY, and reuse an interface already on that PHY. If the PHY has no interface, they create and bring up a runtime managed interface named `pnescanN` (`N` is the PHY number). This interface is not persisted in UCI and is removed when the wireless subsystem restarts. Scanning can briefly disrupt client service when a serving radio is used.

Choose the Lua project for direct exporter integration, or the shell project when cron and textfile collection fit the deployment better. Each project README has its own installation and configuration instructions.
