# Grafana Alloy (Observability Agent)

Grafana Alloy runs as a Docker container on the Mac Mini, shipping Docker container logs to Loki and container metrics (cAdvisor) to Prometheus on the Pi at <PI_IP>.

**Module:** `modules/grafana-alloy/` — managed by Terraform via the kreuzwerker/docker provider.

**Config file:** `modules/grafana-alloy/alloy.river` — bind-mounted into the container. Edit this file and restart the container (`docker restart homelab-alloy`) to apply config changes without a full `terraform apply`.

## node_exporter (Mac Mini host metrics)

`node_exporter` must be installed natively on macOS — it cannot run in Docker because Docker Desktop on Mac runs containers inside a Linux VM, so a containerized exporter reports VM metrics rather than actual Mac Mini CPU/memory/disk/network.

**This is a manual prerequisite — not managed by Terraform:**

```bash
brew install node_exporter
brew services start node_exporter
```

Once running, Alloy scrapes it at `host.docker.internal:9100` and pushes metrics to Prometheus with `job="mac-mini-node"`.

**To check status:**
```bash
brew services info node_exporter
curl http://localhost:9100/metrics | grep node_cpu_seconds_total | head -3
```

**SMART of the internal SSD:** the `docker-stats-metrics` job (`modules/docker-stats-metrics/collect.sh`)
also writes `smart.prom` to the textfile collector every 15 minutes, with smartctl_exporter's metric
names (`smartctl_device_percentage_used`, `_available_spare`, `_media_errors`, …) for `device="disk0"`,
so the SMART alerts of rainforest-iot's `modules/smartctl-exporter` cover it. It needs
`brew install smartmontools` (a manual prerequisite, like node_exporter); without it the step is
skipped. Temperature is left out: the Apple SSD idles near 60°C, the chart's alert threshold. The T7
has no SMART here: macOS smartctl cannot read it through the USB bridge, so watch its free space.

**Time Machine:** the same job writes `time_machine.prom` every 5 minutes: the last good backup as
`backup_last_success_timestamp_seconds{backup="time-machine"}`, which the Pi's `SiteBackupStale` alert
covers after 26 h, and the last attempt's code as `homelab_time_machine_last_result_code` (0 is good).
It reads the preferences with `defaults`, which needs no Full Disk Access. If macOS ever refuses,
`homelab_time_machine_readable` is 0.
