output "ssh_config" {
  description = "OpenSSH config tbot writes; use it with ssh -F for the bot's first hop"
  value       = "${local.out_dir}/ssh_config"
}

output "label" {
  description = "launchd label of the tbot agent"
  value       = local.label
}
