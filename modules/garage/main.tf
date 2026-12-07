# Garage: single-node S3 object storage that replaces MinIO (community MinIO is no longer
# maintained, and minio/mc with it). Deployed with Garage's official Helm chart; every value
# below is a documented chart value (https://garagehq.deuxfleurs.fr/documentation/cookbook/kubernetes/).
#
# Three departures from the chart defaults, each needed on this Mac:
#   - image: the chart defaults to dxflrs/amd64_garage; the Mac is arm64, so the multi-arch
#     dxflrs/garage is used. The tag still follows the chart's appVersion.
#   - DaemonSet + hostPath instead of a StatefulSet's PVCs: PVCs live inside the Docker Desktop
#     VM, which a reset or a switch to Docker VMM wipes. hostPath puts meta/ and data/ on the T7.
#   - SQLite metadata: Garage's docs advise it for durability; LMDB (the chart default) can
#     corrupt on an unclean shutdown, and one node has no peer to rebuild it from.

resource "helm_release" "garage" {
  name       = var.release_name
  namespace  = var.namespace
  repository = "https://garagehq.deuxfleurs.fr/_helm"
  chart      = "garage"
  version    = var.chart_version

  values = [yamlencode({
    fullnameOverride = var.release_name

    garage = {
      singleNode                   = true
      dbEngine                     = "sqlite"
      metadataAutoSnapshotInterval = "6h"
      additionalTopLevelConfig     = "metadata_fsync = true\ndata_fsync = true"
    }

    image = {
      repository = "dxflrs/garage"
    }

    deployment = {
      kind = "DaemonSet"
    }

    persistence = {
      meta = { hostPath = "${var.storage_path}/meta" }
      data = { hostPath = "${var.storage_path}/data" }
    }

    # LoadBalancer so Docker Desktop binds the S3 port on the host, as it does for MinIO:
    # the Pi's Velero and docker-volume-backup reach it over the LAN.
    service = {
      type = "LoadBalancer"
      s3   = { api = { port = var.s3_port } }
    }

    resources = {
      requests = { cpu = "50m", memory = "128Mi" }
      limits   = { memory = var.memory_limit }
    }
  })]
}

# Garage key ids are "GK" + 24 hex characters, secrets 64 hex: the format `garage key create`
# uses. random_bytes keeps both out of plan output (random_id's result is not sensitive).
resource "random_bytes" "access_key" {
  length = 12
}

resource "random_bytes" "secret_key" {
  length = 32
}

locals {
  # random_bytes marks hex as sensitive; the key id is an identifier, not a secret (Garage prints it
  # in `key list`), so it stays readable in plan output and `terraform output`.
  access_key_id = nonsensitive("GK${random_bytes.access_key.hex}")
  secret_key    = random_bytes.secret_key.hex
}

# The chart does not create keys or buckets. These are the quick-start CLI steps
# (`key import`, `bucket create`, `bucket allow`), each skipped when already done. They re-run when
# the Helm revision, the bucket list or the key changes. A pod restart or a reinstall back at
# revision 1 does NOT re-run them: if Garage ever loses its metadata, run
#   terraform apply -replace=module.garage.null_resource.bootstrap
# (the 2026-07 MinIO outage was buckets silently lost on reinstall). The key gets read/write on
# each bucket, not owner: owner could delete buckets or turn on website mode, and the chart
# always publishes the web port.
resource "null_resource" "bootstrap" {
  triggers = {
    revision = helm_release.garage.metadata[0].revision
    buckets  = join(",", var.buckets)
    key      = local.access_key_id
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    environment = {
      KUBECONFIG = pathexpand(var.kubeconfig_path)
      CTX        = var.kube_context
      NS         = var.namespace
      DS         = var.release_name
      KEY_ID     = local.access_key_id
      KEY_SECRET = local.secret_key
      BUCKETS    = join(" ", var.buckets)
    }
    command = <<-BASH
      set -euo pipefail
      g() { kubectl --context "$CTX" -n "$NS" exec "ds/$DS" -c garage -- /garage "$@"; }
      kubectl --context "$CTX" -n "$NS" rollout status "ds/$DS" --timeout=180s
      # --single-node applies the layout at startup; wait until the node has a role.
      ready=no
      for i in $(seq 1 30); do
        if s=$(g status 2>/dev/null) && ! grep -q 'NO ROLE ASSIGNED' <<<"$s"; then
          ready=yes; break
        fi
        sleep 2
      done
      if [ "$ready" != yes ]; then
        echo "garage: node has no role (or garage status failed) after 60 s; check the pod log" >&2
        exit 1
      fi
      g key info "$KEY_ID" >/dev/null 2>&1 || g key import --yes -n homelab "$KEY_ID" "$KEY_SECRET"
      for b in $BUCKETS; do
        g bucket info "$b" >/dev/null 2>&1 || g bucket create "$b"
        g bucket allow --read --write "$b" --key "$KEY_ID" >/dev/null
      done
      g bucket list
    BASH
  }
}
