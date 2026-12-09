// Qwen brain: answers the app's questions on the Mac. Every decision (what kind of message it
// is, whether and how to search, how to rank, what the model is told) comes from engine.js, the
// same file the app runs on the phone; this file only carries it out: the web searches, the model
// calls and the streaming. Runs as the com.hotwheelz3000.qwen-brain LaunchAgent on port 8083,
// updated from GitHub by update.sh, so changes reach the app without a new app build.
// Node standard library only (needs Node 18+ for fetch).
//
// The app sends: POST /v1/chat/completions with the server key, the search keys in headers
// (X-Tavily-Key, X-Firecrawl-Key, X-You-Key, X-Search-Provider) and
// { messages, qwen: { searchAuto, searchAlways, forceSmart, detailed, research, city, tz, config,
//   lines, systemPrompt, reuse: { sources, summary } } }.
// It gets back the model's OpenAI-style stream, with extra lines first:
//   data: {"qwen":{"activity":"Searching the web…"}}
//   data: {"qwen":{"model":"QWEN3 4B","sources":[...],"summary":"...","note":"..."}}
'use strict';
const http = require('http');
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const { spawn } = require('child_process');

const VERSION = '20';
const PORT = Number(process.env.QWEN_BRAIN_PORT || 8083);
const SMART = 'http://127.0.0.1:8080';
const FAST = 'http://127.0.0.1:8082';
const KEY_FILE = path.join(os.homedir(), 'models', 'key.txt');
const ENGINE_FILE = path.join(__dirname, 'engine.js');
const ENGINE_URL = 'https://raw.githubusercontent.com/hotwheelz3000/Qwen-app/main/mac/engine.js';

const log = (...parts) => console.log(new Date().toISOString(), ...parts);
const readKey = () => {
  try { return fs.readFileSync(KEY_FILE, 'utf8').trim(); } catch { return ''; }
};

function authorized(req) {
  const key = readKey();
  const header = req.headers.authorization || '';
  const given = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
  if (!key || given.length !== key.length) return false;
  return crypto.timingSafeEqual(Buffer.from(given), Buffer.from(key));
}

// ---------- The engine ----------

let E = null;
try { E = require(ENGINE_FILE); } catch { E = null; }

// A Mac updated by an older update.sh has this brain but no engine.js yet: fetch it once.
async function ensureEngine() {
  if (E) return;
  log('engine.js missing: downloading it');
  const res = await fetch(ENGINE_URL, { signal: AbortSignal.timeout(20000) });
  if (!res.ok) throw new Error(`couldn't download engine.js (${res.status})`);
  const text = await res.text();
  fs.writeFileSync(`${ENGINE_FILE}.new`, text);
  fs.renameSync(`${ENGINE_FILE}.new`, ENGINE_FILE);
  E = require(ENGINE_FILE);
}

// ---------- Talking to the models ----------

function modelHeaders() {
  const key = readKey();
  return { 'Content-Type': 'application/json', ...(key ? { Authorization: `Bearer ${key}` } : {}) };
}

async function online(base) {
  try {
    const res = await fetch(`${base}/v1/models`, { headers: modelHeaders(), signal: AbortSignal.timeout(2000) });
    return res.ok;
  } catch { return false; }
}

// The model's name barely changes: asked once a minute, not on every answer.
const names = new Map();
async function modelName(base) {
  const hit = names.get(base);
  if (hit && Date.now() - hit.at < 60000) return hit.name;
  let name = 'QWEN';
  try {
    const res = await fetch(`${base}/v1/models`, { headers: modelHeaders(), signal: AbortSignal.timeout(3000) });
    const body = await res.json();
    const file = String(body.data?.[0]?.id || '').split('/').pop().replace('.gguf', '');
    name = file.split('-').slice(0, 2).join(' ').toUpperCase() || 'QWEN';
  } catch { /* keep the default */ }
  names.set(base, { name, at: Date.now() });
  return name;
}

// One short reply at temperature 0, from the fast model if it's up, else the smart one.
async function complete(system, user, maxTokens) {
  for (const base of [FAST, SMART]) {
    try {
      const res = await fetch(`${base}/v1/chat/completions`, {
        method: 'POST',
        headers: modelHeaders(),
        signal: AbortSignal.timeout(base === FAST ? 15000 : 25000),
        body: JSON.stringify({
          model: 'local', max_tokens: maxTokens, temperature: 0, stream: false,
          messages: [{ role: 'system', content: system }, { role: 'user', content: user }],
        }),
      });
      if (!res.ok) continue;
      const body = await res.json();
      const text = body.choices?.[0]?.message?.content;
      if (typeof text === 'string') return text.trim();
    } catch { /* try the next model */ }
  }
  return null;
}

// ---------- Web search providers ----------

async function post(url, headers, body, timeout) {
  const res = await fetch(url, {
    method: 'POST', headers: { 'Content-Type': 'application/json', ...headers },
    body: JSON.stringify(body), signal: AbortSignal.timeout(timeout),
  });
  if (!res.ok) throw new Error(`search error ${res.status}`);
  return res.json();
}

const providers = {
  async tavily(query, { news, site, sites, page, recent, deep }, key) {
    const body = { query, topic: news ? 'news' : 'general', max_results: 8, search_depth: deep ? 'advanced' : 'basic',
      include_answer: 'basic', include_published_date: true };
    if (site) body.include_domains = [site];
    else if (sites) body.include_domains = sites;
    if (recent) body.time_range = recent;
    if (page) { body.max_results = 4; body.include_raw_content = 'markdown'; }
    const data = await post('https://api.tavily.com/search', { Authorization: `Bearer ${key}` }, body, 20000);
    return {
      results: (data.results || []).filter((r) => r.url).map((r) => ({
        title: r.title || r.url, url: r.url, snippet: r.content || '', date: r.published_date || null,
        content: r.raw_content || null,
      })),
      summary: (data.answer || '').trim() || null,
    };
  },
  async firecrawl(query, { news, site, sites, page, recent }, key) {
    const body = { query, sources: news ? ['news', 'web'] : ['web'], limit: 6, country: 'US' };
    if (site) body.includeDomains = [site];
    else if (sites) body.includeDomains = sites;
    if (recent) body.tbs = recent === 'week' ? 'qdr:w' : 'qdr:m';
    if (page) { body.limit = 2; body.scrapeOptions = { formats: [{ type: 'markdown' }] }; }
    const data = await post('https://api.firecrawl.dev/v2/search', { Authorization: `Bearer ${key}` }, body, 25000);
    const items = [...(data.data?.news || []), ...(data.data?.web || [])];
    return {
      results: items.filter((r) => r.url).map((r) => ({
        title: r.title || r.url, url: r.url, snippet: r.snippet || r.description || '', date: r.date || null,
        content: r.markdown || null,
      })),
      summary: null,
    };
  },
  async you(query, { site, sites, page, recent }, key) {
    const body = { query, count: 6, extraction: { extraction_mode: page ? 'full_page' : 'highlights' } };
    if (site) body.include_domains = [site];
    else if (sites) body.include_domains = sites;
    if (recent) body.freshness = recent;
    const data = await post('https://ydc-index.io/v1/search', { 'X-API-Key': key }, body, page ? 30000 : 20000);
    const items = [...(data.results?.news || []), ...(data.results?.web || [])].slice(0, 8);
    return {
      results: items.filter((r) => r.url).map((r) => {
        const highlights = r.contents?.highlights || r.snippets || [];
        return {
          title: r.title || r.url, url: r.url, snippet: [r.description || '', ...highlights].filter(Boolean).join(' '),
          date: r.page_age || null, content: r.contents?.markdown || r.contents?.full_page || r.contents?.text || null,
        };
      }),
      summary: null,
    };
  },
};

async function searchWithFallback(query, options, keys, first) {
  const order = [first, ...['tavily', 'firecrawl', 'you'].filter((p) => p !== first && keys[p])];
  let lastError = new Error(`Add your ${first} key in Settings to search the web.`);
  for (const name of order) {
    if (!keys[name]) continue;
    try { return await providers[name](String(query).slice(0, 380), options, keys[name]); } catch (error) { lastError = error; }
  }
  throw lastError;
}

// One page in full (Tavily extract, else Firecrawl scrape).
async function readPage(url, keys) {
  try {
    if (keys.tavily) {
      const data = await post('https://api.tavily.com/extract', { Authorization: `Bearer ${keys.tavily}` },
        { urls: [url], format: 'markdown' }, 15000);
      const text = data.results?.[0]?.raw_content;
      if (text) return text;
    }
    if (keys.firecrawl) {
      const data = await post('https://api.firecrawl.dev/v2/scrape', { Authorization: `Bearer ${keys.firecrawl}` },
        { url, formats: ['markdown'] }, 20000);
      if (data.data?.markdown) return data.data.markdown;
    }
  } catch { /* the preview will do */ }
  return null;
}

// Carries out the engine's search steps until it's done.
async function runSearch(state, keys, provider, progress) {
  let current = state;
  for (let i = 0; i < 20 && current.step.kind !== 'done'; i += 1) {
    const step = current.step;
    if (step.activity) progress(step.activity);
    let result = null;
    if (step.kind === 'search') {
      result = await Promise.all(step.calls.map((call) => searchWithFallback(call.query, call.opts, keys, provider)
        .then((found) => ({ tag: call.tag, ...found }))
        .catch((error) => ({ tag: call.tag, error: String(error.message || error) }))));
    } else if (step.kind === 'complete') {
      result = await complete(step.system, step.user, step.maxTokens);
    } else if (step.kind === 'read') {
      result = await readPage(step.url, keys);
    }
    current = E.searchNext(current, result, Date.now());
  }
  return current.step.outcome || { results: [], summary: null, trace: {} };
}

// ---------- What the brain did, for the 👎 button ----------
//
// The last 30 answers' traces, keyed by the user's question. A 👎 in the app sends the question
// and answer; the brain adds its trace and saves it all to ~/.qwen-app/feedback.jsonl, which
// becomes a new case in scripts/test-engine.js.
const traces = new Map();
function remember(question, trace) {
  if (!question) return;
  traces.delete(question);
  traces.set(question, { at: new Date().toISOString(), version: VERSION, engine: E.VERSION, ...trace });
  while (traces.size > 30) traces.delete(traces.keys().next().value);
}

async function feedback(req, res) {
  let raw = '';
  for await (const chunk of req) raw += chunk;
  const body = JSON.parse(raw || '{}');
  const question = String(body.question || '').slice(0, 2000);
  const entry = {
    at: new Date().toISOString(),
    question,
    answer: String(body.answer || '').slice(0, 4000),
    model: body.model || null,
    note: body.note || null,
    trace: traces.get(question) || null,
  };
  const file = path.join(os.homedir(), '.qwen-app', 'feedback.jsonl');
  fs.appendFileSync(file, `${JSON.stringify(entry)}\n`);
  log(`[feedback] ${JSON.stringify(question.slice(0, 120))}`);
  res.writeHead(200, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify({ ok: true, trace: entry.trace }));
}

// ---------- The chat endpoint ----------

// Streams the model's answer to the app. With `gate`, holds back the first ~80 characters: if they
// read like a dead end ("I couldn't find…"), nothing is sent and it returns 'dead-end'.
async function streamAnswer(res, base, messages, { gate, isClosed }) {
  const upstream = await fetch(`${base}/v1/chat/completions`, {
    method: 'POST', headers: modelHeaders(), body: JSON.stringify({ model: 'local', messages, stream: true }),
  });
  if (!upstream.ok || !upstream.body) {
    const text = await upstream.text().catch(() => '');
    res.write(`data: ${JSON.stringify({ qwen: { error: `Model error ${upstream.status}. ${text.slice(0, 200)}` } })}\n\n`);
    return 'error';
  }
  const decoder = new TextDecoder();
  let pending = '';
  let held = [];
  let heldText = '';
  let open = !gate;
  for await (const piece of upstream.body) {
    if (isClosed()) return 'closed';
    pending += decoder.decode(piece, { stream: true });
    let cut;
    while ((cut = pending.indexOf('\n\n')) >= 0) {
      const event = pending.slice(0, cut + 2);
      pending = pending.slice(cut + 2);
      if (event.startsWith('data: [DONE]')) continue;
      if (open) { res.write(event); continue; }
      held.push(event);
      try { heldText += JSON.parse(event.slice(6)).choices?.[0]?.delta?.content || ''; } catch { /* not JSON */ }
      if (heldText.length >= 80) {
        if (E.isDeadEnd(heldText)) {
          try { upstream.body.cancel?.(); } catch { /* ignore */ }
          return 'dead-end';
        }
        held.forEach((e) => res.write(e));
        held = [];
        open = true;
      }
    }
  }
  if (!open) {
    if (gate && E.isDeadEnd(heldText)) return 'dead-end';
    held.forEach((e) => res.write(e));
  }
  res.write('data: [DONE]\n\n');
  return 'ok';
}

async function chat(req, res) {
  let raw = '';
  for await (const chunk of req) raw += chunk;
  const body = JSON.parse(raw || '{}');
  const options = body.qwen || {};
  const history = (body.messages || []).filter((m) => m && m.role && typeof m.content === 'string');
  const keys = {
    tavily: req.headers['x-tavily-key'] || '', firecrawl: req.headers['x-firecrawl-key'] || '',
    you: req.headers['x-you-key'] || '',
  };
  const provider = ['tavily', 'firecrawl', 'you'].includes(req.headers['x-search-provider'])
    ? req.headers['x-search-provider'] : 'tavily';
  const city = options.city || '';
  // The phone's time zone, so "tonight" means the same thing as on the phone.
  const tz = Number.isFinite(options.tz) ? options.tz : undefined;
  const detailed = options.detailed === true;

  res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache', Connection: 'keep-alive' });
  const meta = (data) => res.write(`data: ${JSON.stringify({ qwen: data })}\n\n`);
  const progress = (text) => meta({ activity: text });
  let closed = false;
  res.on('close', () => { closed = true; });

  // Is the fast model up? Asked now, in parallel with everything below.
  const fastUp = online(FAST);
  // What kind of message: the rules, or the fast model when the rules can't tell.
  let turn = 'new';
  if (!options.reuse) {
    turn = E.turnByRules(history);
    if (E.turnUnsure(history)) {
      progress('Thinking…');
      const prompt = E.turnPrompt(history);
      turn = E.parseTurn(await complete(prompt.system, prompt.user, prompt.maxTokens), turn);
    }
  }
  const research = options.research === true && turn !== 'reaction' && turn !== 'about_last';
  const reading = E.understand({
    messages: history, now: Date.now(), tz, city, config: options.config || {}, turn,
    always: options.searchAlways !== false, auto: options.searchAuto !== false, detailed, research,
    retry: Boolean(options.reuse),
  });
  const search = reading.search;
  const plan = search ? search.plan : null;
  log(`[turn] ${reading.turn}${search ? ` -> ${plan.type}${search.needed ? '' : ' (no search)'}` : ''}`);
  const trace = { turn: reading.turn, plan: plan ? plan.type : null, searchFor: search ? search.question : null };

  let sources = options.reuse?.sources || null;
  let summary = options.reuse?.summary || null;
  let note = null;
  let searchedNow = false;
  if (!sources && search && (search.needed || research)) {
    const state = E.searchStart({ question: search.question, plan, now: Date.now(), tz, city, research, config: options.config || {} });
    const outcome = await runSearch(state, keys, provider, progress);
    sources = outcome.results;
    summary = outcome.summary;
    searchedNow = true;
    Object.assign(trace, outcome.trace || {});
    if (!sources.length) note = outcome.error || 'No web results found.';
    log(`[${plan.type}] ${JSON.stringify(search.question.slice(0, 120))} -> ${JSON.stringify(outcome.query)} (${sources.length} results)${outcome.trace?.refined ? ` checked ${JSON.stringify(outcome.trace.refined)}` : ''}`);
  }
  if (closed) return;

  const build = (found, foundSummary) => {
    const system = E.systemPrompt({ extra: options.systemPrompt, lines: options.lines || [], detailed, turn: reading.turn, now: Date.now(), tz });
    const messages = [{ role: 'system', content: system }, ...history];
    const last = messages.length - 1;
    if (found && found.length && messages[last].role === 'user') {
      const notes = E.searchContext({ results: found, summary: foundSummary, detailed, plan: plan ? plan.type : 'fact', research, rules: options.rules || [], now: Date.now(), tz });
      messages[last] = { role: 'user', content: `${notes}\n\nQuestion: ${messages[last].content}` };
    }
    return messages;
  };
  const searched = Boolean(sources && sources.length);
  if (searched) progress(research ? `Reading ${Math.min(sources.length, 5)} articles…` : 'Reading results…');
  const pageText = Boolean(sources && sources.some((s) => String(s.content || '').length > 0));
  let chosen = E.pickTier({ messages: history, searched, pageText, plan: searched && plan ? plan.type : null, detailed, research, forceSmart: options.forceSmart === true });
  if (chosen === 'fast' && !(await fastUp)) chosen = 'smart';
  const base = chosen === 'fast' ? FAST : SMART;
  const shown = (list) => (list && list.length ? list.map(({ content, ...rest }) => rest) : null);
  trace.model = chosen;
  remember(reading.latest, trace);
  meta({ model: await modelName(base), sources: shown(sources), summary, note, activity: null });

  const isClosed = () => closed;
  const first = await streamAnswer(res, base, build(sources, summary), { gate: searchedNow && !research, isClosed });
  if (first === 'dead-end' && !closed && search) {
    // Gave up: search once more another way (plain words, no news mode, thorough), then the 9B answers.
    progress('Looking again…');
    const state = E.searchStart({
      question: search.question, plan: { ...plan, news: false, deep: true, pages: Math.max(plan.pages, 1) },
      retrying: true, now: Date.now(), tz, city,
    });
    const again = await runSearch(state, keys, provider, progress);
    const seen = new Set(again.results.map((r) => r.url));
    sources = [...again.results, ...(sources || []).filter((r) => !seen.has(r.url))];
    summary = again.summary || summary;
    trace.retry = { query: again.query, results: again.results.slice(0, 8).map((r) => r.url) };
    remember(reading.latest, trace);
    meta({ model: await modelName(SMART), sources: shown(sources), summary, note: null, activity: null });
    await streamAnswer(res, SMART, build(sources, summary), { gate: false, isClosed });
  }
  res.end();
}

async function startServer() {
  await ensureEngine();
  const server = http.createServer(async (req, res) => {
    const url = req.url.split('?')[0];
    if (!authorized(req)) {
      res.writeHead(401, { 'Content-Type': 'application/json' });
      return res.end('{"error":"wrong key"}');
    }
    try {
      if (req.method === 'GET' && url === '/health') {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        return res.end(JSON.stringify({ ok: true, version: VERSION, engine: E.VERSION }));
      }
      if (req.method === 'POST' && url === '/v1/chat/completions') return await chat(req, res);
      if (req.method === 'POST' && url === '/feedback') return await feedback(req, res);
      res.writeHead(404, { 'Content-Type': 'application/json' });
      return res.end('{"error":"not found"}');
    } catch (error) {
      log('error', error);
      if (!res.headersSent) res.writeHead(500, { 'Content-Type': 'application/json' });
      return res.end(JSON.stringify({ error: String(error) }));
    }
  });

  server.listen(PORT, '0.0.0.0', () => log(`Qwen brain ${VERSION} (engine ${E.VERSION}) listening on ${PORT}`));

  // Keep the Mac from sleeping while the brain runs, so Qwen answers from anywhere. -i: no idle
  // sleep; -s: no system sleep while plugged in. The screen can still turn off. caffeinate exits
  // by itself when the brain does (-w).
  try {
    const awake = spawn('/usr/bin/caffeinate', ['-i', '-s', '-w', String(process.pid)], { stdio: 'ignore' });
    awake.on('error', (error) => log('caffeinate failed', error.message));
    log('Keeping the Mac awake while plugged in');
  } catch (error) {
    log('caffeinate failed', error.message);
  }
}

if (require.main === module) {
  startServer().catch((error) => { log('brain failed to start', error); process.exit(1); });
}

module.exports = { runSearch, startServer, VERSION };
