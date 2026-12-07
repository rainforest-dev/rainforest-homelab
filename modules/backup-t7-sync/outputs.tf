output "cronjob_name" {
  value = kubernetes_cron_job_v1.sync.metadata[0].name
}
