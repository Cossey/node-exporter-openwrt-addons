#!/bin/sh

# Info-style metrics (value=1) with key metadata as labels.
WAN_NETIF="wan"
WAN6_NETIF="wan6"
OUTFILE="/var/prometheus/network_info.prom"
TMPFILE="${OUTFILE}.tmp"

sanitize_label() {
	# Keep labels safe for Prometheus exposition.
	echo "$1" | tr '\n\t' '  '
}

emit_metric() {
	metric_name="$1"
	labels="$2"
	echo "${metric_name}{${labels}} 1" >> "$TMPFILE"
}

json_get_first() {
	json_data="$1"
	json_expr="$2"
	jsonfilter -s "$json_data" -e "$json_expr" 2>/dev/null | awk 'NR==1 {print; exit}'
}

json_get_all() {
	json_data="$1"
	json_expr="$2"
	jsonfilter -s "$json_data" -e "$json_expr" 2>/dev/null
}

json_get_len() {
	json_data="$1"
	json_expr="$2"
	json_len=$(json_get_first "$json_data" "$json_expr")
	case "$json_len" in
		''|*[!0-9]*) echo "0" ;;
		*) echo "$json_len" ;;
	esac
}

extract_route_field() {
	route_line="$1"
	field_name="$2"
	echo "$route_line" | awk -v field="$field_name" '{
		for (i = 1; i <= NF; i++) {
			if ($i == field) {
				print $(i + 1)
				exit
			}
		}
	}'
}

wan_status_json=$(ifstatus "$WAN_NETIF" 2>/dev/null)
wan6_status_json=$(ifstatus "$WAN6_NETIF" 2>/dev/null)

WAN_L3_DEV=$(json_get_first "$wan_status_json" '@.l3_device')
WAN6_L3_DEV=$(json_get_first "$wan6_status_json" '@.l3_device')

WAN_GW=""
WAN6_GW=""
WAN_DEF_ROUTE=""
WAN6_DEF_ROUTE=""

if [ -n "$WAN_L3_DEV" ]; then
	WAN_DEF_ROUTE=$(ip -4 route show default dev "$WAN_L3_DEV" 2>/dev/null | awk 'NR==1 {print $0}')
	WAN_GW=$(echo "$WAN_DEF_ROUTE" | awk '{print $3}')
fi
if [ -z "$WAN_GW" ]; then
	WAN_DEF_ROUTE=$(ip -4 route show default 2>/dev/null | awk 'NR==1 {print $0}')
	WAN_GW=$(echo "$WAN_DEF_ROUTE" | awk '{print $3}')
fi

if [ -n "$WAN6_L3_DEV" ]; then
	WAN6_DEF_ROUTE=$(ip -6 route show default dev "$WAN6_L3_DEV" 2>/dev/null | awk 'NR==1 {print $0}')
	WAN6_GW=$(echo "$WAN6_DEF_ROUTE" | awk '{print $3}')
fi
if [ -z "$WAN6_GW" ]; then
	WAN6_DEF_ROUTE=$(ip -6 route show default 2>/dev/null | awk 'NR==1 {print $0}')
	WAN6_GW=$(echo "$WAN6_DEF_ROUTE" | awk '{print $3}')
fi

[ -z "$WAN_GW" ] && WAN_GW="0.0.0.0"
[ -z "$WAN6_GW" ] && WAN6_GW="::"

> "$TMPFILE"

emit_metric "network_wan_gateway" "iface=\"$WAN_NETIF\",gateway=\"$(sanitize_label "$WAN_GW")\""
emit_metric "network_wan6_gateway" "iface=\"$WAN6_NETIF\",gateway=\"$(sanitize_label "$WAN6_GW")\""

WAN_DEF_DEV=$(extract_route_field "$WAN_DEF_ROUTE" "dev")
WAN_DEF_METRIC=$(extract_route_field "$WAN_DEF_ROUTE" "metric")
WAN6_DEF_DEV=$(extract_route_field "$WAN6_DEF_ROUTE" "dev")
WAN6_DEF_METRIC=$(extract_route_field "$WAN6_DEF_ROUTE" "metric")

[ -z "$WAN_DEF_DEV" ] && WAN_DEF_DEV="unknown"
[ -z "$WAN_DEF_METRIC" ] && WAN_DEF_METRIC="0"
[ -z "$WAN6_DEF_DEV" ] && WAN6_DEF_DEV="unknown"
[ -z "$WAN6_DEF_METRIC" ] && WAN6_DEF_METRIC="0"

emit_metric "network_default_route_info" "family=\"ipv4\",gateway=\"$(sanitize_label "$WAN_GW")\",dev=\"$(sanitize_label "$WAN_DEF_DEV")\",metric=\"$(sanitize_label "$WAN_DEF_METRIC")\""
emit_metric "network_default_route_info" "family=\"ipv6\",gateway=\"$(sanitize_label "$WAN6_GW")\",dev=\"$(sanitize_label "$WAN6_DEF_DEV")\",metric=\"$(sanitize_label "$WAN6_DEF_METRIC")\""

if [ -n "$wan_status_json" ]; then
	json_get_all "$wan_status_json" '@["dns-server"][*]' | while IFS= read -r dns_server; do
		if [ -n "$dns_server" ]; then
			emit_metric "network_wan_dns_server" "iface=\"$WAN_NETIF\",server=\"$(sanitize_label "$dns_server")\""
		fi
	done

	lease_lifetime=$(json_get_first "$wan_status_json" '@.data.leasetime')
	lease_remaining=$(json_get_first "$wan_status_json" '@.data.expires')
	if [ -z "$lease_remaining" ]; then
		lease_remaining=$(json_get_first "$wan_status_json" '@.data.remaining')
	fi

	if [ -n "$lease_lifetime" ] || [ -n "$lease_remaining" ]; then
		[ -z "$lease_lifetime" ] && lease_lifetime="unknown"
		[ -z "$lease_remaining" ] && lease_remaining="unknown"
		emit_metric "network_wan_lease_info" "iface=\"$WAN_NETIF\",lease_lifetime_sec=\"$(sanitize_label "$lease_lifetime")\",lease_remaining_sec=\"$(sanitize_label "$lease_remaining")\""
	fi

	v4_len=$(json_get_len "$wan_status_json" '@["ipv4-address"][#]')
	i=0
	while [ "$i" -lt "$v4_len" ]; do
		v4_addr=$(json_get_first "$wan_status_json" "@[\"ipv4-address\"][${i}].address")
		v4_mask=$(json_get_first "$wan_status_json" "@[\"ipv4-address\"][${i}].mask")
		if [ -n "$v4_addr" ]; then
			emit_metric "network_wan_dhcp_ipv4" "iface=\"$WAN_NETIF\",address=\"$(sanitize_label "$v4_addr")\",prefix_len=\"$(sanitize_label "$v4_mask")\""
		fi
		i=$((i + 1))
	done
fi

if [ -n "$wan6_status_json" ]; then
	v6_len=$(json_get_len "$wan6_status_json" '@["ipv6-address"][#]')
	i=0
	while [ "$i" -lt "$v6_len" ]; do
		v6_addr=$(json_get_first "$wan6_status_json" "@[\"ipv6-address\"][${i}].address")
		v6_mask=$(json_get_first "$wan6_status_json" "@[\"ipv6-address\"][${i}].mask")
		if [ -n "$v6_addr" ]; then
			emit_metric "network_wan6_ipv6_address" "iface=\"$WAN6_NETIF\",address=\"$(sanitize_label "$v6_addr")\",prefix_len=\"$(sanitize_label "$v6_mask")\""
		fi
		i=$((i + 1))
	done

	pd_len=$(json_get_len "$wan6_status_json" '@["ipv6-prefix"][#]')
	i=0
	while [ "$i" -lt "$pd_len" ]; do
		pd_prefix=$(json_get_first "$wan6_status_json" "@[\"ipv6-prefix\"][${i}].address")
		pd_mask=$(json_get_first "$wan6_status_json" "@[\"ipv6-prefix\"][${i}].mask")
		pd_preferred=$(json_get_first "$wan6_status_json" "@[\"ipv6-prefix\"][${i}].preferred")
		pd_valid=$(json_get_first "$wan6_status_json" "@[\"ipv6-prefix\"][${i}].valid")
		if [ -n "$pd_prefix" ]; then
			emit_metric "network_wan6_prefix_delegation" "iface=\"$WAN6_NETIF\",prefix=\"$(sanitize_label "$pd_prefix")\",prefix_len=\"$(sanitize_label "$pd_mask")\""
			[ -z "$pd_preferred" ] && pd_preferred="unknown"
			[ -z "$pd_valid" ] && pd_valid="unknown"
			emit_metric "network_wan6_prefix_assignment" "iface=\"$WAN6_NETIF\",prefix=\"$(sanitize_label "$pd_prefix")\",prefix_len=\"$(sanitize_label "$pd_mask")\",preferred_lft=\"$(sanitize_label "$pd_preferred")\",valid_lft=\"$(sanitize_label "$pd_valid")\""
		fi
		i=$((i + 1))
	done
fi

mv "$TMPFILE" "$OUTFILE"
