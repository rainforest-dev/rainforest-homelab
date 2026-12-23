# Where Kubernetes data lives

Every stateful Kubernetes workload keeps its data on a fixed T7 path under `homelab-data/`,
through a manual PV (`storageClassName: manual`, `Retain`) or a hostPath: Postgres, n8n, Garage
and Teleport (`teleport/`). A PVC from Docker Desktop's own
provisioner lives inside the VM disk at `/var/lib/k8s-pvs`, and its reclaim policy is `Delete`.

**Changing Docker Desktop's Virtual Machine Manager resets Kubernetes** (2026-12-04, both
directions): the backend logs `resetting host state` and runs a fresh `kubeadm init`, so every
namespace is gone and etcd cannot be recovered. A normal restart or reboot does not. Recovery is
a full `terraform apply`; workloads on T7 paths find their data again, VM-internal PVCs come
back empty. Docker VMM was tested the same day and rejected: it cannot mount the T7 into
containers, and Postgres on a bind mount failed with `unexpected data beyond EOF`.

**Moving a workload from a chart-made PVC to a T7 path** (done for Teleport and the since-removed Open WebUI on
2026-12-05): Helm deletes the old PVC in the apply that switches the claim, and the directory
in the VM goes with it. So before that apply:

1. Rename any stale directory of the same name on the T7; do not delete and recreate it.
   virtiofs caches the old entry and the hostPath then fails with `no such file`.
2. Scale the workload to 0.
3. Copy `/var/lib/k8s-pvs/<claim>/pvc-<uid>/` to the T7 directory with numeric owners (a
   container with both paths mounted), and compare file counts and sizes.
4. Full plan and apply, then check the pod mounts the T7 path and the app has its data.

Keep Unix sockets off T7 paths. Binding one works, but a socket left behind by an earlier pod
could not be stat'd or deleted from the VM afterwards (`Operation not supported`), which kept
Teleport's auth pod in `Init:CrashLoopBackOff` for two days (2026-12-08). Teleport now runs with
its debug service off, so it makes none there.

`fsync` on the T7 through virtiofs is probably best effort (500 `synchronous=FULL` SQLite commits
took 0.12 s), so a power cut can lose the last writes of any database there.
