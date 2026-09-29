# OpenWrt WiFi scanner textfile collector

This is the cron-driven shell/textfile implementation of the WiFi scan metrics also provided by `prometheus-node-exporter-lua-wifi-scanner/`. It scans configured OpenWrt radios and atomically writes the same `wifi_scan_*` metrics to `/var/prometheus/wifi_scan_metrics.prom` for `prometheus-node-exporter-lua-textfile`.

It is intended for OpenWrt devices such as Cisco Meraki MR42 and MR52 access points. A dedicated scan-only radio is recommended to avoid disrupting client service; when a configured radio has no interface, the script creates a temporary managed scanner interface.

## Requirements

- OpenWrt with `prometheus-node-exporter-lua` and `prometheus-node-exporter-lua-textfile`. The textfile module reads `/var/prometheus/wifi_scan_metrics.prom` and exposes its metrics through the node exporter.
- `iwinfo`, `iw`, `ip`, `uci`, `awk`, `sed`, and standard BusyBox shell utilities

## Installation

Copy the script to the router and make it executable:

```sh
cp wifi_scan_metrics.sh /etc/wifi_scan_metrics.sh
chmod +x /etc/wifi_scan_metrics.sh
```

Add the interface setting to the existing `main` section in `/etc/config/prometheus-node-exporter-lua`:

```text
config prometheus-node-exporter-lua 'main'
    option listen_interface 'lan'
    option listen_port '9100'
    option wifi_scanner_ifaces 'radio0,radio1'
```

Set this option to comma-separated OpenWrt radio names such as `radio0` or `radio0,radio1`. If unset, the script scans `radio0`. Each radio is resolved to its PHY; the first interface already on that PHY is reused. If none exists, the script creates a runtime managed interface named `pnescanN`, where `N` is the PHY number, and brings it up. It is not written to UCI and disappears when the wireless subsystem restarts. Because an existing interface is reused, scanning may briefly disrupt service on a client-serving radio.

The legacy configuration is also supported:

```text
# /etc/config/prometheus-node-exporter-lua-wifi-scanner
config settings 'settings'
    option ifaces 'radio0,radio1'
```

Run the script once to confirm that the interface names and output are correct:

```sh
/etc/wifi_scan_metrics.sh
cat /var/prometheus/wifi_scan_metrics.prom
```

Then add it to root's crontab with `crontab -e`:

```cron
* * * * * /etc/wifi_scan_metrics.sh
```

The script creates `/var/prometheus` when needed, writes to a process-specific temporary file, and renames it over the final `.prom` file only after all scans finish. A lock prevents overlapping cron runs.

## Exported metrics

Metric names and labels are retained from the Lua collector:

| Metric | Labels | Description |
| --- | --- | --- |
| `wifi_scan_total` | `iface` | Visible APs in the latest scan |
| `wifi_scan_essid_signal_dbm` | AP labels | Signal strength in dBm |
| `wifi_scan_essid_channel` | AP labels | WiFi channel number |
| `wifi_scan_essid_channel_frequency_mhz` | AP labels | Channel frequency in MHz |
| `wifi_scan_essid_bandwidth_mhz` | AP labels | Detected channel bandwidth in MHz |
| `wifi_scan_quality` | AP labels | Raw `iwinfo` quality value |
| `wifi_scan_quality_percent` | AP labels | Quality as a percentage |
| `wifi_scan_last_success_unix_timestamp` | `iface` | Time of the latest non-empty successful scan |

AP labels are `iface`, `essid`, and `bssid`, with `mode`, `band`, `encryption`, and `ht_secondary_offset` included when `iwinfo` reports them.

Unlike the Lua collector path, the textfile collector does not add a name prefix. The `.prom` file therefore uses the original `wifi_scan_*` names directly, matching the names declared by `wifi_scanner.lua`.

## Operational notes

- Active scanning on a client-serving radio may briefly disrupt service. Configure only the dedicated scanning interface.
- If a run is forcibly killed and later runs remain skipped, remove the stale lock directory with `rmdir /var/run/wifi_scan_metrics.lock`.
- The output file is on `/var`, so it is recreated after a reboot by the first cron run.
