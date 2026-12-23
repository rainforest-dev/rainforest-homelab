# Postgres

Postgres holds n8n's database (`n8n_db`, about 42 MB) and nothing else that is live. It runs from
the Docker Official Image as a plain StatefulSet (`modules/postgres`, `homelab-postgres`), with
its data on the T7 at `homelab-data/postgres17`. No chart. It replaced the Bitnami chart
(`bitnamilegacy/postgresql:16.2.0`, no longer updated) on 2026-12-05; that release was removed on
2026-12-12. Removing it deleted the PV object only (reclaim `Retain`): the old Postgres 16 data
stays at `homelab-data/postgresql` on the T7 and can be deleted once `postgres17` has been checked.

- **Password:** `random_password.postgres_password` in the root module, in the Secret
  `homelab-postgresql-auth` (old name kept: n8n, its database job and the nightly dump read it).
  `POSTGRES_PASSWORD` is read only at the first start on an empty directory, so never replace it.
- **Minor upgrade:** change `image` in `modules/postgres/variables.tf` and apply.
- **Major upgrade:** a new `data_host_path` (name it after the major), then dump and restore.
  Never start a new major on an old data directory. Stop n8n first
  (`kubectl -n homelab scale deploy homelab-n8n --replicas=0`, clear of the 11:15 nightly dump),
  copy with `pg_dumpall … | psql -U postgres -d postgres` (the only expected error is
  `role "postgres" already exists`), compare `workflow_entity`, `credentials_entity` and
  `execution_entity` counts on both sides, then apply. Plan from the usual checkout: a worktree
  elsewhere also plans every resource that holds an absolute path for replacement.
- **Not carried over from Bitnami:** `pg_cron` and `pgaudit` were preloaded and never used (no
  `cron` schema in any database, checked 2026-12-05).
