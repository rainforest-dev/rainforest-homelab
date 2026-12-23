#!/bin/bash
# Collects per-container CPU/memory/network via `docker stats` and writes
# Prometheus text format for node_exporter's textfile collector to pick up.
# Runs every 30s via launchd (see com.homelab.docker-stats-metrics.plist).

set -euo pipefail

OUTFILE="${TEXTFILE_DIR:-/opt/homebrew/var/node_exporter/textfile_collector}/docker_stats.prom"
TMPFILE="${OUTFILE}.tmp"
DOCKER="${DOCKER_BIN:-/usr/local/bin/docker}"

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
  if [ ! -x "$smartctl" ]; then rm -f "$out"; return 0; fi
  if [ -f "$out" ] && [ -z "$(find "$out" -mmin +15 2>/dev/null)" ]; then
    return 0
  fi

  local raw
  raw=$("$smartctl" --json=g -a "$dev" 2>/dev/null || true)
  get() { printf '%s\n' "$raw" | awk -v k="json.$1 = " 'index($0, k) == 1 { v = substr($0, length(k) + 1); sub(/;$/, "", v); print v; exit }'; }

  local passed spare spare_thr used crit media errlog poh units_w units_r
  passed=$(get smart_status.passed)
  # No status: drop the file, so stale values are not served as current.
  if [ -z "$passed" ]; then rm -f "$out"; return 0; fi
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
  # Emit only the fields smartctl returned: an absent series, never a made-up 0.
  m() { [ -n "$3" ] && printf '# TYPE %s %s\n%s{%s} %s\n' "$1" "$2" "$1" "$l" "$3"; return 0; }
  {
    m smartctl_device_smart_status gauge "$([ "$passed" = true ] && echo 1 || echo 0)"
    m smartctl_device_percentage_used gauge "$used"
    m smartctl_device_available_spare gauge "$spare"
    m smartctl_device_available_spare_threshold gauge "$spare_thr"
    m smartctl_device_critical_warning gauge "$crit"
    m smartctl_device_media_errors counter "$media"
    m smartctl_device_num_err_log_entries counter "$errlog"
    m smartctl_device_power_on_seconds counter "${poh:+$(( poh * 3600 ))}"
    # NVMe data units are 1000 sectors of 512 bytes.
    m smartctl_device_bytes_written counter "${units_w:+$(( units_w * 512000 ))}"
    m smartctl_device_bytes_read counter "${units_r:+$(( units_r * 512000 ))}"
  } > "${out}.tmp" && mv "${out}.tmp" "$out"
}

# ─── Last good Time Machine backup (every 5 min) ────────────────────────────
# Same metric name as the Pi's site backups, so SiteBackupStale (rainforest-iot
# modules/prometheus-stack) covers it. `defaults` can read the preferences without Full Disk
# Access; opening the plist directly cannot. tmutil latestbackup is no use: it mounts the NAS.
# homelab_time_machine_readable is 0 when macOS refuses, so a missing time is not taken for good.
time_machine_collect() {
  local out="${OUTFILE%/*}/time_machine.prom"
  if [ -f "$out" ] && [ -z "$(find "$out" -mmin +5 2>/dev/null)" ]; then
    return 0
  fi

  local prefs="${out}.plist" readable=0 last="" result="" dest n i=0 id count day
  tm() { /usr/bin/plutil -extract "$1" raw -o - "$prefs" 2>/dev/null; }
  if /usr/bin/defaults export /Library/Preferences/com.apple.TimeMachine - > "$prefs" 2>/dev/null; then
    # An old local disk is still listed as a destination, so pick the current one by ID.
    dest=$(tm LastDestinationID) || dest=""
    n=$(tm Destinations) || n=0
    while [ -n "$dest" ] && [ "$i" -lt "$n" ]; do
      id=$(tm "Destinations.$i.DestinationID") || id=""
      if [ "$id" = "$dest" ]; then
        result=$(tm "Destinations.$i.RESULT") || result=""
        count=$(tm "Destinations.$i.SnapshotDates") || count=0
        if [ "$count" -gt 0 ]; then
          day=$(tm "Destinations.$i.SnapshotDates.$((count - 1))") || day=""
          last=$(/bin/date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$day" +%s 2>/dev/null) || last=""
        fi
        break
      fi
      i=$((i + 1))
    done
  fi
  rm -f "$prefs"
  [ -n "$last" ] && readable=1

  # No destination name, URL or ID in the labels: they hold an address and an account.
  {
    printf '# TYPE homelab_time_machine_readable gauge\nhomelab_time_machine_readable %s\n' "$readable"
    if [ -n "$last" ]; then
      printf '# TYPE backup_last_success_timestamp_seconds gauge\nbackup_last_success_timestamp_seconds{backup="time-machine",site="taipei"} %s\n' "$last"
    fi
    if [ -n "$result" ]; then
      printf '# TYPE homelab_time_machine_last_result_code gauge\nhomelab_time_machine_last_result_code %s\n' "$result"
    fi
  } > "${out}.tmp" && mv "${out}.tmp" "$out"
}

# Before the Docker block: under set -e a failing docker stats would exit the script first.
smart_collect || true
time_machine_collect || true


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
