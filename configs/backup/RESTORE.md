# Backup & restore runbook

The homelab backs up to **Garage on the Mac Mini** (`modules/garage`, S3 on
`host.docker.internal:9002`, LAN `<MAC_MINI_IP>:9002`, region `garage`, path-style). Its data is
on the T7 at `homelab-data/garage/`. The buckets and the one shared key are created by
`module.garage`'s `bootstrap` resource.

| Bucket | Contents |
|---|---|
| `velero` | Entire Pi k3s cluster (Velero, daily 02:00) |
| `pi5-docker-backup` | Pi Docker volumes (HA, Pi-hole, Music Assistant, homebridge…), nightly 03:00, prefix `pi5/` |
| `mac-docker-backup` | Mac Docker volumes (calibre, notebook, rss-manager) + Postgres dump, nightly 03:30, prefix `mac/` |
| `default` | Unused so far |

> **2026-07 outage:** MinIO was reinstalled and lost its buckets, and every Velero and
> docker-volume-backup upload failed silently for days. If backups ever fail with `NoSuchBucket`
> or Velero shows `FailedValidation`, check `garage bucket list` and re-create the buckets with
> `terraform apply -replace=module.garage.null_resource.bootstrap`.

## Offsite: how the backups leave this machine

The `backup-t7-sync` CronJob (03:45 daily, `modules/backup-t7-sync`) mirrors every bucket
through the S3 API onto the T7 as plain files at `homelab-data/minio-backup/` (the folder keeps
its old name), and **Synology Drive Client backs the whole `homelab-data` folder up to the NAS**.
That is the offsite copy.

Garage's own store and this mirror are both on the T7, so a dead T7 leaves the NAS copy only.

Three deliberate properties:

- **Mirrored via the S3 API, not by copying Garage's data directory.** Garage keeps blocks and
  a metadata database; a file-level copy of a running store can capture torn writes and cannot
  be read without Garage. The mirror is ordinary files.
- **An empty source bucket is skipped, never mirrored.** A `SKIP <bucket>: source empty` line
  in the CronJob log is the guard doing its job, not an error. `default` is skipped every night
  until something is put in it.
- **`--max-delete 100`.** One run cannot remove more than that from a bucket's mirror; a run
  that wants to fails, and `backup-monitor` then reports the stale copy.

## Monitoring — how you find out when a backup stops

`backup-monitor` (09:00 daily, `modules/backup-monitor`) checks the age of the newest
file in each bucket directory of the T7 offsite copy. If nothing has arrived in 26 hours
it POSTs to the n8n `ha-events` webhook, which appends a `backup_stale` bullet to the
Obsidian daily note, and the job exits non-zero so it also shows up in `kubectl get jobs`.

That one check covers the entire chain: a backup that never ran, an upload that failed,
a broken sync, or a missing bucket all surface the same way — the offsite copy stops
getting newer. This is the gap that let the 2026-07 outage run silently for days.

It is deliberately not a Prometheus alert: Velero's metrics are not scraped, and the Mac's
Kubernetes cluster is not in Prometheus at all, so neither pipeline is observable there.

## Credentials

The Garage key comes from Terraform, never from a file in this repo. rclone runs from its
image, with the remote passed as environment variables:

```bash
cd ~/Repositories/rainforest-homelab
GK=$(terraform output -raw garage_access_key); GS=$(terraform output -raw garage_secret_key)
rc() { docker run --rm -v "$PWD":/w -w /w \
  -e RCLONE_CONFIG_G_TYPE=s3 -e RCLONE_CONFIG_G_PROVIDER=Other -e RCLONE_CONFIG_G_REGION=garage \
  -e RCLONE_CONFIG_G_FORCE_PATH_STYLE=true -e RCLONE_CONFIG_G_ENDPOINT=http://host.docker.internal:9002 \
  -e RCLONE_CONFIG_G_ACCESS_KEY_ID="$GK" -e RCLONE_CONFIG_G_SECRET_ACCESS_KEY="$GS" \
  rclone/rclone:1.76.0 "$@"; }
rc lsd g:
```

If Garage itself is gone, the same archives are plain files on the T7 under
`homelab-data/minio-backup/<bucket>/`, and on the NAS.

## Restore a Mac Docker volume (proven with MinIO 2026-07-27; repeat on Garage)

```bash
# 1. Download the newest Mac archive
KEY=$(rc lsf g:mac-docker-backup/mac/ | sort | tail -1)
rc copyto "g:mac-docker-backup/mac/$KEY" /w/restore.tar.gz

# 2. Extract the volume subtree into a throwaway (or the real) volume
docker volume create restore-test
docker run --rm -v restore-test:/out -v "$PWD":/in alpine \
  tar xzf /in/restore.tar.gz -C /out --strip-components=2 backup/personal-calibre

# Verify the app's database files are present. To restore for real, extract into the live
# volume (stop the app container first). The subtrees are backup/personal-calibre,
# backup/personal-notebook, backup/rss-manager and backup/postgres.
```

## Restore the Postgres database (proven 2026-07-27)

The nightly `pg_dumpall` is inside every Mac archive at `backup/postgres/pg_dumpall-*.sql.gz`
and also on the T7 at `/Volumes/Samsung T7 Touch/homelab-data/postgres-backups/`.

```bash
# Into a throwaway DB to verify (recovers n8n_db, flowise_db, homelab):
DUMP=$(ls -1t "/Volumes/Samsung T7 Touch/homelab-data/postgres-backups/"/pg_dumpall-*.sql.gz | head -1)
docker run -d --name pg-restore-test -e POSTGRES_PASSWORD=x postgres:16-alpine
until docker exec pg-restore-test pg_isready -U postgres; do sleep 2; done
gzip -dc "$DUMP" | docker exec -i pg-restore-test psql -U postgres
docker exec pg-restore-test psql -U postgres -d n8n_db -tAc 'select count(*) from workflow_entity;'
docker rm -f pg-restore-test

# To restore into the LIVE cluster Postgres (destructive — coordinate downtime):
#   gzip -dc "$DUMP" | kubectl exec -i -n homelab homelab-postgresql-0 -- \
#     sh -c 'PGPASSWORD=$POSTGRES_PASSWORD psql -U postgres'
```

## Verified restore drill — 2026-07-27

- `calibre-web-config` restored → `app.db`, `client_secrets.json`, `gdrive.db` present.
- Postgres dump restored into a throwaway DB → all 7 n8n workflows recovered by name.

Re-run this drill after any change to the backup pipeline. **A backup is not "done" until its
restore has been demonstrated.**
