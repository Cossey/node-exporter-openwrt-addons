#!/bin/sh

TARGETS="8.8.8.8 1.1.1.1 118.148.12.10 75.2.0.1 4.2.2.2 35.197.160.0"
OUTFILE="/var/prometheus/ping_metrics.prom"
TMPFILE="${OUTFILE}.tmp"

> $TMPFILE

for target in $TARGETS; do
    result=$(ping -c 5 -W 2 $target 2>&1)
    
    loss=$(echo "$result" | grep -oE '[0-9]+% packet loss' | grep -oE '[0-9]+')
    avg=$(echo "$result" | grep -oE 'min/avg/max[^=]*= [0-9.]+/[0-9.]+' | grep -oE '[0-9.]+/[0-9.]+$' | cut -d'/' -f2)
    
    [ -z "$loss" ] && loss=100
    [ -z "$avg" ] && avg=0

    echo "network_ping_loss_percent{target=\"$target\"} $loss" >> $TMPFILE
    echo "network_ping_latency_ms{target=\"$target\"} $avg" >> $TMPFILE
done

mv $TMPFILE $OUTFILE
