#!/bin/sh

# WiFi scan metrics for the prometheus-node-exporter-lua textfile collector.
# Configure OpenWrt radio names through UCI (see README.md). If unset, radio0
# is scanned.

OUTFILE="${OUTFILE:-/var/prometheus/wifi_scan_metrics.prom}"
TMPFILE="${OUTFILE}.tmp.$$"
LOCKDIR="${LOCKDIR:-/var/run/wifi_scan_metrics.lock}"

cleanup() {
	rm -f "$TMPFILE" "${TMPFILE}.scan"
	rmdir "$LOCKDIR" 2>/dev/null
}

# A scan may take long enough to overlap the next cron invocation.
if ! mkdir "$LOCKDIR" 2>/dev/null; then
	exit 0
fi
trap cleanup EXIT HUP INT TERM

mkdir -p "${OUTFILE%/*}" || exit 1
: > "$TMPFILE" || exit 1

cat >> "$TMPFILE" <<'EOF'
# TYPE wifi_scan_total gauge
# TYPE wifi_scan_essid_signal_dbm gauge
# TYPE wifi_scan_essid_channel gauge
# TYPE wifi_scan_essid_channel_frequency_mhz gauge
# TYPE wifi_scan_essid_bandwidth_mhz gauge
# TYPE wifi_scan_quality gauge
# TYPE wifi_scan_quality_percent gauge
# TYPE wifi_scan_last_success_unix_timestamp gauge
EOF

get_config_radios() {
	configured=$(uci -q get prometheus-node-exporter-lua.main.wifi_scanner_ifaces 2>/dev/null)
	if [ -z "$configured" ]; then
		configured=$(uci -q get prometheus-node-exporter-lua-wifi-scanner.settings.ifaces 2>/dev/null)
	fi
	if [ -z "$configured" ]; then
		configured=radio0
	fi
	printf '%s\n' "$configured" | tr ',' '\n' | awk '
		{
			gsub(/^[[:space:]]+|[[:space:]]+$/, "")
			if ($0 != "") print
		}'
}

get_phy_for_radio() {
	radio=$1
	case "$radio" in
		radio[0-9]*) ;;
		*) return 1 ;;
	esac
	radio_num=${radio#radio}
	case "$radio_num" in
		''|*[!0-9]*) return 1 ;;
	esac

	iwinfo "$radio" info 2>/dev/null | awk '
		/PHY name:/ {
			sub(/^.*PHY name:[[:space:]]*/, "")
			if ($0 ~ /^phy[0-9]+$/) print
			exit
		}'
}

get_existing_iface_for_phy() {
	phy=$1
	iw dev 2>/dev/null | awk -v target="$phy" '
		/^phy#[0-9]+/ {
			current = $0
			sub(/^phy#/, "phy", current)
			next
		}
		current == target && /^[[:space:]]*Interface[[:space:]]+/ {
			sub(/^[[:space:]]*Interface[[:space:]]+/, "")
			print
			exit
		}'
}

get_scan_iface_for_radio() {
	radio=$1
	phy=$(get_phy_for_radio "$radio")
	[ -n "$phy" ] || return 1

	iface=$(get_existing_iface_for_phy "$phy")
	if [ -n "$iface" ]; then
		printf '%s\n' "$iface"
		return 0
	fi

	phy_num=${phy#phy}
	iface="pnescan${phy_num}"
	if ! iw phy "$phy" interface add "$iface" type managed 2>/dev/null; then
		return 1
	fi
	if ! ip link set "$iface" up 2>/dev/null; then
		iw dev "$iface" del 2>/dev/null
		return 1
	fi
	printf '%s\n' "$iface"
}

emit_scan_metrics() {
	iface=$1
	scanfile=$2

	awk -v iface="$iface" '
		function trim(value) {
			sub(/^[[:space:]]+/, "", value)
			sub(/[[:space:]]+$/, "", value)
			return value
		}

		function label_escape(value) {
			gsub(/\\/, "\\\\", value)
			gsub(/"/, "\\\"", value)
			gsub(/\r/, "", value)
			gsub(/\t/, " ", value)
			return value
		}

		function after_colon(value) {
			sub(/^[^:]*:[[:space:]]*/, "", value)
			return trim(value)
		}

		function first_number(value) {
			if (match(value, /-?[0-9]+([.][0-9]+)?/))
				return substr(value, RSTART, RLENGTH)
			return ""
		}

		function labels(    result) {
			result = "iface=\"" label_escape(iface) "\",essid=\"" label_escape(essid) "\",bssid=\"" label_escape(bssid) "\""
			if (mode != "") result = result ",mode=\"" label_escape(mode) "\""
			if (band != "") result = result ",band=\"" label_escape(band) "\""
			if (encryption != "") result = result ",encryption=\"" label_escape(encryption) "\""
			if (secondary != "") result = result ",ht_secondary_offset=\"" label_escape(secondary) "\""
			return result
		}

		function reset_ap() {
			bssid = essid = mode = band = encryption = secondary = ""
			signal = channel = frequency = bandwidth = quality = quality_max = ""
		}

		function emit_ap(    metric_labels, percent) {
			if (!in_ap) return
			metric_labels = labels()
			if (quality != "") {
				print "wifi_scan_quality{" metric_labels "} " quality
				if (quality_max + 0 > 0) {
					percent = (quality / quality_max) * 100
					printf "wifi_scan_quality_percent{%s} %.6g\n", metric_labels, percent
				}
			}
			if (signal != "" && signal <= 0 && signal >= -200)
				print "wifi_scan_essid_signal_dbm{" metric_labels "} " signal
			if (channel != "")
				print "wifi_scan_essid_channel{" metric_labels "} " channel
			if (frequency != "")
				print "wifi_scan_essid_channel_frequency_mhz{" metric_labels "} " frequency
			if (bandwidth != "")
				print "wifi_scan_essid_bandwidth_mhz{" metric_labels "} " bandwidth
			count++
		}

		BEGIN {
			count = 0
			reset_ap()
		}

		/Address:[[:space:]]*[[:xdigit:]:]+|BSSID:[[:space:]]*[[:xdigit:]:]+/ {
			emit_ap()
			reset_ap()
			in_ap = 1
			line = $0
			sub(/^.*(Address|BSSID):[[:space:]]*/, "", line)
			bssid = trim(line)
			next
		}

		{
			line = trim($0)
			if (!in_ap && line ~ /^(ESSID|SSID):/) {
				in_ap = 1
				reset_ap()
			}
			if (!in_ap) next

			if (line ~ /^(ESSID|SSID):/) {
				essid = after_colon(line)
				if (essid ~ /^".*"$/) {
					sub(/^"/, "", essid)
					sub(/"$/, "", essid)
				}
			}

			if (line ~ /^Mode:/) {
				value = after_colon(line)
				mode = value
				sub(/[[:space:]]+Channel:.*/, "", mode)
				mode = trim(mode)
			}

			if (line ~ /(^|[[:space:]])Channel:[[:space:]]*[0-9]+/) {
				value = line
				sub(/^.*Channel:[[:space:]]*/, "", value)
				channel = first_number(value)
			}

			if (line ~ /[Ss]ignal:[[:space:]]*-?[0-9]+[[:space:]]*dBm/) {
				value = line
				sub(/^.*[Ss]ignal:[[:space:]]*/, "", value)
				signal = first_number(value)
			}

			if (line ~ /Quality:[[:space:]]*[0-9]+\/[0-9]+/) {
				value = line
				sub(/^.*Quality:[[:space:]]*/, "", value)
				quality = value
				sub(/\/.*/, "", quality)
				quality = first_number(quality)
				quality_max = value
				sub(/^[^\/]*\//, "", quality_max)
				quality_max = first_number(quality_max)
			}

			if (line ~ /^Encryption:/)
				encryption = after_colon(line)
			if (line ~ /^Band:/)
				band = after_colon(line)

			if (line ~ /Secondary Channel Offset:/) {
				secondary = line
				sub(/^.*Secondary Channel Offset:[[:space:]]*/, "", secondary)
				secondary = trim(secondary)
				sub(/[[:space:]].*$/, "", secondary)
				if (bandwidth == "" && tolower(secondary) !~ /^(no|none)$/)
					bandwidth = 40
			}

			if (line ~ /\([0-9]+[[:space:]]*MHz\)/) {
				value = line
				sub(/^.*\(/, "", value)
				frequency = first_number(value)
			} else if (line ~ /Frequency:[[:space:]]*[0-9.]+[[:space:]]*GHz/) {
				value = line
				sub(/^.*Frequency:[[:space:]]*/, "", value)
				frequency = int((first_number(value) * 1000) + 0.5)
			} else if (line ~ /\([0-9.]+[[:space:]]*GHz\)/) {
				value = line
				sub(/^.*\(/, "", value)
				frequency = int((first_number(value) * 1000) + 0.5)
			}

			if (line ~ /(Channel Width|Width|Bandwidth):[[:space:]]*[0-9]+[[:space:]]*MHz/) {
				value = line
				sub(/^.*(Channel Width|Width|Bandwidth):[[:space:]]*/, "", value)
				bandwidth = first_number(value)
			} else if (line ~ /(HT|VHT|HE)[0-9]+/) {
				value = line
				sub(/^.*(HT|VHT|HE)/, "", value)
				bandwidth = first_number(value)
			}
		}

		END {
			emit_ap()
			print "wifi_scan_total{iface=\"" label_escape(iface) "\"} " count
		}
	' "$scanfile" >> "$TMPFILE"
}

RADIOS=$(get_config_radios)

for radio in $RADIOS; do
	[ -n "$radio" ] || continue
	iface=$(get_scan_iface_for_radio "$radio") || continue
	[ -n "$iface" ] || continue
	scanfile="${TMPFILE}.scan"
	: > "$scanfile" || exit 1

	if iwinfo "$iface" scan > "$scanfile" 2>/dev/null; then
		emit_scan_metrics "$iface" "$scanfile" || exit 1
		if [ -s "$scanfile" ]; then
			printf 'wifi_scan_last_success_unix_timestamp{iface="%s"} %s\n' \
				"$(printf '%s' "$iface" | sed 's/\\/\\\\/g; s/"/\\"/g')" "$(date +%s)" >> "$TMPFILE"
		fi
	else
		# Match the Lua collector: a failed scan still reports a zero AP total.
		printf 'wifi_scan_total{iface="%s"} 0\n' \
			"$(printf '%s' "$iface" | sed 's/\\/\\\\/g; s/"/\\"/g')" >> "$TMPFILE"
	fi

	rm -f "$scanfile"
done

mv "$TMPFILE" "$OUTFILE"
