# tbot-agent: Teleport Machine ID for agent sessions

Agent sessions on the mini (Remote Control, Hermes) reach the Tainan Pi 4 through Teleport:
mini → Teleport → `rainforest-nas` (agentless OpenSSH) → a bash `/dev/tcp` relay → the Pi
with its own SSH key. Only the NAS hop needs a Teleport certificate. With your own
`tsh login` that certificate carries your `access` and `editor` roles and lasts 12 h, so
agents stopped working every morning, and a longer TTL would leave an editor certificate in
`~/.tsh` for any process.

This module gives agents their own identity instead, following Teleport's
[Machine ID](https://goteleport.com/docs/machine-workload-identity/) guide:

- Role `agent-tainan`: login `rainforest` on nodes labelled `site=tainan, role=nas`. No
  Kubernetes, apps, databases or Teleport admin rights.
- Bot `agent-tainan` with that role, joining with a `bound_keypair` token (Teleport's method
  for hosts outside a cloud): a single-use registration secret for the first join, then the
  keypair tbot generated, which never leaves the mini.
- `tbot` under launchd (`tools.rainforest.tbot-agent-tainan`) renews the bot's certificates
  (1 h TTL, every ~20 min) into `~/.tbot/agent-tainan/`, with an `ssh_config` beside them.

## Apply

Set `enable_tbot_agent = true` in `terraform.tfvars` (it also needs `enable_teleport`), then
the usual full plan and apply. Expected: `random_password`, two `null_resource`s that run
`tctl create` in the auth pod, the config, secret and plist files, and the launchd load.

Check it joined:

```bash
tail -20 ~/Library/Logs/tbot/agent-tainan.log
ls ~/.tbot/agent-tainan/          # identity, key, ssh_config, known_hosts
kubectl exec -n homelab deploy/homelab-teleport-auth -- tctl bots ls
```

## SSH host for agents

Add this next to your own `Host rpi4-tainan` in `~/.ssh/config` (same Pi, only the first hop
changes). The `-F` matters: the `Host *.tp.rainforest.tools` block that tsh wrote names your
own key, and the bot must not inherit it.

```
Host rpi4-tainan-bot
  HostName <PI4_LAN_IP>
  User rainforest
  IdentityFile ~/.ssh/id_ed25519.rpi4
  IdentitiesOnly yes
  HostKeyAlias raspberrypi-4
  ProxyCommand ssh -F ~/.tbot/agent-tainan/ssh_config -p 22 rainforest@rainforest-nas.tp.rainforest.tools "exec bash -c 'exec 3<>/dev/tcp/%h/%p; cat <&3 & cat >&3'"
```

`-p 22` because the NAS is an agentless node with sshd on 22, not the agent port 3022 that
the generated config assumes. Test with `ssh rpi4-tainan-bot uptime`.

## Recovery

If the mini is off or offline for longer than the certificate TTL, tbot rejoins with its
keypair, and each rejoin counts against `recovery_limit` (5). When it runs out, tbot logs a
recovery error; raise `spec.bound_keypair.recovery.limit` with
`kubectl exec -it -n homelab deploy/homelab-teleport-auth -- tctl edit token/agent-tainan`.
Terraform does not recreate the token, because that resets the bound keypair.

## Changing the role or bot

Edit `logins` or `node_labels` and apply: `tctl create -f` overwrites the role and bot in
place, nothing is deleted, and the running tbot picks up the new role at its next renewal
(at most 20 minutes). Only `enable_tbot_agent = false` deletes them, together with the token.

## Rotating the secret, or rejoining from scratch

The registration secret is used once, at the first join; after that tbot proves itself with
the keypair in its storage directory. To start over (a lost storage directory, a recovery
limit you would rather reset than raise, or a secret you want rotated):

```bash
launchctl bootout gui/$(id -u)/tools.rainforest.tbot-agent-tainan
rm -rf ~/Library/Application\ Support/tbot/agent-tainan/storage
terraform apply \
  -replace='module.tbot_agent[0].random_password.registration_secret' \
  -replace='module.tbot_agent[0].null_resource.token' \
  -replace='module.tbot_agent[0].null_resource.launchd'
```

The apply writes the new secret and token, and replacing `launchd` loads the job again (its
triggers are the plist and config, which a new secret does not change), so tbot joins fresh.
Replacing the token without clearing the storage leaves tbot holding a keypair the new token
does not know, and its next rejoin fails.

## Versions

tbot comes with the Homebrew `teleport` formula, pinned with tsh (18.x) while the cluster
is on 19. One major behind the cluster is supported; upgrade it with tsh.

## What it does not narrow

The bot logs in to the NAS as `rainforest`, which can run Docker there, so it is root on the
NAS in practice. A DSM account without Docker rights, used only for the relay, would narrow
it further. Any process on the mini can read `~/.tbot/agent-tainan/`, as it can `~/.tsh`.
