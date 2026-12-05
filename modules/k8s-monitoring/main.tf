# Cluster metrics for the mini's Docker Desktop Kubernetes, pushed to the Pi's Prometheus.
# Grafana's official k8s-monitoring chart: kube-state-metrics, kubelet and cAdvisor, and
# node-exporter for the Docker Desktop VM itself (its memory is what ran out on 2026-12-02).
# Every value below is a documented chart value; nothing is exposed on the host or the LAN.
#
# Series carry cluster="rainforest-mini" and jobs named integrations/kubernetes/*, so they do
# not collide with the Pi's own kube-prometheus-stack series or its default rules.

resource "helm_release" "k8s_monitoring" {
  name       = var.release_name
  namespace  = var.namespace
  repository = "https://grafana.github.io/helm-charts"
  chart      = "k8s-monitoring"
  version    = var.chart_version
  timeout    = 600

  values = [yamlencode({
    cluster = { name = var.cluster_name }

    destinations = {
      rpi-prometheus = {
        type = "prometheus"
        url  = var.prometheus_remote_write_url
      }
    }

    clusterMetrics = { enabled = true }

    hostMetrics = {
      enabled    = true
      linuxHosts = { enabled = true }
    }

    # One small collector is enough for one node; the chart assigns every feature to it.
    collectors = {
      alloy-metrics = { presets = ["small", "singleton"] }
    }

    telemetryServices = {
      kube-state-metrics = {
        deploy = true
        resources = {
          requests = { cpu = "10m", memory = "32Mi" }
          limits   = { cpu = "100m", memory = "128Mi" }
        }
      }
      node-exporter = {
        deploy = true
        # Docker Desktop's VM root is not a shared mount, so HostToContainer fails to start.
        hostRootFsMount = { mountPropagation = "None" }
        resources = {
          requests = { cpu = "10m", memory = "16Mi" }
          limits   = { cpu = "100m", memory = "64Mi" }
        }
      }
    }

    alloy-operator = {
      resources = {
        requests = { cpu = "10m", memory = "32Mi" }
        limits   = { cpu = "100m", memory = "128Mi" }
      }
    }
  })]
}
