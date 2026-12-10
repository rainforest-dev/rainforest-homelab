#!/bin/bash
# Collects per-container CPU/memory/network via `docker stats` and writes
# Prometheus text format for node_exporter's textfile collector to pick up.
# Runs every 30s via launchd (see com.homelab.docker-stats-metrics.plist).

set -euo pipefail

OUTFILE="${TEXTFILE_DIR:-/opt/homebrew/var/node_exporter/textfile_collector}/docker_stats.prom"
TMPFILE="${OUTFILE}.tmp"
DOCKER="${DOCKER_BIN:-/usr/local/bin/docker}"

{
  echo "# HELP docker_container_cpu_percent CPU usage percentage per container"
  echo "# TYPE docker_container_cpu_percent gauge"
  echo "# HELP docker_container_memory_usage_bytes Memory usage in bytes per container"
  echo "# TYPE docker_container_memory_usage_bytes gauge"
  echo "# HELP docker_container_memory_limit_bytes Memory limit in bytes per container"
  echo "# TYPE docker_container_memory_limit_bytes gauge"
  echo "# HELP docker_container_net_rx_bytes Network bytes received per container"
  echo "# TYPE docker_container_net_rx_bytes counter"
  echo "# HELP docker_container_net_tx_bytes Network bytes transmitted per container"
  echo "# TYPE docker_container_net_tx_bytes counter"

  "$DOCKER" stats --no-stream --format \
    '{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.NetIO}}' 2>/dev/null \
  | while IFS=$'\t' read -r name cpu mem net; do
      # Strip % from CPU
      cpu_val="${cpu//%/}"

      # Parse memory: "123MiB / 456GiB" → bytes
      mem_used=$(echo "$mem" | awk '{print $1}' | \
        awk '/GiB/{printf "%.0f", $1*1073741824; next}
             /MiB/{printf "%.0f", $1*1048576; next}
             /kB/{printf "%.0f", $1*1000; next}
             /MB/{printf "%.0f", $1*1000000; next}
             /GB/{printf "%.0f", $1*1000000000; next}
             {print $1}')
      mem_limit=$(echo "$mem" | awk '{print $3}' | \
        awk '/GiB/{printf "%.0f", $1*1073741824; next}
             /MiB/{printf "%.0f", $1*1048576; next}
             /kB/{printf "%.0f", $1*1000; next}
             /MB/{printf "%.0f", $1*1000000; next}
             /GB/{printf "%.0f", $1*1000000000; next}
             {print $1}')

      # Parse net: "1.23kB / 4.56MB"
      net_rx=$(echo "$net" | awk '{print $1}' | \
        awk '/kB/{printf "%.0f", $1*1000; next}
             /MB/{printf "%.0f", $1*1000000; next}
             /GB/{printf "%.0f", $1*1000000000; next}
             /B$/{printf "%.0f", $1; next}
             {print $1}')
      net_tx=$(echo "$net" | awk '{print $3}' | \
        awk '/kB/{printf "%.0f", $1*1000; next}
             /MB/{printf "%.0f", $1*1000000; next}
             /GB/{printf "%.0f", $1*1000000000; next}
             /B$/{printf "%.0f", $1; next}
             {print $1}')

      label="name=\"${name}\""
      echo "docker_container_cpu_percent{${label}} ${cpu_val}"
      echo "docker_container_memory_usage_bytes{${label}} ${mem_used:-0}"
      echo "docker_container_memory_limit_bytes{${label}} ${mem_limit:-0}"
      echo "docker_container_net_rx_bytes{${label}} ${net_rx:-0}"
      echo "docker_container_net_tx_bytes{${label}} ${net_tx:-0}"
    done
} > "$TMPFILE"

# Atomic replace so node_exporter never reads a partial file
mv "$TMPFILE" "$OUTFILE"

# ─── SMART of the internal SSD (every 15 min, not every run) ────────────────
# Metric names match prometheus-community/smartctl_exporter, so the SMART alerts on the Pi
# (rainforest-iot modules/smartctl-exporter) cover this disk too. Temperature is left out:
# the Apple SSD idles around 60°C, over that chart's 60°C alert. The T7 is not covered:
# macOS smartctl cannot read SMART through its USB bridge (GetLogPage fails).
# smartctl exits non-zero on the Apple SSD (its error log page is unreadable), so the exit
# code is ignored and the output is checked instead.
smart_collect() {
  local smartctl="${SMARTCTL_BIN:-/opt/homebrew/bin/smartctl}"
  local out="${OUTFILE%/*}/smart.prom"
  local dev="disk0"
  [ -x "$smartctl" ] || return 0
  if [ -f "$out" ] && [ -z "$(find "$out" -mmin +15 2>/dev/null)" ]; then
    return 0
  fi

  local raw
  raw=$("$smartctl" --json=g -a "$dev" 2>/dev/null || true)
  get() { printf '%s\n' "$raw" | awk -v k="json.$1 = " 'index($0, k) == 1 { v = substr($0, length(k) + 1); sub(/;$/, "", v); print v; exit }'; }

  local passed spare spare_thr used crit media errlog poh units_w units_r
  passed=$(get smart_status.passed)
  [ -n "$passed" ] || return 0
  spare=$(get nvme_smart_health_information_log.available_spare)
  spare_thr=$(get nvme_smart_health_information_log.available_spare_threshold)
  used=$(get nvme_smart_health_information_log.percentage_used)
  crit=$(get nvme_smart_health_information_log.critical_warning)
  media=$(get nvme_smart_health_information_log.media_errors)
  errlog=$(get nvme_smart_health_information_log.num_err_log_entries)
  poh=$(get power_on_time.hours)
  units_w=$(get nvme_smart_health_information_log.data_units_written)
  units_r=$(get nvme_smart_health_information_log.data_units_read)

  local l="device=\"${dev}\""
  {
    echo "# TYPE smartctl_device_smart_status gauge"
    echo "smartctl_device_smart_status{${l}} $([ "$passed" = true ] && echo 1 || echo 0)"
    echo "# TYPE smartctl_device_percentage_used gauge"
    echo "smartctl_device_percentage_used{${l}} ${used:-0}"
    echo "# TYPE smartctl_device_available_spare gauge"
    echo "smartctl_device_available_spare{${l}} ${spare:-0}"
    echo "# TYPE smartctl_device_available_spare_threshold gauge"
    echo "smartctl_device_available_spare_threshold{${l}} ${spare_thr:-0}"
    echo "# TYPE smartctl_device_critical_warning gauge"
    echo "smartctl_device_critical_warning{${l}} ${crit:-0}"
    echo "# TYPE smartctl_device_media_errors counter"
    echo "smartctl_device_media_errors{${l}} ${media:-0}"
    echo "# TYPE smartctl_device_num_err_log_entries counter"
    echo "smartctl_device_num_err_log_entries{${l}} ${errlog:-0}"
    echo "# TYPE smartctl_device_power_on_seconds counter"
    echo "smartctl_device_power_on_seconds{${l}} $(( ${poh:-0} * 3600 ))"
    # NVMe data units are 1000 sectors of 512 bytes.
    echo "# TYPE smartctl_device_bytes_written counter"
    echo "smartctl_device_bytes_written{${l}} $(( ${units_w:-0} * 512000 ))"
    echo "# TYPE smartctl_device_bytes_read counter"
    echo "smartctl_device_bytes_read{${l}} $(( ${units_r:-0} * 512000 ))"
  } > "${out}.tmp" && mv "${out}.tmp" "$out"
}
smart_collect || true
