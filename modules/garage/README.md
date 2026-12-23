# Object storage: Garage

Every backup bucket lives in Garage (`modules/garage`), installed from Garage's **official Helm
chart** (repo `https://garagehq.deuxfleurs.fr/_helm`, chart `0.10.7` = Garage v2.6.0) with
`singleNode: true`. It replaced MinIO, whose community edition and `minio/mc` are no longer
maintained: clients moved on 2026-12-04/05 and `modules/minio` was removed on 2026-12-12.
Stick to documented chart values; the three departures from its defaults are each forced by this
Mac:

- `image.repository = dxflrs/garage`: the chart defaults to the amd64-only image.
- `deployment.kind = DaemonSet` with `persistence.*.hostPath` on the T7 (`homelab-data/garage/`):
  the default StatefulSet keeps its PVCs inside the Docker Desktop VM, which a Kubernetes reset
  wipes.
- `dbEngine = sqlite`: Garage's docs recommend it for durability; the default LMDB can corrupt on
  an unclean shutdown, and one node has no peer to rebuild from.

- **Endpoint:** S3 on the host at `:9002` (LoadBalancer; the chart's web port `3902` is bound too,
  unused). Clients must send region `garage`, path-style. rclone: `provider = Other`,
  `force_path_style = true`. The admin API and `/metrics` (`:3903`) stay inside the pod.
- **Keys:** one shared key, `terraform output garage_access_key` / `-raw garage_secret_key`,
  imported by the `bootstrap` null_resource (the quick-start CLI steps, since the chart creates no
  keys or buckets), which also creates every bucket in `module.garage`'s `buckets` and grants the
  key read/write (not owner: the chart always publishes the web port `3902`, and owner could turn
  on website mode). It re-runs only when the Helm revision, the bucket list or the key changes. If
  Garage ever loses its metadata, get the buckets back with
  `terraform apply -replace=module.garage.null_resource.bootstrap`.
- **Clients:** the Mac's docker-volume-backup and `backup-t7-sync` here; the Pi's Velero (BSL and
  VSL region `garage`, `s3ForcePathStyle`, no `checksumAlgorithm`) and docker-volume-backup in
  `rainforest-iot`. `backup-t7-sync` mirrors with `rclone sync`, an empty-source guard,
  `--max-delete` and `--modify-window 1s` (the T7 keeps whole seconds, Garage milliseconds) into
  `homelab-data/minio-backup/`, a folder that keeps its old name so the NAS copy and
  `backup-monitor` carry on.
- **Durability:** SQLite metadata, `metadata_fsync` and `data_fsync` on, metadata snapshots every
  6 h. One node means no replica to repair a lost block from, so every write is fsynced.
- **Cluster-wide side effects of the chart:** it always enables `kubernetes_discovery`, installs a
  ClusterRole that can create CRDs, and leaves the `garagenodes.deuxfleurs.fr` CRD behind on
  uninstall. Harmless on this single-node cluster.
- **CLI:** the image has no shell. `kubectl -n homelab exec ds/homelab-garage -c garage -- /garage status`
  (`bucket list`, `bucket info <b>`). The chart generates its RPC secret into the
  `homelab-garage-rpc-secret` Secret.

A one-off offen run needs `--entrypoint /usr/bin/backup`: the image's default entrypoint is the
cron daemon, so `docker run … backup` just stays up.

Garage's `status` and `stats` report the free space of the Mac's internal disk, not the T7's:
Docker Desktop's file sharing answers `statfs` for `/Volumes` with the internal disk's numbers.
Writes land on the T7, and Garage does not refuse writes on that figure, so it is display-only.
Garage also will not stop by itself when the T7 fills; watch the T7 in node_exporter.
