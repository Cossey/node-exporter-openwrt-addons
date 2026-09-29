# pingmetrics

Cron-driven shell scripts for OpenWrt that expose network metrics for Prometheus via the textfile collector:

- `ping_metrics.sh` for ping latency/loss metrics
- `info_metrics.sh` for info-style metrics such as the WAN gateway

## Requirements

- OpenWrt with `prometheus-node-exporter-lua` and `prometheus-node-exporter-lua-textfile` installed. The textfile module reads the `.prom` files these scripts write under `/var/prometheus/` and exposes those metrics through the node exporter.
- Standard OpenWrt utilities: `ping`, `awk`, `grep`, `ip`, `ifstatus`, `jsonfilter`

## How it works

`ping_metrics.sh` runs every minute via cron. For each target it sends 5 ICMP pings with a 2-second timeout and records the average round-trip latency and packet loss percentage. Results are written atomically to `/var/prometheus/ping_metrics.prom` (via a `.tmp` swap) so the node exporter never reads a partial file.

`info_metrics.sh` writes info-style metrics to `/var/prometheus/network_info.prom`. It detects WAN/WAN6 gateways, default route details, WAN DNS servers, WAN DHCP lease metadata, WAN DHCP IPv4 address, WAN6 IPv6 addresses, and WAN6 delegated prefixes from OpenWrt interface status.

## Setup

1. Copy the script to the router:

```sh
cp ping_metrics.sh /etc/ping_metrics.sh
cp info_metrics.sh /etc/info_metrics.sh
chmod +x /etc/ping_metrics.sh
chmod +x /etc/info_metrics.sh
```

2. Create the output directory on boot. Add to `/etc/rc.local` (before the `exit 0` line):

```sh
mkdir -p /var/prometheus
```

3. Schedule the scripts to run every minute. Add to crontab (`crontab -e`):

```
* * * * * /etc/ping_metrics.sh
* * * * * /etc/info_metrics.sh
```

4. Ensure the `prometheus-node-exporter-lua-textfile` package is installed on the router; without it, the scripts still write `.prom` files but the node exporter will not read or expose them. The output path `/var/prometheus/` is hardcoded in the script and matches the default directory the textfile collector reads from.

## Configuration

Edit variables at the top of each script:

`ping_metrics.sh`

| Variable | Default | Description |
|----------|---------|-------------|
| `TARGETS` | `8.8.8.8 1.1.1.1 ...` | Space-separated list of IP addresses to ping |
| `OUTFILE` | `/var/prometheus/ping_metrics.prom` | Output path read by the textfile collector |

Example target list:

```sh
TARGETS="8.8.8.8 1.1.1.1"
```

`info_metrics.sh`

| Variable | Default | Description |
|----------|---------|-------------|
| `WAN_NETIF` | `wan` | OpenWrt network interface name for IPv4 WAN data |
| `WAN6_NETIF` | `wan6` | OpenWrt network interface name for IPv6 WAN data |
| `OUTFILE` | `/var/prometheus/network_info.prom` | Output path for info metrics |

## Exported metrics

| Metric | Type | Labels | Description |
|--------|------|--------|-------------|
| `network_ping_loss_percent` | gauge | `target` | Packet loss percentage (0–100) for the most recent ping run |
| `network_ping_latency_ms` | gauge | `target` | Average round-trip latency in milliseconds; `0` if all packets lost |
| `network_wan_gateway` | gauge | `iface`, `gateway` | Always `1`; label carries the detected IPv4 WAN default gateway IP (emitted by `info_metrics.sh`) |
| `network_wan6_gateway` | gauge | `iface`, `gateway` | Always `1`; label carries the detected IPv6 WAN default gateway IP |
| `network_default_route_info` | gauge | `family`, `gateway`, `dev`, `metric` | Always `1`; active default route details for IPv4 and IPv6 |
| `network_wan_dns_server` | gauge | `iface`, `server` | Always `1`; one metric per DNS server provided to WAN |
| `network_wan_lease_info` | gauge | `iface`, `lease_lifetime_sec`, `lease_remaining_sec` | Always `1`; WAN lease lifetime and remaining seconds (when available) |
| `network_wan_dhcp_ipv4` | gauge | `iface`, `address`, `prefix_len` | Always `1`; label carries IPv4 address/prefix assigned to WAN |
| `network_wan6_ipv6_address` | gauge | `iface`, `address`, `prefix_len` | Always `1`; one metric per WAN6 IPv6 address |
| `network_wan6_prefix_delegation` | gauge | `iface`, `prefix`, `prefix_len` | Always `1`; one metric per delegated IPv6 prefix |
| `network_wan6_prefix_assignment` | gauge | `iface`, `prefix`, `prefix_len`, `preferred_lft`, `valid_lft` | Always `1`; delegated prefix plus preferred/valid lifetimes when available |
