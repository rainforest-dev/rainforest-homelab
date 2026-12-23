# Kubernetes on this Mac (`modules/k8s-monitoring`)

Grafana's official `k8s-monitoring` chart (4.6.2) runs in `homelab` and remote-writes to the Pi's
Prometheus with `cluster="rainforest-mini"`: kube-state-metrics, kubelet, cAdvisor, and a
node-exporter that reports the Docker Desktop VM (its memory, not the Mac's). It deploys the Alloy
Operator, one Alloy collector (`small`, `singleton` presets), kube-state-metrics and node-exporter;
nothing is published on the host. Jobs are named `integrations/kubernetes/*` and
`integrations/node_exporter`, so they never match the Pi's kube-prometheus-stack selectors.

- **Alerts** live in the Pi's Prometheus (rainforest-iot `modules/prometheus-stack`, group
  `rainforest-mini-k8s.rules`): metrics missing, OOM-killed pod, crash loop, workload short of
  replicas. The VM's memory uses the fleet's `HighMemoryUsage`.
- **Remote write** goes to the Pi's IP, not `raspberrypi-5.local`: a pod cannot resolve mDNS.
- **Check:** `kubectl get pods -n homelab | grep k8s-monitoring` and, on the Pi's Prometheus,
  `up{cluster="rainforest-mini"}`.
