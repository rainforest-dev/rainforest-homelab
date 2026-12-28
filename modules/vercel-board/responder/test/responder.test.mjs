import assert from 'node:assert/strict'
import { test } from 'node:test'
import { clean, createResponder, NEEDS_HUMAN, NOTICES, PER_DAY, readClaude, readVb, skipReason, TURNS } from '../responder.mjs'

const COMPANY_LOGIN = 'tailscale:user:someone@example.com'
const question = (id, { text = `question ${id}`, thread = `t${id}`, principal = COMPANY_LOGIN, profile = 'claude-company', labels = { kind: 'question' }, ...message } = {}) => ({
  cursor: String(id),
  type: 'message.posted',
  payload: { text, thread, labels, by: { principal, profile } },
  message: { id: String(id), deleted: false, attachments: [], ...message },
})

// A board, a disk and a clock in memory. `ask` answers from a list, then with "answer".
const world = ({ events = [], answers = [], state = null, card = 'card' } = {}) => {
  const w = { events, answers, disk: state && JSON.stringify(state), card, day: 'd1', posts: [], asked: [], slept: 0, health: null, logs: [], replies: [], down: 0, latest: null }
  w.boot = () =>
    createResponder({
      board: {
        latest: async () => ({ cursor: w.latest ?? w.events.at(-1)?.cursor ?? '0' }),
        next: async (after) => (w.down-- > 0 ? { unreachable: true } : { event: w.events.find((e) => Number(e.cursor) > Number(after)) }),
        replies: async () => ({ replies: w.replies }),
        reply: async (id, text, kind, key) => {
          if (w.crashOnReply) throw new Error('crash')
          if (!w.posts.some((post) => post.key === key)) w.posts.push({ id, text, kind, key })
          return {}
        },
      },
      ask: async (system, input) => {
        w.asked.push({ system, input })
        if (w.crashOnAsk) throw new Error('crash')
        return w.answers.shift() ?? { text: 'answer' }
      },
      readCard: () => w.card,
      load: () => JSON.parse(w.disk),
      save: (value) => (w.disk = JSON.stringify(value)),
      log: (entry) => w.logs.push(entry),
      health: (problem) => (w.health = problem),
      sleep: async (ms) => {
        w.slept += ms
        w.onSleep?.()
      },
      today: () => w.day,
    })
  w.state = () => JSON.parse(w.disk)
  w.run = async (steps) => {
    const responder = w.boot()
    await responder.start()
    for (let i = 0; i < steps; i++) await responder.step()
    return responder
  }
  return w
}
const from = (cursor, more = {}) => ({ cursor: String(cursor), day: 'd1', count: 0, turns: {}, attempts: 0, pending: null, ...more })
const answered = (w) => w.posts.filter((post) => post.kind === 'answer').map((post) => post.id)

test('the first start leaves old questions alone, then answers new ones', async () => {
  const w = world({ events: [question(1), question(2)] })
  const responder = await w.run(1)
  assert.deepEqual(w.posts, [])
  w.events.push(question(3))
  await responder.step()
  assert.deepEqual(answered(w), ['3'])
})

test('a restart answers what came meanwhile, once', async () => {
  const w = world({ events: [question(1), question(2), question(3)], state: from(1) })
  await w.run(1)
  await w.run(3)
  assert.deepEqual(answered(w), ['2', '3'])
  assert.equal(w.asked.length, 2)
})

test('a crash after the model answered posts that answer, without asking again', async () => {
  const w = world({ events: [question(1)], state: from(0), answers: [{ text: 'first' }] })
  w.crashOnReply = true
  await assert.rejects(w.run(1))
  w.crashOnReply = false
  await w.run(1)
  assert.deepEqual(w.posts.map((post) => post.text), ['first'])
  assert.equal(w.asked.length, 1)
})

test('a crash while the model runs still counts, so restarts cannot pass the daily limit', async () => {
  const w = world({ events: [question(1)], state: from(0) })
  w.crashOnAsk = true
  await assert.rejects(w.run(1))
  await assert.rejects(w.run(1))
  assert.equal(w.state().count, 2)
  assert.equal(w.state().cursor, '0')
})

test('at the daily limit the question waits for the next day', async () => {
  const w = world({ events: [question(1)], state: from(0, { count: PER_DAY }) })
  w.onSleep = () => {
    assert.equal(w.asked.length, 0)
    if (w.slept > 3 * 60_000) w.day = 'd2'
  }
  await w.run(1)
  assert.deepEqual(w.posts.map((post) => post.text), [NOTICES.limit, 'answer'])
  assert.deepEqual([w.state().day, w.state().count], ['d2', 1])
})

test(`a thread gets ${TURNS} answers`, async () => {
  const w = world({ events: [1, 2, 3, 4].map((id) => question(id, { thread: 'same' })), state: from(0) })
  await w.run(4)
  assert.deepEqual(answered(w), ['1', '2', '3'])
  assert.equal(w.logs.at(-1).why, 'turns')
})

test('only questions from the company side get an answer', () => {
  const why = (more) => skipReason(question(1, more), {})
  assert.equal(why(), null)
  assert.equal(why({ principal: 'local:user:owner' }), 'author')
  assert.equal(why({ profile: 'claude-personal' }), 'author')
  assert.equal(why({ profile: undefined, principal: 'local:user:owner' }), 'author')
  assert.equal(why({ labels: { kind: 'status' } }), 'kind')
  assert.equal(why({ labels: {} }), 'kind')
  assert.equal(why({ attachments: [{}] }), 'attachment')
  assert.equal(why({ deleted: true }), 'deleted')
  assert.equal(why({ text: 'x'.repeat(1001) }), 'filter')
})

test('it leaves questions between the personal agents alone', async () => {
  const w = world({ state: from(0), events: [question(1, { principal: 'local:user:owner', profile: 'agy-personal' }), question(2)] })
  await w.run(2)
  assert.deepEqual(answered(w), ['2'])
  assert.equal(w.asked.length, 1)
})

test('a question from while it was away is answered once, whatever followed in its thread', async () => {
  const thread = 'same'
  const w = world({
    state: from(0),
    events: [
      question(1, { thread }),
      question(2, { thread, labels: { kind: 'status' } }),
      question(3, { thread, principal: 'local:user:owner', profile: 'agy-personal', labels: {} }),
      question(4, { thread }),
    ],
  })
  await w.run(5)
  await w.run(2)
  assert.deepEqual(answered(w), ['1', '4'])
  assert.equal(w.asked.length, 2)
})

test('a question someone answered by hand is not answered again, also while it was waiting', async () => {
  const byHand = (more) => ({ by: { principal: 'local:user:owner', profile: 'claude-personal' }, labels: { kind: 'answer' }, deleted: false, re: '1', replyTo: null, ...more })
  const w = world({ state: from(0), events: [question(1), question(2)] })
  w.replies = [byHand()]
  await w.run(2)
  assert.deepEqual(answered(w), ['2'])

  const waiting = world({ state: from(0), events: [question(1)], answers: [{ failed: 'login' }] })
  waiting.onSleep = () => (waiting.replies = [byHand()])
  await waiting.run(1)
  assert.deepEqual(answered(waiting), [])

  for (const other of [{ replyTo: '9' }, { labels: {} }, { deleted: true }, { by: { principal: COMPANY_LOGIN, profile: 'codex-company' } }]) {
    const still = world({ state: from(0), events: [question(1)] })
    still.replies = [byHand(other)]
    await still.run(1)
    assert.deepEqual(answered(still), ['1'])
  }
})

test('the filter stops code blocks and keys, not ordinary words', () => {
  for (const bad of ['', ' ', '```\nx\n```', 'ghp_abc', 'github_pat_abc', `sk-ant-${'a'.repeat(20)}`, 'tskey-auth-x', 'x'.repeat(1001)]) assert.equal(clean(bad), false, bad)
  for (const good of ['x'.repeat(1000), 'a risk-assessment-framework-for-teams', '用 `git rebase`']) assert.equal(clean(good), true, good)
})

test('an answer that fails the filter becomes "needs a person"', async () => {
  const w = world({ events: [question(1)], state: from(0), answers: [{ text: 'ghp_secret' }] })
  await w.run(1)
  assert.deepEqual(w.posts.map((post) => post.text), [NEEDS_HUMAN])
})

test('an expired login shows on the board and in the health check, keeps the question and costs nothing', async () => {
  const w = world({ events: [question(1), question(2)], state: from(0), answers: Array(8).fill({ failed: 'login' }) })
  const seen = []
  w.onSleep = () => seen.push([w.slept, w.health])
  await w.run(1)
  assert.deepEqual(w.posts.map((post) => [post.id, post.kind, post.text]), [['1', 'status', NOTICES.login], ['1', 'answer', 'answer']])
  assert.ok(seen.every(([, health]) => health === 'Claude login failed'))
  assert.equal(w.health, null)
  assert.equal(w.state().count, 1)
  assert.ok(w.slept > 20 * 60_000, 'tries get further apart')
})

test('a question that breaks the model is given up after a few tries', async () => {
  const w = world({ events: [question(1), question(2)], state: from(0), answers: Array(3).fill({ failed: 'question' }) })
  await w.run(2)
  assert.deepEqual(w.posts.map((post) => post.text), [NEEDS_HUMAN, 'answer'])
  assert.equal(w.state().count, 4)
})

test('a missing card or a long board outage makes it unhealthy', async () => {
  const w = world({ events: [question(1)], state: from(0), card: '' })
  w.onSleep = () => {
    assert.match(w.health, /card/)
    w.card = 'card'
  }
  await w.run(1)
  assert.deepEqual(answered(w), ['1'])

  const outage = world({ state: from(0) })
  outage.down = 6
  const seen = []
  outage.onSleep = () => seen.push(outage.health)
  await outage.run(1)
  assert.equal(seen[0], null)
  assert.equal(seen.at(-1), 'board unreachable')
})

test('a board restored from a backup does not leave it waiting for a cursor in the future', async () => {
  const w = world({ state: from(50) })
  w.latest = '10'
  const responder = await w.run(0)
  w.events.push(question(11))
  await responder.step()
  assert.deepEqual(answered(w), ['11'])
})

test('Claude results are told apart', () => {
  const result = (more) => readClaude(JSON.stringify({ is_error: true, terminal_reason: 'api_error', result: 'x', ...more })).failed
  assert.equal(readClaude('{"is_error":false,"result":" hi "}').text, 'hi')
  assert.equal(result({ api_error_status: null, api_error: 'no_credential' }), 'login')
  assert.equal(result({ api_error_status: 401 }), 'login')
  assert.equal(result({ api_error_status: 429 }), 'claude')
  assert.equal(result({ api_error_status: 529 }), 'claude')
  assert.equal(result({ api_error_status: null }), 'claude')
  assert.equal(result({ api_error_status: 400 }), 'question')
  assert.equal(result({ terminal_reason: 'max_turns' }), 'question')
  assert.equal(readClaude('').failed, 'question')
})

test('an idle minute is not an outage: vb prints its errors on stderr', () => {
  const failed = (stderr) => readVb({ ok: false, stdout: '', stderr }).reason
  assert.equal(failed('{"status":"error","reason":"timeout","message":"Nothing matched within 60s."}\n'), 'timeout')
  assert.equal(failed('{"status":"error","reason":"network_error"}'), 'network_error')
  assert.equal(failed(''), 'no answer from vb')
  assert.equal(readVb({ ok: true, stdout: '{"event":{"cursor":"3"}}\n', stderr: '' }).out.event.cursor, '3')
})
