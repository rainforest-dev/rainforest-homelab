import { execFileSync, spawn } from 'node:child_process'
import { lookup } from 'node:dns/promises'
import { readdirSync, readFileSync, rmSync } from 'node:fs'
import http from 'node:http'
import net from 'node:net'
import { homedir, userInfo } from 'node:os'
import { join } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'

const BOARD_PORT = Number(process.env.BOARD_PORT ?? 4100)
const INSPECT_PORT = Number(process.env.INSPECT_PORT ?? 4747)
const ALLOW_HOSTS = (process.env.BOARD_ALLOW_HOSTS ?? '').split(',').filter(Boolean)
const TAILSCALE_HOST = process.env.BOARD_TAILSCALE_HOST ?? ''
const TAILSCALE_PEER = process.env.BOARD_TAILSCALE_PEER ?? ''
const INSPECT_PEER = process.env.BOARD_INSPECT_PEER ?? ''
const API_PROXY_PORT = 4101
const INSPECT_PROXY_PORT = 4748
const TAILSCALE_PROXY_PORT = 4102

const CLI = 'node_modules/@vercel/board/dist/cli.mjs'
const TOKEN_DIR = join(homedir(), '.config/board/local')
const BOARD_URL = `http://127.0.0.1:${BOARD_PORT}/api/board`

for (const file of readdirSync(TOKEN_DIR).filter((name) => name.endsWith('.json'))) {
  try {
    if (JSON.parse(readFileSync(join(TOKEN_DIR, file), 'utf8')).url === BOARD_URL) rmSync(join(TOKEN_DIR, file))
  } catch {}
}

const children = []
const run = (args, env = process.env) => {
  const child = spawn(process.execPath, [CLI, ...args], { stdio: 'inherit', env })
  child.on('exit', (code) => {
    for (const other of children) if (other !== child) other.kill('SIGTERM')
    process.exit(code ?? 1)
  })
  children.push(child)
}
for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, () => children.forEach((child) => child.kill(signal)))

// `vb serve` and `vb inspect` listen on 127.0.0.1 only, so each published or networked port is forwarded to them.
// With `peer`, only that container may connect: the lookup runs per connection, so its address may
// change, and a name that doesn't resolve lets no one in.
const forward = (from, to, peer) =>
  net
    .createServer(async (client) => {
      client.on('error', () => client.destroy())
      if (peer) {
        const allowed = await lookup(peer, { all: true, family: 4 }).catch(() => [])
        if (client.destroyed || !allowed.some(({ address }) => address === client.remoteAddress)) return client.destroy()
      }
      const upstream = net.connect(to, '127.0.0.1')
      client.pipe(upstream).pipe(client)
      client.on('close', () => upstream.destroy())
      upstream.on('error', () => client.destroy())
    })
    .listen(from, '0.0.0.0')

// The host's door to the API while `vb serve --tailscale` runs. Serve believes `Tailscale-User-Login` on
// requests for the tailnet name, so this drops every Tailscale header and always asks for the loopback
// name: a caller here is whoever their token says, or no one.
const forwardWithoutTailscale = (from, to) =>
  http
    .createServer((request, response) => {
      const headers = Object.fromEntries(Object.entries(request.headers).filter(([name]) => !/^tailscale[-_]/i.test(name)))
      const upstream = http.request(
        { host: '127.0.0.1', port: to, method: request.method, path: request.url, headers: { ...headers, host: `127.0.0.1:${to}` }, agent: false },
        (answer) => {
          response.writeHead(answer.statusCode, answer.headers)
          response.flushHeaders()
          answer.on('error', () => response.destroy())
          answer.pipe(response)
        },
      )
      upstream.on('error', () => (response.headersSent ? response.destroy() : response.writeHead(502).end()))
      response.on('close', () => upstream.destroy())
      request.pipe(upstream)
    })
    .listen(from, '0.0.0.0')

if (TAILSCALE_HOST && !TAILSCALE_PEER) throw new Error('BOARD_TAILSCALE_HOST needs BOARD_TAILSCALE_PEER')

run([
  'serve', '--no-open', '--no-inspect', '--port', String(BOARD_PORT), '--dir', '/data',
  ...(TAILSCALE_HOST ? ['--tailscale', TAILSCALE_HOST] : []),
])

const ready = async () => {
  for (let attempt = 0; attempt < 60; attempt++) {
    const token = readdirSync(TOKEN_DIR).some((file) => {
      try {
        return JSON.parse(readFileSync(join(TOKEN_DIR, file), 'utf8')).url === BOARD_URL
      } catch {
        return false
      }
    })
    if (token) return
    await sleep(500)
  }
  throw new Error(`no owner token for ${BOARD_URL}`)
}
await ready()

// A new board lets every person, project and app in (grants with no `by`). Leave only the owner,
// before any port is forwarded. A grant someone made later has a `by` and is not touched.
const vb = (...args) =>
  JSON.parse(execFileSync(process.execPath, [CLI, ...args, '--json'], { env: { ...process.env, BOARD_URL }, encoding: 'utf8' }))
const { grants } = vb('grants')
const defaults = grants.filter((grant) => grant.by === null)
if (defaults.length > 0) {
  const owner = userInfo().username
  const kept = grants.some((grant) => grant.by !== null && grant.principals.some((who) => who.userId === owner) && grant.can['*'])
  if (!kept) vb('grants', 'create', '--user', owner, '--can', '*=all')
  for (const { id } of defaults) vb('grants', 'revoke', id)
}

run(
  ['inspect', '--no-open', '--port', String(INSPECT_PORT), ...ALLOW_HOSTS.flatMap((host) => ['--allow-host', host])],
  { ...process.env, BOARD_URL },
)

if (TAILSCALE_HOST) {
  forwardWithoutTailscale(API_PROXY_PORT, BOARD_PORT)
  forward(TAILSCALE_PROXY_PORT, BOARD_PORT, TAILSCALE_PEER)
} else {
  forward(API_PROXY_PORT, BOARD_PORT)
}
forward(INSPECT_PROXY_PORT, INSPECT_PORT, INSPECT_PEER)
