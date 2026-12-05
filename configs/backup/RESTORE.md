# Backup & restore runbook

The homelab backs up to **Garage on the Mac Mini** (`modules/garage`, S3 on
`host.docker.internal:9002`, LAN `<MAC_MINI_IP>:9002`, region `garage`, path-style). Its data is
on the T7 at `homelab-data/garage/`. The buckets and the one shared key are created by
`module.garage`'s `bootstrap` resource.

| Bucket | Contents |
|---|---|
| `velero` | Entire Pi k3s cluster (Velero, daily 02:00) |
| `pi5-docker-backup` | Pi Docker volumes (HA, Pi-hole, Music Assistant, homebridge…), nightly 03:00, prefix `pi5/` |
| `mac-docker-backup` | Mac Docker volumes (calibre, notebook) + Postgres dump, nightly 03:30, prefix `mac/` |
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
- **`--modify-window 1s`.** The T7 keeps whole seconds through Docker's file sharing and Garage
  keeps milliseconds. Without the window every run saw every file as changed and re-copied the
  multipart ones, about 7 GiB a night. Size and modification time are still compared, so this
  does not catch a file corrupted in place on the T7; `rclone check --download` does.

## What is not backed up

Measured in the 2026-12-05 drill. None of these is in a bucket:

| Data | Where it lives | Copy today |
|---|---|---|
| `terraform.tfstate`, `terraform.tfvars` (holds `n8n_encryption_key`) | repo checkout, internal disk | none |
| Teleport and Open WebUI volumes | hostpath PVs inside the Docker VM disk (`/var/lib/k8s-pvs`) | none; a Kubernetes reset empties them (2026-12-04) |
| personal-memories, memories-next | `~/.local/share/memories*`, internal disk | none |
| n8n data directory | T7 `homelab-data/n8n` | NAS only (Synology) |
| Garage's own store, Hermes backups | T7 `homelab-data/` | NAS only (Synology) |
| pomodoro data, whisper models | Docker volumes | none (models re-download) |

A lost `terraform.tfstate` means importing every resource again, and a lost
`n8n_encryption_key` makes n8n's stored credentials unreadable.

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
H=~/Repositories/rainforest-homelab
GK=$(terraform -chdir=$H output -raw garage_access_key); GS=$(terraform -chdir=$H output -raw garage_secret_key)
# A scratch directory outside the repo: the repo is public, and an archive left in it could
# be committed by accident.
mkdir -p /tmp/restore && cd /tmp/restore
rc() { docker run --rm -v "$PWD":/w -w /w \
  -e RCLONE_CONFIG_G_TYPE=s3 -e RCLONE_CONFIG_G_PROVIDER=Other -e RCLONE_CONFIG_G_REGION=garage \
  -e RCLONE_CONFIG_G_FORCE_PATH_STYLE=true -e RCLONE_CONFIG_G_ENDPOINT=http://host.docker.internal:9002 \
  -e RCLONE_CONFIG_G_ACCESS_KEY_ID="$GK" -e RCLONE_CONFIG_G_SECRET_ACCESS_KEY="$GS" \
  rclone/rclone:1.76.0 "$@"; }
rc lsd g:
```

If Garage itself is gone, the same archives are plain files on the T7 under
`homelab-data/minio-backup/<bucket>/`, and on the NAS.

## Restore a Mac Docker volume (proven on Garage 2026-12-05)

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
# backup/personal-notebook, backup/pomodoro and backup/postgres. backup/rss-manager is in the
# archive and empty: the reading-room container no longer mounts that volume and keeps no state.
```

`backup/personal-memories` (the album's `memories_data_dir`) and `backup/memories-next` (the
review build's `orbs.json`) are host directories, not volumes: extract them back to the same
paths, with `-C ~/.local/share/memories --strip-components=2 backup/personal-memories`.

## Restore the Postgres database (proven 2026-12-05)

The nightly `pg_dumpall` is inside every Mac archive at `backup/postgres/pg_dumpall-*.sql.gz`
and also on the T7 at `/Volumes/Samsung T7 Touch/homelab-data/postgres-backups/`.

```bash
# Into a throwaway DB to verify (recovers n8n_db, flowise_db, homelab):
DUMP=$(ls -1t "/Volumes/Samsung T7 Touch/homelab-data/postgres-backups/"/pg_dumpall-*.sql.gz | head -1)
docker run -d --name pg-restore-test -e POSTGRES_PASSWORD=x postgres:16-alpine
until docker exec pg-restore-test pg_isready -U postgres; do sleep 2; done
# Prints one expected error, `role "postgres" already exists`: pg_dumpall includes the role.
gzip -dc "$DUMP" | docker exec -i pg-restore-test psql -U postgres
docker exec pg-restore-test psql -U postgres -d n8n_db -tAc 'select count(*) from workflow_entity;'
docker rm -f pg-restore-test

# To restore into the LIVE cluster Postgres (destructive — coordinate downtime):
#   gzip -dc "$DUMP" | kubectl exec -i -n homelab homelab-postgresql-0 -- \
#     sh -c 'PGPASSWORD=$POSTGRES_PASSWORD psql -U postgres'
```

## Restore a Pi Docker volume

The Pi's archive has `backup/homeassistant`, `backup/homebridge`, `backup/music_assistant`,
`backup/pihole`, `backup/pihole_dnsmasq` and `backup/host-snapshots` (Grafana's `grafana.db`).

```bash
KEY=$(rc lsf g:pi5-docker-backup/pi5/ | sort | tail -1)
rc copyto "g:pi5-docker-backup/pi5/$KEY" /w/pi5.tar.gz
tar xzf pi5.tar.gz backup/homeassistant      # then copy into the volume on the Pi
```

## Restore from Velero (Pi k3s)

Drill a restore into a scratch namespace, which touches nothing live:

```bash
velero backup get
velero restore create drill --from-backup <backup> \
  --namespace-mappings default:restore-drill --exclude-resources nodes,events
velero restore describe drill          # Completed; one clusterIP warning is normal
kubectl delete namespace restore-drill && velero restore delete drill --confirm
```

## Verified restore drill — 2026-12-05 (first on Garage)

- Postgres: the newest dump restored into a throwaway `postgres:16-alpine` in 5 s. All four
  databases present; n8n `workflow_entity` 11 and credentials 5, equal to live.
- Mac archive (91 MB): download and extract about 1 s each. Calibre and notebook databases pass
  `integrity_check`; 4 notebooks and 110 pages, equal to live.
- Pi archive (967 MB): download 6 s, extract 28 s. Home Assistant's config and database and
  Grafana's `grafana.db` pass `quick_check`.
- Velero: a restore into a scratch namespace completed in 4 s, 6 of 6 items.
- T7 mirror against Garage with `rclone check --one-way`: 0 differences in all three buckets.

Fetching the data takes under a minute. A real restore is spent stopping services, copying
back and checking.

Re-run this drill after any change to the backup pipeline. **A backup is not "done" until its
restore has been demonstrated.**
