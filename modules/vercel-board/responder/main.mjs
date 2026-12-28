import { execFile } from 'node:child_process'
import { readFileSync, renameSync, writeFileSync } from 'node:fs'
import net from 'node:net'
import { setTimeout as sleep } from 'node:timers/promises'
import { createResponder, PROFILE, readClaude, readVb } from './responder.mjs'

const STATE = '/state/state.json'
const HEALTH = '/tmp/health.json'
const CARD = '/card/card.md'
const HEALTH_MAX_AGE = 5 * 60_000

if (process.argv[2] === '--health') {
  const { at, problem } = JSON.parse(readFileSync(HEALTH, 'utf8'))
  if (problem || Date.now() - at > HEALTH_MAX_AGE) {
    console.log(problem ?? 'no sign of life for 5 minutes')
    process.exit(1)
  }
  process.exit(0)
}

const { BOARD_PEER, BOARD_PORT, CLAUDE_CODE_OAUTH_TOKEN, PATH, HOME, TZ } = process.env
const BOARD_URL = `http://127.0.0.1:${BOARD_PORT}/api/board`

// vb finds the owner token by this loopback URL, and the board answers only to it, so the board
// container's door is brought to the same address here.
net
  .createServer((client) => {
    const upstream = net.connect(4101, BOARD_PEER)
    client.pipe(upstream).pipe(client)
    client.on('error', () => upstream.destroy())
    client.on('close', () => upstream.destroy())
    upstream.on('error', () => client.destroy())
  })
  .listen(Number(BOARD_PORT), '127.0.0.1')

const run = (file, args, { input = '', ...options }) =>
  new Promise((resolve) => {
    const child = execFile(file, args, { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024, killSignal: 'SIGKILL', ...options }, (error, stdout, stderr) =>
      resolve({ ok: !error, stdout, stderr }),
    )
    child.stdin.on('error', () => {})
    child.stdin.end(input)
  })

const vb = async (args, input) =>
  readVb(
    await run('node_modules/.bin/vb', [...args, '--as', PROFILE, '--json'], {
      input,
      timeout: 90_000,
      env: { PATH, HOME, BOARD_URL },
    }),
  )
const unreachable = ({ reason }) => ({ unreachable: true, detail: reason })

const board = {
  latest: async () => {
    const result = await vb(['read', 'bridge/', '-n', '1'])
    if (result.ok && result.out.cursor) return { cursor: result.out.cursor }
    return result.reason === 'channel_not_found' ? { cursor: '0' } : unreachable(result)
  },
  next: async (cursor) => {
    const result = await vb(['wait', 'bridge/', '--label', 'kind=question', '--after', cursor, '--timeout', '60s'])
    if (result.ok && result.out.event) return { event: result.out.event }
    return result.reason === 'timeout' ? {} : unreachable(result)
  },
  replies: async (id) => {
    const result = await vb(['read', id])
    if (result.ok && result.out.replies) return { replies: result.out.replies }
    return result.reason === 'message_not_found' ? { replies: [] } : unreachable(result)
  },
  reply: async (id, text, kind, key) => {
    const result = await vb(['reply', id, '-', '--label', `kind=${kind}`, '--idempotency-key', key], text)
    if (result.ok) return {}
    // Only a missing message is final. A 401 or 403 comes and goes with the owner token.
    return result.reason === 'message_not_found' ? { refused: true, detail: result.reason } : unreachable(result)
  },
}

const ask = async (system, input) => {
  const { stdout } = await run(
    '/app/node_modules/.bin/claude',
    ['-p', '--safe-mode', '--tools', '', '--strict-mcp-config', '--no-session-persistence', '--output-format', 'json', '--system-prompt', system],
    {
      input,
      cwd: '/empty',
      timeout: 110_000,
      env: {
        PATH,
        TZ,
        HOME: '/tmp',
        CLAUDE_CODE_OAUTH_TOKEN,
        DISABLE_AUTOUPDATER: '1',
        CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: '1',
        // By default it retries past the timeout, and a killed run can't say that the API was down.
        CLAUDE_CODE_MAX_RETRIES: '2',
      },
    },
  )
  return readClaude(stdout)
}

const readOr = (file, fallback) => {
  try {
    return readFileSync(file, 'utf8')
  } catch (error) {
    if (error.code === 'ENOENT') return fallback
    throw error
  }
}

const responder = createResponder({
  board,
  ask,
  readCard: () => readOr(CARD, '').trim(),
  load: () => JSON.parse(readOr(STATE, 'null')),
  save: (state) => {
    writeFileSync(`${STATE}.tmp`, JSON.stringify(state))
    renameSync(`${STATE}.tmp`, STATE)
  },
  // Ids and outcomes only: Alloy ships this log to Loki, and the words belong on the board.
  log: (entry) => console.log(JSON.stringify({ at: new Date().toISOString(), ...entry })),
  health: (problem) => writeFileSync(HEALTH, JSON.stringify({ at: Date.now(), problem })),
  sleep,
  today: () => new Date().toLocaleDateString('sv-SE'),
})

await responder.start()
for (;;) await responder.step()
