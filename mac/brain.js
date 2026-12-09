// Qwen brain: decides whether to search, searches the web, picks the model and builds the prompt,
// then streams the model's reply back to the app. Runs as the com.hotwheelz3000.qwen-brain
// LaunchAgent on port 8083, updated from GitHub by update.sh, so changes here reach the app
// without a new app build. Node standard library only (needs Node 18+ for fetch).
//
// The app sends: POST /v1/chat/completions with the server key, the search keys in headers
// (X-Tavily-Key, X-Firecrawl-Key, X-You-Key, X-Search-Provider) and
// { messages, qwen: { searchAuto, forceSmart, systemPrompt, reuse: { sources, summary } } }.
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

const VERSION = '18';
const PORT = Number(process.env.QWEN_BRAIN_PORT || 8083);
const SMART = 'http://127.0.0.1:8080';
const FAST = 'http://127.0.0.1:8082';
const KEY_FILE = path.join(os.homedir(), 'models', 'key.txt');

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

// ---------- When to search (same rules as the app's SearchDecision) ----------

const FRESH_WORDS = new Set(['latest', 'today', 'tonight', 'yesterday', 'tomorrow', 'news', 'current', 'currently',
  'recent', 'recently', 'now', 'score', 'scores', 'standings', 'price', 'prices', 'stock', 'weather', 'forecast',
  'election', 'schedule', 'released', 'release', 'trending', 'won', 'wins', 'winner', '2024', '2025',
  '2026', '2027', 'upcoming', 'live', 'rumor', 'rumors', 'playoffs', 'finals']);
const FRESH_PHRASES = ['who won', 'who is the', "who's the", 'right now', 'this week', 'this month', 'this year',
  'last night', 'last week', 'how much is', 'how much does', 'what happened', 'is it true', 'when does', 'when is',
  'box office', 'new album', 'new song'];
const OFFLINE_STARTS = ['write', 'rewrite', 'summarize', 'translate', 'fix', 'help me write', 'poem', 'story',
  'draft', 'brainstorm', 'calculate', 'proofread', 'reword'];
const BREAKING = new Set(['today', 'tonight', 'yesterday', 'now', 'live', 'breaking', 'latest', 'score', 'scores',
  // Things that happen to people, places and companies: news, so search the news first.
  'closing', 'closed', 'closes', 'shut', 'shutting', 'shuts', 'bankrupt', 'bankruptcy', 'died', 'dies', 'dead', 'death', 'fired', 'arrested', 'charged', 'sued', 'lawsuit', 'announced', 'announces', 'cancelled', 'canceled', 'recall', 'recalled', 'traded', 'signed', 'signs', 'injured', 'injury', 'resigned', 'resigns', 'happened', 'happening', 'news', 'update', 'reopening', 'divorce', 'outage', 'strike', 'layoffs', 'protest', 'verdict', 'acquired', 'merger', 'banned']);
const PAGE_WORDS = ['recipe', 'ingredients', 'instructions', 'step by step', 'steps to', 'how to make',
  'how do i make', 'how to cook', 'how to bake', 'guide', 'tutorial', 'directions', 'scores', 'results',
  'standings', 'schedule', 'scoreboard'];
const SEARCH_PHRASES = ['search', 'look up', 'lookup', 'google', 'online', 'on the web', 'from the web',
  'the internet', 'website', 'web site', 'find me', 'link to'];
const FOLLOW_UP = ['what about', 'how about', 'and ', 'also', 'more', 'from the', 'from ', 'on the web', 'search',
  'look it up', 'same', 'that', 'this', 'it ', 'them', 'those', 'why', 'really', 'source', 'where'];
const ACKS = new Set(['thanks', 'thank you', 'thx', 'ty', 'ok', 'okay', 'k', 'cool', 'nice', 'great', 'lol', 'lmao',
  'yes', 'no', 'yep', 'nope', 'got it', 'perfect', 'awesome', 'bet', 'word', 'good', 'wow', 'hi', 'hello', 'hey']);

const wordsOf = (text) => new Set(text.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean));

// Sites people name without ".com": Reddit whenever it's mentioned, the others after "on/from/in".
const NAMED_SITES = [['youtube', 'youtube.com'], ['wikipedia', 'wikipedia.org'], ['imdb', 'imdb.com'],
  ['rotten tomatoes', 'rottentomatoes.com'], ['yelp', 'yelp.com'], ['amazon', 'amazon.com'],
  ['allrecipes', 'allrecipes.com'], ['genius', 'genius.com'], ['espn', 'espn.com'], ['tiktok', 'tiktok.com'],
  ['twitter', 'x.com'], ['letterboxd', 'letterboxd.com'], ['goodreads', 'goodreads.com'], ['github', 'github.com'],
  ['stack overflow', 'stackoverflow.com'], ['tripadvisor', 'tripadvisor.com'], ['pitchfork', 'pitchfork.com'],
  ['metacritic', 'metacritic.com']];
const OPINION_WORDS = ['review', 'reviews', 'worth it', 'recommend', 'recommendation', 'best ', 'opinion',
  'opinions', 'thoughts on', 'people say', 'people think', 'is it good', 'any good', 'which is better', ' vs ',
  'versus', 'should i buy', 'should i get', 'experience with', 'overrated', 'underrated', 'tips for'];
// "Best" about a measurable thing (a state, a season, a temperature, who makes the most…) is a fact,
// not an opinion: "best state to grow strawberries" has an answer in USDA numbers, not Reddit threads.
const FACT_BEST = /\bbest (state|states|country|countries|region|regions|city for|cities for|time|times|month|months|season|seasons|day|days|year|age|soil|climate|temperature|temp|conditions|zone|altitude|latitude|way to (store|keep|grow|plant|preserve|freeze|thaw|reheat|clean|remove)|place to (grow|plant|see|watch|view))\b/i;
const FACT_WORDS = /\b(which (state|country|city)|most (produced|grown|populous)|largest producer|top producer|produces the most|grows the most|leading producer|ranked|ranking|statistics|stats on|how many|how much|percent|percentage|record|highest|lowest|tallest|biggest|smallest)\b/i;
const wantsOpinions = (text) => {
  const padded = ` ${text.toLowerCase()} `;
  const hits = OPINION_WORDS.filter((w) => padded.includes(w));
  if (!hits.length) return false;
  // Only "best" matched and it's about a measurable thing: a fact question.
  if (hits.every((w) => w === 'best ') && (FACT_BEST.test(text) || FACT_WORDS.test(text))) return false;
  return true;
};

function site(text) {
  const lower = text.toLowerCase().replace(/\s+\.\s*/g, '.');
  const all = [...lower.matchAll(/\b((?:[a-z0-9-]+\.)+(?:com|org|net|io|co|gov|edu|tv|dev|app|me|us|uk|ca|news|info|ai|fm))\b/g)];
  if (all.length) return all[all.length - 1][1].replace(/^www\./, '');
  if (/\b(reddit|subreddit|r\/[a-z0-9_]+)\b/.test(lower)) return 'reddit.com';
  for (const [name, domain] of NAMED_SITES) {
    if (new RegExp(`\\b(on|from|in|at|according to|via)\\s+${name}\\b`).test(lower)) return domain;
  }
  return null;
}

function fromKeywords(text) {
  const lower = text.toLowerCase();
  if (site(text) || SEARCH_PHRASES.some((p) => lower.includes(p))) return true;
  const words = wordsOf(text);
  if ([...words].some((w) => FRESH_WORDS.has(w))) return true;
  if (FRESH_PHRASES.some((p) => lower.includes(p))) return true;
  if (OFFLINE_STARTS.some((p) => lower.startsWith(p))) return false;
  return null;
}

// No model check (it cost 2-5 s): a quick guess with Claude's rule instead. Something specific
// (a name, a number, a product, a place) may have changed, so search; timeless questions,
// writing and chat don't.
const TIMELESS_STARTS = ['explain', 'how does', 'how do', 'how can', 'why ', 'what is a ', 'what is an ',
  "what's a ", 'define', 'tell me a', 'joke', 'hi', 'hey', 'hello', 'help me', 'can you', 'could you', 'give me',
  'make ', 'write', 'list ', 'ideas', 'thank'];
const SPECIFIC_WORDS = ['price', 'cost', 'open', 'near', 'review', 'recipe', 'buy', 'best', 'cheapest', 'hours',
  'address', 'phone number', 'release', 'tickets', 'where to', 'where can'];

function quickGuess(text) {
  const lower = text.toLowerCase().trim();
  if (SPECIFIC_WORDS.some((w) => lower.includes(w))) return true;
  // A name (a capitalized word after the first) can change, even in a "why" question.
  if (text.split(/\s+/).slice(1).some((w) => /^[A-Z]/.test(w) && w.length > 1 && w !== 'I' && !w.startsWith("I'"))) {
    return true;
  }
  if (TIMELESS_STARTS.some((w) => lower.startsWith(w))) return false;
  return /\d/.test(text);
}

// Always search, so answers never come from the model's out-of-date memory, except for writing
// jobs and small talk, where the web adds nothing.
const CHAT_STARTS = ['write', 'rewrite', 'translate', 'proofread', 'reword', 'summarize', 'poem', 'story',
  'tell me a joke', 'joke', 'brainstorm', 'draft', 'hi', 'hey', 'hello', 'good morning', 'good night',
  'how are you', 'thank', 'thanks', 'thank you', 'thx', 'ty', 'ok', 'okay', 'cool', 'nice', 'lol', 'got it'];

async function needsSearch(text, always = true) {
  if (!always) return needsSearchSelective(text);
  const lower = text.toLowerCase().trim();
  return !CHAT_STARTS.some((w) => lower === w || lower.startsWith(`${w} `) || lower.startsWith(`${w},`));
}

async function needsSearchSelective(text) {
  const decided = fromKeywords(text);
  if (decided !== null) return decided;
  // Something happened (closing, died, traded…): always look up the latest.
  return isBreaking(text) || quickGuess(text);
}

// ---------- Conversation: what kind of message is this? ----------
//
//   reaction    a comment on the last answer ("that's it?", "wow", "lol"): reply naturally, no search
//   about_last  a question the conversation already answers ("why?", "which one?"): no search
//   follow_up   needs new info on the same topic ("what about tomorrow?"): search, joined with the topic
//   new         a different subject: search on its own
const REACTION = /^(that'?s (it|all|crazy|wild|cool|nice|great|good|funny|sad)|is that (it|all|right|true)|really|wow|whoa|nice|cool|ok(ay)?|lol|lmao|haha+|damn|dang|crazy|wild|interesting|no way|for real|fr|seriously|got it|thanks?( you)?|thank you|thx|great|awesome|perfect|bet|word|facts|true|hmm+|oh+|ah+|yikes|sheesh|ugh|nah|yep|yup|yes|no)\b[\s.!?]*$/i;

// The quick, rule-based answer; also the fallback when the model doesn't reply.
function turnKindByRules(history) {
  const asks = history.filter((m) => m.role === 'user');
  const last = String(asks[asks.length - 1]?.content || '').trim();
  if (!history.some((m) => m.role === 'assistant')) return 'new';
  if (REACTION.test(last)) return 'reaction';
  const words = last.split(/\s+/).filter(Boolean);
  const namesSubject = Boolean(site(last))
    || words.slice(1).some((w) => /^[A-Z]/.test(w) && w.length > 1 && w !== 'I' && !w.startsWith("I'"));
  if (!namesSubject && words.length <= 3 && /^(why|how come|how|which|who|what do you mean|what does that mean|huh|wait)\b/i.test(last)) {
    return 'about_last';
  }
  const lower = last.toLowerCase();
  if (!namesSubject && (words.length <= 4 || (words.length <= 10 && FOLLOW_UP.some((p) => lower.startsWith(p))))) {
    return 'follow_up';
  }
  return 'new';
}

const POINTS_BACK = /\b(it|its|that|this|those|these|they|them|their|he|him|his|she|her|there|then|same|one|ones|else|instead|also|too)\b/i;
function clearlyNew(history) {
  const asks = history.filter((m) => m.role === 'user');
  const last = String(asks[asks.length - 1]?.content || '').trim();
  const words = last.split(/\s+/).filter(Boolean);
  const namesSubject = Boolean(site(last))
    || words.slice(1).some((w) => /^[A-Z]/.test(w) && w.length > 1 && w !== 'I' && !w.startsWith("I'"));
  if (namesSubject && words.length >= 3) return true;
  return words.length >= 7 && !POINTS_BACK.test(last);
}

// The fast model reads the last few messages and names the kind (1-2 s); rules if it can't.
async function turnKind(history) {
  const ruled = turnKindByRules(history);
  if (!history.some((m) => m.role === 'assistant')) return 'new';
  if (ruled === 'reaction') return 'reaction';
  // A clear new question skips the model (it costs 2-5 s on the iMac): one that names its own
  // subject, or a full question that doesn't point back at the last answer.
  if (ruled === 'new' && clearlyNew(history)) return 'new';
  const recent = history.slice(-4).map((m) => `${m.role === 'user' ? 'User' : 'Assistant'}: ${String(m.content).slice(0, 300)}`).join('\n');
  const system = 'Classify the LAST user message in this chat. Reply with exactly one word:\n'
    + 'reaction - a comment or feeling about the last answer, no real question (e.g. "that\'s it?", "wow", "nice")\n'
    + 'about_last - a question the chat already answers or that asks about the last answer (e.g. "why?", "which one won?", "what does that mean?")\n'
    + 'follow_up - needs new information about the same topic (e.g. "what about tomorrow?", "and the Lakers?")\n'
    + 'new - a different subject';
  const reply = (await complete(system, recent, 4) || '').toLowerCase();
  for (const kind of ['about_last', 'follow_up', 'reaction', 'new']) {
    if (reply.includes(kind) || reply.includes(kind.replace('_', ' '))) return kind;
  }
  return ruled;
}

function searchQuestion(messages, kind = null) {
  const asks = messages.filter((m) => m.role === 'user').map((m) => String(m.content || ''));
  if (!asks.length) return null;
  const last = asks[asks.length - 1];
  const lower = last.toLowerCase().trim();
  if (ACKS.has(lower.replace(/[^\p{L}\p{N} ]/gu, '').trim())) return null;
  if (asks.length < 2) return last;
  if (kind === 'follow_up') return `${asks[asks.length - 2]}\nFollow-up: ${last}`;
  if (kind === 'new') return last;
  const count = lower.split(/\s+/).filter(Boolean).length;
  // A message that names its own subject (a name, a site) stands alone, however short.
  const namesSubject = Boolean(site(last))
    || last.split(/\s+/).slice(1).some((w) => /^[A-Z]/.test(w) && w.length > 1 && w !== 'I' && !w.startsWith("I'"));
  const followUp = !namesSubject && (count <= 4 || (count <= 10 && FOLLOW_UP.some((p) => lower.startsWith(p))));
  return followUp ? `${asks[asks.length - 2]}\nFollow-up: ${last}` : last;
}

// ---------- When a question is about ----------
// The same words as the app's TimeIntent (check-parity.js keeps them identical): past ("last
// night", "who won"), now ("right now"), next ("next", "upcoming", "when is"), or a plain day.
const PAST_WORDS = ['last night', 'yesterday', 'last week', 'who won', 'did they win', 'how did', 'final score', 'what was the score', 'results from', 'earlier today', 'this morning\'s', 'ago', 'when was', 'when did', 'last time'];
const NOW_WORDS = ['right now', 'live score', 'live game', 'playing now', 'on now', 'currently', 'at the moment', 'still going', 'in progress'];
const NEXT_WORDS = ['next', 'upcoming', 'coming up', 'when is', 'when\'s', 'when do', 'when does', 'when are', 'when will', 'what time is', 'what time does', 'what time do', 'schedule', 'release date', 'come out', 'comes out', 'coming out', 'premiere', 'starts', 'start time', 'tip off', 'tipoff', 'kickoff', 'kick off'];
const hasPhrase = (phrase, lower) => new RegExp(`(^|[^a-z])${phrase.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}($|[^a-z])`).test(lower);
function timeMode(text) {
  const lower = String(text).toLowerCase().replace(/’/g, "'");
  if (PAST_WORDS.some((w) => hasPhrase(w, lower)) || /\blast (sunday|monday|tuesday|wednesday|thursday|friday|saturday)\b/.test(lower)) return 'past';
  if (NOW_WORDS.some((w) => hasPhrase(w, lower))) return 'now';
  if (NEXT_WORDS.some((w) => hasPhrase(w, lower))) return 'next';
  return 'day';
}
// Added to the results for "what's next" questions, so an answer never gives a date that's gone.
const UPCOMING_RULE = 'The question asks what comes next. Give the next date or event that has not happened yet, with its date. If the results only show dates that have already passed, say when it last happened and that the next one is not announced yet.';

const wantsPage = (text) => PAGE_WORDS.some((w) => text.toLowerCase().includes(w));
const isBreaking = (text) => [...wordsOf(text)].some((w) => BREAKING.has(w)) || /this week|right now/i.test(text);

function dayString(date) {
  return date.toLocaleDateString('en-US', { month: 'long', day: 'numeric', year: 'numeric' });
}

function freshQuery(query) {
  const now = new Date();
  const early = now.getHours() < 5;
  const today = new Date(now); if (early) today.setDate(today.getDate() - 1);
  const yesterday = new Date(today); yesterday.setDate(yesterday.getDate() - 1);
  let q = query.replace(/’/g, "'")
    .replace(/\blast night'?s?\b|\byesterday'?s?\b/gi, dayString(early ? today : yesterday))
    .replace(/\btonight'?s?\b|\btoday'?s?\b/gi, dayString(today));
  if (/\b(19|20)\d{2}\b/.test(q)) return q;
  return `${q} (as of ${now.toLocaleDateString('en-US', { month: 'long', year: 'numeric' })})`;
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
async function modelNameCached(base) {
  const hit = names.get(base);
  if (hit && Date.now() - hit.at < 60000) return hit.name;
  const name = await modelName(base);
  names.set(base, { name, at: Date.now() });
  return name;
}

async function modelName(base) {
  try {
    const res = await fetch(`${base}/v1/models`, { headers: modelHeaders(), signal: AbortSignal.timeout(3000) });
    const body = await res.json();
    const file = String(body.data?.[0]?.id || '').split('/').pop().replace('.gguf', '');
    return file.split('-').slice(0, 2).join(' ').toUpperCase() || 'QWEN';
  } catch { return 'QWEN'; }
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

async function rewriteQuery(question) {
  const today = dayString(new Date());
  const system = `Today is ${today}. Rewrite the user's message as a web search query: 2 to 6 specific keywords, `
    + 'typos fixed, no question words or filler. If it asks about something recent, the latest or current state '
    + 'of something, add the year it most likely refers to. If the message has a "Follow-up:" line, search for what '
    + 'the follow-up asks about the earlier message. Reply with only the query.';
  let q = await complete(system, question.slice(-600), 24);
  if (!q) return null;
  q = q.split('\n')[0].replace(/^[\s"'`.]+|[\s"'`.]+$/g, '');
  return q.length >= 3 ? q : null;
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
  async tavily(query, { news, site: domain, sites, page, recent, deep }, key) {
    const body = { query, topic: news ? 'news' : 'general', max_results: 8, search_depth: deep ? 'advanced' : 'basic',
      include_answer: 'basic', include_published_date: true };
    if (domain) body.include_domains = [domain];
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
  async firecrawl(query, { news, site: domain, sites, page, recent }, key) {
    const body = { query, sources: news ? ['news', 'web'] : ['web'], limit: 6, country: 'US' };
    if (domain) body.includeDomains = [domain];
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
  async you(query, { site: domain, sites, page, recent }, key) {
    const body = { query, count: 6, extraction: { extraction_mode: page ? 'full_page' : 'highlights' } };
    if (domain) body.include_domains = [domain];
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
    try { return await providers[name](query.slice(0, 380), options, keys[name]); } catch (error) { lastError = error; }
  }
  throw lastError;
}

// ---------- Source trust ----------
//
// The app has the same rules for when it searches by itself (Sources/Qwen/SourceTrust.swift and
// SearchDecision.wantsOpinions). scripts/check-parity.js stops the build if the lists differ:
// change both sides together.
//
// Every result gets a kind, and every question type says which kinds it trusts (PLAYBOOK `trust`).
//   official    governments, schools, agencies, leagues and teams, the company itself
//   reference   encyclopedias and medical / science references
//   news        established newsrooms
//   specialist  sites that test, review or publish in one field (RTINGS, Eater, Allrecipes, ESPN…)
//   web         everything else
//   forum       Reddit, Quora, social posts: people's opinions, never proof of a fact
const OFFICIAL = ['who.int', 'un.org', 'europa.eu', 'nba.com', 'nfl.com', 'mlb.com', 'nhl.com', 'wnba.com',
  'mlssoccer.com', 'premierleague.com', 'formula1.com', 'ufc.com', 'apple.com', 'support.apple.com', 'google.com',
  'microsoft.com', 'samsung.com', 'amazon.com', 'irs.gov', 'fda.gov', 'nasa.gov', 'noaa.gov', 'weather.gov',
  'census.gov', 'usda.gov', 'cdc.gov', 'nih.gov', 'gc.ca', 'gov.uk', 'canada.ca', 'nps.gov', 'faa.gov', 'dmv.ca.gov',
  'lacity.gov', 'lacounty.gov', 'metro.net', 'ucanr.edu', 'fao.org', 'worldbank.org', 'imf.org', 'oecd.org',
  'olympics.com', 'fifa.com', 'uefa.com', 'grammy.com', 'oscars.org', 'emmys.com'];
const REFERENCE = ['wikipedia.org', 'britannica.com', 'mayoclinic.org', 'clevelandclinic.org', 'webmd.com',
  'medlineplus.gov', 'healthline.com', 'hopkinsmedicine.org', 'nature.com', 'science.org', 'sciencedirect.com',
  'nationalgeographic.com', 'smithsonianmag.com', 'investopedia.com', 'merriam-webster.com', 'dictionary.com',
  'history.com', 'khanacademy.org', 'worldatlas.com', 'statista.com', 'ourworldindata.org', 'pewresearch.org',
  'almanac.com', 'extension.org', 'imdb.com', 'baseball-reference.com', 'basketball-reference.com',
  'pro-football-reference.com', 'hockey-reference.com', 'fbref.com', 'timeanddate.com'];
const NEWS = ['apnews.com', 'reuters.com', 'bbc.com', 'bbc.co.uk', 'npr.org', 'nytimes.com', 'wsj.com',
  'washingtonpost.com', 'theguardian.com', 'bloomberg.com', 'cnbc.com', 'cnn.com', 'nbcnews.com', 'cbsnews.com',
  'abcnews.go.com', 'abcnews.com', 'latimes.com', 'laist.com', 'ktla.com', 'nbclosangeles.com', 'abc7.com',
  'sfgate.com', 'sfchronicle.com', 'usatoday.com', 'axios.com', 'politico.com', 'pbs.org', 'time.com',
  'theatlantic.com', 'newsweek.com', 'foxnews.com', 'foxla.com', 'dailynews.com', 'ocregister.com', 'sandiegouniontribune.com',
  'forbes.com', 'businessinsider.com', 'ft.com', 'economist.com', 'aljazeera.com', 'theathletic.com', 'nytimes.com'];
const SPECIALIST = ['espn.com', 'cbssports.com', 'si.com', 'bleacherreport.com', 'yahoo.com/sports',
  'theverge.com', 'techcrunch.com', 'arstechnica.com', 'engadget.com', '9to5mac.com', 'macrumors.com', 'cnet.com',
  'tomsguide.com', 'wired.com', 'pcmag.com', 'rtings.com', 'consumerreports.org', 'wirecutter.com', 'nytimes.com/wirecutter',
  'eater.com', 'theinfatuation.com', 'michelin.com', 'guide.michelin.com', 'allrecipes.com', 'seriouseats.com',
  'foodnetwork.com', 'bonappetit.com', 'epicurious.com', 'simplyrecipes.com', 'budgetbytes.com', 'tasteofhome.com',
  'kingarthurbaking.com', 'cooking.nytimes.com', 'bbcgoodfood.com', 'tastingtable.com', 'variety.com',
  'hollywoodreporter.com', 'deadline.com', 'billboard.com', 'rollingstone.com', 'pitchfork.com', 'stereogum.com',
  'rottentomatoes.com', 'metacritic.com', 'ign.com', 'gamespot.com', 'polygon.com', 'kotaku.com', 'stackoverflow.com',
  'github.com', 'developer.apple.com', 'mozilla.org', 'gardeningknowhow.com', 'thespruce.com', 'bhg.com',
  'thepointsguy.com', 'nerdwallet.com', 'bankrate.com', 'edmunds.com', 'kbb.com', 'caranddriver.com', 'motortrend.com',
  'lonelyplanet.com', 'tripadvisor.com', 'cntraveler.com', 'yelp.com', 'goodreads.com', 'letterboxd.com', 'genius.com'];
const FORUM = ['reddit.com', 'quora.com', 'x.com', 'twitter.com', 'facebook.com', 'instagram.com', 'tiktok.com',
  'threads.net', 'pinterest.com', 'youtube.com', 'medium.com', 'vocal.media', 'substack.com', 'tumblr.com',
  'answers.yahoo.com', 'stackexchange.com', 'discord.com', 'linkedin.com', 'nextdoor.com', 'fandom.com'];
const KINDS = ['official', 'reference', 'news', 'specialist', 'web', 'forum'];

function hostOf(url) {
  try { const u = new URL(url); return { host: u.host.replace(/^www\./, '').toLowerCase(), path: u.pathname.toLowerCase() }; } catch { return null; }
}
const onList = (where, list) => list.some((d) => {
  const [domain, ...rest] = d.split('/');
  const path = rest.length ? `/${rest.join('/')}` : '';
  return (where.host === domain || where.host.endsWith(`.${domain}`)) && (!path || where.path.startsWith(path));
});

// What kind of source a link is (see above).
function trustOf(url) {
  const where = hostOf(url);
  if (!where) return 'web';
  if (onList(where, FORUM)) return 'forum';
  if (/\.(gov|mil)$/.test(where.host) || /\.gov\.[a-z]{2}$/.test(where.host) || onList(where, OFFICIAL)) return 'official';
  if (onList(where, REFERENCE)) return 'reference';
  if (onList(where, SPECIALIST)) return 'specialist';
  if (onList(where, NEWS)) return 'news';
  if (/\.edu$/.test(where.host) || /\.ac\.[a-z]{2}$/.test(where.host)) return 'official';
  return 'web';
}
const isTrusted = (url) => ['official', 'reference', 'news'].includes(trustOf(url));

// Sites the trusted-only search is limited to (a weak first search gets one more try here).
const TRUSTED_SITES = ['wikipedia.org', 'britannica.com', 'usda.gov', 'cdc.gov', 'nih.gov', 'noaa.gov', 'census.gov',
  'nasa.gov', 'ca.gov', 'apnews.com', 'reuters.com', 'npr.org', 'bbc.com', 'nytimes.com', 'latimes.com',
  'mayoclinic.org', 'nationalgeographic.com', 'ucanr.edu', 'extension.org', 'statista.com', 'pbs.org'];

// The words that matter in a question, for checking a result is about the same thing.
const STOP = new Set(['the', 'a', 'an', 'is', 'are', 'was', 'were', 'what', 'whats', "what's", 'who', 'when', 'where',
  'why', 'how', 'do', 'does', 'did', 'to', 'of', 'in', 'on', 'for', 'and', 'or', 'it', 'its', 'my', 'me', 'i', 'you',
  'best', 'good', 'can', 'should', 'with', 'about', 'tell', 'as', 'at', 'by', 'from', 'this', 'that', 'there', 'be',
  'any', 'some', 'get', 'go', 'up', 'out', 'today', 'now', 'latest', 'new', 'news', 'december', 'november', '2026']);
function keyWords(text) {
  return [...wordsOf(String(text || ''))].filter((w) => w.length > 2 && !STOP.has(w)).map((w) => w.replace(/(ies|es|s)$/, ''));
}
function relevance(result, words) {
  if (!words.length) return 1;
  const text = ` ${[...wordsOf(`${result.title} ${result.snippet || ''}`)].map((w) => w.replace(/(ies|es|s)$/, '')).join(' ')} `;
  return words.filter((w) => text.includes(` ${w}`)).length / words.length;
}

// Puts results in the order the question type trusts. For news-like types the date leads within
// trusted sources; for facts the kind of source leads. Off-topic results and forums go last
// (forums are dropped for fact-like types when there's enough else to go on).
function ranked(results, plan = PLAYBOOK.fact, question = '') {
  const order = plan.trust || PLAYBOOK.fact.trust;
  const words = keyWords(question);
  const scored = results.map((r, i) => {
    const kind = trustOf(r.url);
    const at = order.indexOf(kind);
    return { r, i, kind, rank: at < 0 ? order.length : at, d: Date.parse(r.date || '') || null, off: relevance(r, words) === 0 };
  });
  let list = scored;
  if (plan.forums === 'never') {
    const rest = scored.filter((x) => x.kind !== 'forum' && !x.off);
    if (rest.length >= 3) list = scored.filter((x) => x.kind !== 'forum');
  }
  const byDate = plan.fresh && (plan.news || plan.freshness);
  return list.sort((a, b) => {
    if (a.off !== b.off) return a.off ? 1 : -1;
    const aForum = a.kind === 'forum' && plan.forums !== 'mix';
    const bForum = b.kind === 'forum' && plan.forums !== 'mix';
    if (aForum !== bForum) return aForum ? 1 : -1;
    if (byDate) {
      const ga = a.rank <= 2 ? 0 : 1;
      const gb = b.rank <= 2 ? 0 : 1;
      if (ga !== gb) return ga - gb;
      if (a.d && b.d && a.d !== b.d) return b.d - a.d;
    }
    if (a.rank !== b.rank) return a.rank - b.rank;
    if (a.d && b.d && a.d !== b.d) return b.d - a.d;
    return a.i - b.i;
  }).map((x) => x.r);
}

// The same story syndicated on several sites ("AP: …" on five papers) counts once.
function deduped(results) {
  const seen = new Set();
  return results.filter((r) => {
    const key = String(r.title || '').toLowerCase().replace(/\s*[|\-–—:]\s*[^|\-–—:]{2,40}$/, '').replace(/[^a-z0-9]+/g, ' ').trim().slice(0, 70);
    if (key.length < 12) return true;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

// "Why / how / what happened" questions are answered from whole articles, not previews.
// (Events, not how-tos: "how do I make…" is a recipe, "how does X work" is timeless.)
const wantsArticles = (text) => !wantsPage(text)
  && (/^(why|how (did|come)|what happened|what's going on)\b/i.test(text.trim())
    || /\bwhy (is|are|did|was|were|does)\b/i.test(text));

// Recipes, how-tos and other timeless asks: no "as of <month>" in the query, no news re-search.
const timeless = (text) => wantsPage(text) && !isBreaking(text)
  || /^(how (do|does|to|can|should)|what is (a|an)|define|explain)\b/i.test(text.trim());

// Asks about something nearby: add the user's city.
const LOCAL_WORDS = ['near me', 'nearby', 'around me', 'open now', 'open today', 'closest', 'in town',
  'delivery', 'hours', 'is it open', 'still open', 'local'];
const wantsLocal = (text) => LOCAL_WORDS.some((w) => text.toLowerCase().includes(w));

// More than one thing to look up ("X vs Y", "A and B"): one search each, at the same time.
async function splitQueries(question) {
  const lower = question.toLowerCase();
  const multi = / vs\.? | versus |\bcompare\b/.test(lower)
    || (question.split(/\s+/).length > 8 && /\band\b|,|;/.test(lower) && /\?.*\?|\b(and|also)\b.*\b(what|when|who|how|where)\b/.test(lower));
  if (!multi) return null;
  const today = dayString(new Date());
  const system = `Today is ${today}. The user's message asks about more than one thing. Write one short web `
    + 'search query (2 to 6 keywords) for each separate thing it asks, at most 3, one per line. Reply with only the queries.';
  const reply = await complete(system, question.slice(-600), 48);
  if (!reply) return null;
  const queries = reply.split('\n').map((q) => q.replace(/^[\s\-*\d.)"']+|["'\s]+$/g, '')).filter((q) => q.length >= 3).slice(0, 3);
  return queries.length >= 2 ? queries : null;
}

// The newest date among the results, or null when none has one.
function newestDate(results) {
  const times = results.map((r) => Date.parse(r.date || '')).filter((t) => !Number.isNaN(t));
  return times.length ? Math.max(...times) : null;
}

// At most two results per site, so one site can't make up the whole answer; content farms out.
const FARMS = ['answers.com', 'ask.com', 'ehow.com', 'reference.com', 'thenewsglory.com', 'newsbreak.com',
  'msn.com/en-us/news/other', 'pinterest.com', 'scribd.com', 'coursehero.com', 'chegg.com', 'brainly.com'];
function diversified(results) {
  const perHost = new Map();
  return results.filter((r) => {
    let host = '';
    try { host = new URL(r.url).host.replace(/^www\./, ''); } catch { return false; }
    if (FARMS.some((f) => `${host}${new URL(r.url).pathname}`.includes(f))) return false;
    const count = perHost.get(host) || 0;
    perHost.set(host, count + 1);
    return count < 2;
  });
}

// ---------- The playbook: one plan per kind of question ----------
//
// Every question gets exactly one type, and the type's plan decides everything about the search.
// Fixing one type can't change another. scripts/test-brain.js checks real questions against these
// types on every push, so a change that misfiles one never ships.
//
//   fresh      add today's date to the query ("as of December 2026")
//   news       search the news first
//   pages      whole pages to read (0 = previews only)
//   freshness  if the best results are over a month old, search the past month again
//   deep       Tavily's thorough mode (2 credits) for better article text
//   reddit     also read two Reddit threads
//   local      add the user's city
//   trust      the kinds of source this type believes, most trusted first (see Source trust)
//   forums     never: forum posts aren't used when there's enough else · last: used, but last
//              · mix: opinions are the point, so forums sit alongside reviews
//   verify     if no trusted source came back, search once more on trusted sites only
//   tier       fast (4B) or smart (9B) model for the answer
const PLAYBOOK = {
  site:    { fresh: false, news: false, pages: 2, freshness: false, deep: false, reddit: false, local: false, tier: 'fast',
    trust: ['official', 'reference', 'news', 'specialist', 'web', 'forum'], forums: 'mix', verify: false },
  scores:  { fresh: true,  news: true,  pages: 1, freshness: false, deep: false, reddit: false, local: false, tier: 'fast',
    trust: ['specialist', 'official', 'news', 'reference', 'web'], forums: 'never', verify: false },
  recipe:  { fresh: false, news: false, pages: 1, freshness: false, deep: false, reddit: false, local: false, tier: 'fast',
    trust: ['specialist', 'web', 'reference', 'news', 'official'], forums: 'last', verify: false },
  event:   { fresh: true,  news: true,  pages: 2, freshness: true,  deep: true,  reddit: false, local: false, tier: 'smart',
    trust: ['news', 'official', 'reference', 'specialist', 'web'], forums: 'last', verify: true },
  local:   { fresh: false, news: false, pages: 0, freshness: false, deep: false, reddit: false, local: true,  tier: 'fast',
    trust: ['official', 'specialist', 'news', 'web', 'reference'], forums: 'last', verify: false },
  product: { fresh: true,  news: false, pages: 0, freshness: false, deep: false, reddit: true,  local: false, tier: 'fast',
    trust: ['specialist', 'forum', 'reference', 'news', 'official', 'web'], forums: 'mix', verify: false },
  upcoming: { fresh: true, news: false, pages: 0, freshness: true, deep: false, reddit: false, local: false, tier: 'fast',
    trust: ['official', 'news', 'specialist', 'reference', 'web'], forums: 'last', verify: true },
  explain: { fresh: false, news: false, pages: 0, freshness: false, deep: false, reddit: false, local: false, tier: 'smart',
    trust: ['reference', 'official', 'specialist', 'news', 'web'], forums: 'last', verify: true },
  fact:    { fresh: true,  news: false, pages: 0, freshness: false, deep: false, reddit: false, local: false, tier: 'fast',
    trust: ['official', 'reference', 'news', 'specialist', 'web'], forums: 'never', verify: true },
};

const SCORE_WORDS = /\b(score|scores|standings|box score|final score|who won the game|game last night|games tonight)\b/i;

// First match wins; the order is part of the rules.
function classify(question) {
  const text = question;
  if (site(text)) return 'site';
  if (SCORE_WORDS.test(text) && !wantsPage(text.replace(/\bscores?\b/gi, ''))) return 'scores';
  if (wantsPage(text) && !isBreaking(text)) return 'recipe';
  // "Is Target open now" is about a place, not news, even with "now" in it.
  if (wantsLocal(text)) return 'local';
  // "When is the next…", "upcoming", "release date": what hasn't happened yet.
  if (timeMode(text) === 'next') return 'upcoming';
  if (wantsArticles(text) || isBreaking(text)) return 'event';
  if (wantsOpinions(text)) return 'product';
  if (/^(how (do|does|can|should|to)|what is (a|an)|what are|define|explain)\b/i.test(text.trim())) return 'explain';
  return 'fact';
}

const planFor = (question) => ({ type: classify(question), ...PLAYBOOK[classify(question)] });

// The query a plan searches with (before any model rewrite).
function shapedQuery(question, plan, city) {
  let query = question.replace(/\n+Follow-up:\s*/, ' ').replace(/[?!.]+$/, '');
  if (plan.type === 'upcoming' && !/\b(date|dates|schedule|release|when)\b/i.test(query)) query += ' date';
  if (plan.fresh) query = freshQuery(query);
  if (plan.local && city && !query.toLowerCase().includes(city.toLowerCase())) {
    query = `${query.replace(/\b(near me|nearby|around me)\b/gi, '').trim()} ${city}`;
  }
  return query;
}

async function search(question, keys, provider, city, plan = planFor(question), retrying = false) {
  const domain = site(question);
  const plain = question.split(/\s+/).filter(Boolean).length <= 8 && !question.includes('Follow-up:');
  // The retry after a dead end uses the question's own words, never a rewrite.
  let query = plain || retrying ? shapedQuery(question, plan, city) : (await rewriteQuery(question)) || shapedQuery(question, plan, city);
  if (!plain && !retrying && plan.local && city && !query.toLowerCase().includes(city.toLowerCase())) query += ` ${city}`;
  if (domain) query = query.split(domain).join('').trim();
  const page = plan.pages > 0;
  const base = { news: plan.news && !domain, site: domain, page, deep: plan.deep };

  // Several things asked at once: one search per thing, merged.
  const parts = !domain && !retrying ? await splitQueries(question) : null;
  let outcome;
  if (parts) {
    const found = await Promise.all(parts.map((q) =>
      searchWithFallback(plan.fresh ? freshQuery(q) : q, { ...base, page: false }, keys, provider).catch(() => null)));
    const seen = new Set();
    const merged = [];
    // Take turns: first result of each part, then the second of each, and so on.
    for (let i = 0; i < 6; i += 1) {
      for (const result of found) {
        const item = result?.results?.[i];
        if (item && !seen.has(item.url)) { seen.add(item.url); merged.push(item); }
      }
    }
    outcome = { results: merged, summary: null };
  } else {
    outcome = await searchWithFallback(query, base, keys, provider);
  }
  const add = (more, first = false) => {
    const seen = new Set(outcome.results.map((r) => r.url));
    const fresh = more.results.filter((r) => !seen.has(r.url));
    outcome.results = first ? [...fresh, ...outcome.results] : [...outcome.results, ...fresh];
    outcome.summary = outcome.summary || more.summary;
  };
  if (!outcome.results.length && domain) {
    try { outcome = await searchWithFallback(query, { ...base, site: null }, keys, provider); } catch { /* keep */ }
  }
  if (plan.reddit && !domain) {
    try {
      const forum = await searchWithFallback(query, { news: false, site: 'reddit.com', page: false }, keys, provider);
      const seen = new Set(outcome.results.map((r) => r.url));
      outcome.results = [...outcome.results, ...forum.results.filter((r) => !seen.has(r.url)).slice(0, 2)];
    } catch { /* the normal results are enough */ }
  }
  // Thin results: once more with the plain question, then without news mode.
  if (outcome.results.length < 3 && !parts) {
    try { add(await searchWithFallback(shapedQuery(question, plan, city), { ...base, news: false }, keys, provider)); } catch { /* keep */ }
  }
  // Freshness check (only for plans that ask for it).
  const asksAboutPast = /\b(19|20)\d{2}\b/.test(question) && !new RegExp(`\\b${new Date().getFullYear()}\\b`).test(question);
  const newest = newestDate(outcome.results);
  const stale = newest === null || Date.now() - newest > 30 * 24 * 3600 * 1000;
  if (plan.freshness && !domain && !asksAboutPast && stale) {
    try { add(await searchWithFallback(query, { ...base, news: true, recent: 'month' }, keys, provider), true); } catch { /* keep */ }
  }
  if (!domain) outcome.results = parts ? ranked(outcome.results, { ...plan, trust: KINDS, forums: 'last' })
    : ranked(outcome.results, plan, question);
  // Nothing trusted near the top for a fact-like question: once more, on trusted sites only.
  if (plan.verify && !domain && !outcome.results.slice(0, 4).some((r) => isTrusted(r.url))) {
    try {
      const sure = await searchWithFallback(query,
        { ...base, news: false, sites: TRUSTED_SITES }, keys, provider);
      add(sure, true);
      outcome.results = ranked(outcome.results, plan, question);
      outcome.verified = true;
    } catch { /* keep */ }
  }
  outcome.results = diversified(deduped(outcome.results));
  outcome.plan = plan.type;
  outcome.query = query;
  return outcome;
}

// ---------- Check before answering (the way Claude searches) ----------
//
// After the first search, the fast model reads the previews and decides: enough to answer every
// part with the actual name / number / date, or read one page in full, or search again for what's
// missing (a different wording, or the detail that decides between two possible answers). At most
// two extra rounds, about 3-6 s each, and only when a cheap check says the results may fall short.
// The app does the same when it searches by itself (WebSearch.refine); check-parity.js keeps the
// rules below identical on both sides.
const ASSESS_RULES = 'You check web search results before a question is answered. Decide if the results contain the specific facts the question needs: every part of it, with the actual name, number or date. Reply with exactly one line. ENOUGH if they do. READ n if result n probably has the answer on its page but the preview cuts it off. SEARCH followed by a new 2 to 8 word web search for what is missing. If the results point to different answers, search for the detail that decides between them. Use different words from the searches already tried.';
const REFINE_TYPES = ['fact', 'explain', 'event', 'upcoming'];

// Cheap check (no model): the top results mention what the question is about, a trusted source is
// among them, and there is a summary or the question is short. Then the first search is enough.
function looksCovered(question, results, summary) {
  const words = keyWords(question);
  const top = results.slice(0, 3);
  if (!top.length) return false;
  const text = ` ${[...wordsOf(`${top.map((r) => `${r.title} ${r.snippet || ''}`).join(' ')} ${summary || ''}`)]
    .map((w) => w.replace(/(ies|es|s)$/, '')).join(' ')} `;
  const coverage = words.length ? words.filter((w) => text.includes(` ${w}`)).length / words.length : 1;
  const short = question.split(/\s+/).filter(Boolean).length <= 8;
  return coverage >= 0.75 && top.some((r) => isTrusted(r.url)) && (Boolean(summary) || short);
}

function parseVerdict(reply, count) {
  const line = String(reply || '').replace(/<think>[\s\S]*?<\/think>/g, '').trim().split('\n')[0].trim();
  const read = line.match(/^READ\s*\[?(\d)/i);
  if (read && Number(read[1]) >= 1 && Number(read[1]) <= count) return { read: Number(read[1]) - 1 };
  const again = line.match(/^SEARCH[:\s]+(.{3,100})/i);
  if (again) return { search: again[1].replace(/["'`]/g, '').trim() };
  return { enough: true };
}

async function assess(question, results, summary, tried) {
  const lines = [`Today is ${dayString(new Date())}.`, `Question: ${question.replace(/\n+Follow-up:\s*/, ' ')}`,
    `Searches tried: ${tried.join('; ')}`];
  if (summary) lines.push(`Summary: ${summary.slice(0, 200)}`);
  lines.push('Results:');
  results.slice(0, 5).forEach((r, i) => {
    let host = '';
    try { host = new URL(r.url).host.replace(/^www\./, ''); } catch { /* none */ }
    lines.push(`[${i + 1}] ${r.title} (${host}, ${trustOf(r.url)}${r.date ? `, ${r.date}` : ''}): ${String(r.snippet || '').slice(0, 180)}`);
  });
  return parseVerdict(await complete(ASSESS_RULES, lines.join('\n'), 24), Math.min(results.length, 5));
}

// One page in full (Tavily extract, else Firecrawl scrape), for READ.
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

async function refine(question, outcome, keys, provider, plan, progress) {
  if (!REFINE_TYPES.includes(plan.type) || !outcome.results.length) return outcome;
  if (looksCovered(question, outcome.results, outcome.summary)) return outcome;
  const tried = [outcome.query];
  const started = Date.now();
  for (let round = 0; round < 2 && Date.now() - started < 20000; round += 1) {
    progress('Checking the results…');
    const verdict = await assess(question, outcome.results, outcome.summary, tried);
    if (verdict.enough) break;
    if (verdict.read !== undefined) {
      const pick = outcome.results[verdict.read];
      if (!pick || (pick.content || '').length > 400) break;
      progress(`Reading ${sourceName(pick.url) || 'the page'}…`);
      const text = await readPage(pick.url, keys);
      if (!text) break;
      outcome.results = [{ ...pick, content: text }, ...outcome.results.filter((r) => r !== pick)];
      outcome.refined = [...(outcome.refined || []), `read ${pick.url}`];
      break; // a full page is the most there is to read
    }
    if (verdict.search) {
      if (tried.some((q) => q.toLowerCase() === verdict.search.toLowerCase())) break;
      tried.push(verdict.search);
      progress(`Searching ${verdict.search}…`);
      try {
        const more = await searchWithFallback(plan.fresh ? freshQuery(verdict.search) : verdict.search,
          { news: plan.news, site: null, page: false, deep: false }, keys, provider);
        const seen = new Set(outcome.results.map((r) => r.url));
        const fresh = more.results.filter((r) => !seen.has(r.url));
        if (!fresh.length) break;
        outcome.results = diversified(deduped(ranked([...fresh, ...outcome.results], plan, `${question} ${verdict.search}`)));
        outcome.summary = outcome.summary || more.summary;
        outcome.refined = [...(outcome.refined || []), verdict.search];
      } catch { break; }
    }
  }
  return outcome;
}

function cleanPage(text, limit = 3000) {
  let page = text.replace(/!\[[^\]]*\]\([^)]*\)/g, '').replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/https?:\/\/\S+/g, '').replace(/<[^>]+>/g, '');
  const lines = page.split('\n').map((l) => l.trim()).filter((l) => l
    && (l.split(' ').length >= 4 || /\d/.test(l) || l.startsWith('#')));
  let joined = lines.join('\n');
  const start = joined.search(/ingredient|instructions|step 1/i);
  if (start > 0) joined = joined.slice(Math.max(0, start - 200));
  return joined.slice(0, Math.max(limit, 500));
}

function context(results, summary, detailed, upcoming = false) {
  const lines = ['Web search results (they are newer than your training data: trust them over what you remember):', ''];
  if (summary) lines.push(`Search summary: ${summary}`, '');
  lines.push('Results are listed most trusted first. Each one is labeled with the kind of source it is.', '');
  const top = results.slice(0, 5);
  // The first two results with page text are read in full (articles for why/how questions,
  // the recipe or scoreboard page otherwise); the rest are short previews.
  const pages = top.map((r, i) => ((r.content || '').length > 400 ? i : -1)).filter((i) => i >= 0).slice(0, 2);
  top.forEach((r, i) => {
    let host = '';
    try { host = new URL(r.url).host.replace(/^www\./, ''); } catch { /* none */ }
    const kind = trustOf(r.url);
    const label = kind === 'forum' ? 'forum post: personal opinion' : kind === 'web' ? 'website' : `${kind} source`;
    lines.push(`[${i + 1}] ${r.title} (${host} · ${label}${r.date ? `, published ${r.date}` : ''})`);
    lines.push(pages.includes(i) ? cleanPage(r.content, pages.length > 1 ? 2500 : 3000) : String(r.snippet || '').slice(0, 400), '');
  });
  lines.push('Facts (numbers, rankings, records, dates, who/what/where) come from official, reference and news sources. Forum posts are people\'s opinions: use them only for opinions and experiences, say so when you do ("people on Reddit say…"), and never state a forum claim as fact. If only forum posts mention a fact, say it\'s what people are saying, not confirmed.');
  lines.push('Go with what the newest reliable sources agree on. When results disagree, the newest one is usually correct: older ones may describe something still in progress that has since finished.');
  lines.push('If reliable sources genuinely disagree on something that matters to the answer, say so in one short sentence, naming the sources (e.g. "ESPN says X; newer reports say Y").');
  lines.push(detailed
    ? 'Answer the question below from these results in full detail: the important specifics, organized clearly.'
    : ANSWER_LENGTH);
  lines.push('If it asks for scores or results: list every game you find, one per line (winner first with the score), not just one.');
  lines.push("If it asks for a recipe, steps or instructions: pick the single best result that has the full page text and give its complete recipe or steps (ingredients with amounts, then numbered steps). Don't summarize or compare several options.");
  lines.push("No citation markers. Never mention \"search results\" or \"the provided sources\": just answer. If they don't answer it, say in one sentence that you couldn't find it, and what you did find if it's close.");
  if (upcoming) lines.push(`${UPCOMING_RULE} Today is ${dayString(new Date())}.`);
  return lines.join('\n');
}

// ---------- Which model ----------

const SMART_PHRASES = ['explain', 'why ', 'how does', 'how do', 'how can', 'how to', 'compare', 'difference',
  'versus', ' vs', 'write', 'rewrite', 'essay', 'story', 'poem', 'lyrics', 'code', 'script', 'function', 'debug',
  'plan', 'analy', 'summar', 'steps', 'recipe', 'pros and cons', 'should i', 'help me', 'list', 'ideas',
  'brainstorm', 'review', 'translate', 'outline'];

function pickTier(messages, searched, pageText) {
  if (pageText) return 'fast';
  const last = String([...messages].reverse().find((m) => m.role === 'user')?.content || '').toLowerCase();
  if (searched) {
    const reading = ['recipe', 'steps', 'list', 'how to'];
    if (SMART_PHRASES.filter((p) => !reading.includes(p)).some((p) => last.includes(p))) return 'smart';
    return last.split(/\s+/).filter(Boolean).length <= 14 ? 'fast' : 'smart';
  }
  if (last.length > 160 || messages.length > 8) return 'smart';
  if (SMART_PHRASES.some((p) => last.includes(p))) return 'smart';
  return 'fast';
}

// ---------- Deep research ----------
//
// For big questions (the app's Research mode): plan 4-5 searches, run them at once reading whole
// pages, then the 9B writes an organized answer from up to 5 articles. About 1-2 minutes.
async function planResearch(question) {
  const today = dayString(new Date());
  const system = `Today is ${today}. Plan web searches to research the user's question thoroughly. `
    + 'Write 4 or 5 different short search queries (3 to 8 keywords each) that together cover it: the main facts, '
    + 'the latest news, background, and different viewpoints if any. One per line, nothing else.';
  const reply = await complete(system, question.slice(-800), 90);
  const queries = (reply || '').split('\n')
    .map((q) => q.replace(/^[\s\-*\d.)"']+|["'\s]+$/g, '')).filter((q) => q.length >= 3).slice(0, 5);
  if (!queries.length) queries.push(question.replace(/\n+Follow-up:\s*/, ' '));
  return queries;
}

async function research(question, keys, provider, city, progress) {
  progress('Planning the research…');
  const queries = await planResearch(question);
  progress(`Searching ${queries.length} ways…`);
  const found = await Promise.all(queries.map((q) =>
    searchWithFallback(q, { news: false, site: null, page: true, deep: true }, keys, provider).catch(() => null)));
  // Take turns across the searches so each angle is represented, then keep two per site.
  const seen = new Set();
  const merged = [];
  for (let i = 0; i < 8; i += 1) {
    for (const result of found) {
      const item = result?.results?.[i];
      if (item && !seen.has(item.url)) { seen.add(item.url); merged.push(item); }
    }
  }
  const results = diversified(deduped(ranked(merged, { ...PLAYBOOK.explain, forums: 'last' }, question)));
  const summary = found.map((f) => f?.summary).find(Boolean) || null;
  return { results, summary, queries };
}

function researchContext(results, summary) {
  const lines = ['Research notes from several web searches (newer than your training data: trust them over memory):', ''];
  if (summary) lines.push(`Overview: ${summary}`, '');
  const withPages = results.filter((r) => (r.content || '').length > 400).slice(0, 5);
  const rest = results.filter((r) => !withPages.includes(r)).slice(0, 6);
  withPages.forEach((r, i) => {
    let host = '';
    try { host = new URL(r.url).host.replace(/^www\./, ''); } catch { /* none */ }
    lines.push(`[Article ${i + 1}] ${r.title} (${host}${r.date ? `, ${r.date}` : ''})`, cleanPage(r.content, 1600), '');
  });
  rest.forEach((r) => lines.push(`- ${r.title}: ${String(r.snippet || '').slice(0, 300)}`));
  lines.push('');
  lines.push('Write a thorough, well-organized answer to the question below: start with a 2-3 sentence summary, then short headed sections with the important specifics (names, numbers, dates).');
  lines.push('Say which outlet reported key facts in plain words ("the LA Times reported…"). Where sources disagree or something is unconfirmed, say so.');
  lines.push('Never mention "research notes", "search results" or "articles provided". No citation markers.');
  return lines.join('\n');
}

// ---------- What the brain did, for the 👎 button ----------
//
// The last 30 answers' traces (kind of message, plan, query, results, retry), keyed by the
// user's question. A 👎 in the app sends the question and answer; the brain adds its trace and
// saves it all to ~/.qwen-app/feedback.jsonl, which becomes a new case in scripts/test-brain.js.
const traces = new Map();
function remember(question, trace) {
  if (!question) return;
  traces.delete(question);
  traces.set(question, { at: new Date().toISOString(), version: VERSION, ...trace });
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

// How every answer is written (the app has the same lines; check-parity.js keeps them identical).
const ANSWER_STYLE = 'Answer like a knowledgeable friend, in plain words. Put the answer itself in the first sentence. Then give the reason with two or three real specifics (numbers, places, names). If it helps, add one short line on the runner-up or other context. If something about the user (like where they live) makes it useful, end with a short practical tip for them; otherwise skip it. Short paragraphs, no hype words (hands down, undisputed, game changer), no preamble, and no closing questions or caveats unless they matter. A simple fact can be one sentence.';
const ANSWER_LENGTH = 'Answer the question below from these results in that style: a simple fact in a sentence or two, anything else in at most three short paragraphs.';

function systemPrompt(extra, detailed, kind) {
  const today = new Date().toLocaleDateString('en-US', { weekday: 'long', month: 'long', day: 'numeric', year: 'numeric' });
  const lines = [
    `Today's date is ${today}.`,
    ANSWER_STYLE,
    'Use a list only for several items (games, steps, ingredients); otherwise write normal sentences.',
    'Remember the conversation: when the user reacts to or asks about something you said, reply to that, like a person would.',
    "This app searches the web for you when a question needs it. Never say you can't browse or access the internet. If you don't know something, say so in one sentence.",
    'Never mention "search results", "provided results" or "sources" in your answer: answer as if you simply know it.',
  ];
  if (kind === 'reaction') {
    lines.push("The user is reacting to your last answer. Reply naturally in one or two sentences from the conversation (confirm, add a quick relevant detail, or answer what they're getting at). Don't repeat the whole answer.");
  } else if (kind === 'about_last') {
    lines.push("The user is asking about your last answer. Answer from the conversation in a sentence or two. If the conversation truly doesn't have it, say so briefly.");
  }
  if (detailed) lines.push('For this question the user switched on Detailed: give a full, thorough answer with the important specifics, organized with short headings or lists where it helps.');
  if (extra) lines.push(extra);
  return lines.join('\n\n');
}

// "— per LA Times": the main source in plain words.
const SOURCE_NAMES = {
  'espn.com': 'ESPN', 'latimes.com': 'LA Times', 'nytimes.com': 'New York Times', 'apnews.com': 'AP',
  'reuters.com': 'Reuters', 'bbc.com': 'BBC', 'bbc.co.uk': 'BBC', 'npr.org': 'NPR', 'cnn.com': 'CNN',
  'nbcnews.com': 'NBC News', 'cbsnews.com': 'CBS News', 'abcnews.go.com': 'ABC News', 'abcnews.com': 'ABC News',
  'wikipedia.org': 'Wikipedia', 'deadline.com': 'Deadline', 'variety.com': 'Variety', 'ktla.com': 'KTLA',
  'abc7.com': 'ABC7', 'nbclosangeles.com': 'NBC LA', 'laist.com': 'LAist', 'eater.com': 'Eater',
  'theverge.com': 'The Verge', 'techcrunch.com': 'TechCrunch', 'washingtonpost.com': 'Washington Post',
  'theguardian.com': 'The Guardian', 'bloomberg.com': 'Bloomberg', 'cnbc.com': 'CNBC', 'reddit.com': 'Reddit',
  'youtube.com': 'YouTube', 'allrecipes.com': 'Allrecipes', 'foodnetwork.com': 'Food Network',
  'rtings.com': 'RTINGS', 'consumerreports.org': 'Consumer Reports', 'nba.com': 'NBA.com', 'nfl.com': 'NFL.com',
  'billboard.com': 'Billboard', 'rollingstone.com': 'Rolling Stone', 'pitchfork.com': 'Pitchfork',
  'hollywoodreporter.com': 'Hollywood Reporter', 'tastingtable.com': 'Tasting Table', 'qz.com': 'Quartz',
  'usda.gov': 'USDA', 'cdc.gov': 'CDC', 'nih.gov': 'NIH', 'noaa.gov': 'NOAA', 'weather.gov': 'National Weather Service',
  'nasa.gov': 'NASA', 'census.gov': 'Census Bureau', 'fda.gov': 'FDA', 'irs.gov': 'IRS', 'nps.gov': 'National Park Service',
  'ca.gov': 'California state', 'britannica.com': 'Britannica', 'mayoclinic.org': 'Mayo Clinic', 'who.int': 'WHO',
  'clevelandclinic.org': 'Cleveland Clinic', 'nationalgeographic.com': 'National Geographic', 'quora.com': 'Quora',
  'ucanr.edu': 'UC Agriculture', 'statista.com': 'Statista', 'seriouseats.com': 'Serious Eats', 'cnet.com': 'CNET',
  'theinfatuation.com': 'The Infatuation', 'usatoday.com': 'USA Today', 'imdb.com': 'IMDb', 'x.com': 'X',
};
function sourceName(url) {
  let host = '';
  try { host = new URL(url).host.replace(/^www\./, ''); } catch { return null; }
  const known = Object.keys(SOURCE_NAMES).find((d) => host === d || host.endsWith(`.${d}`));
  if (known) return SOURCE_NAMES[known];
  const main = host.split('.').slice(-2, -1)[0] || host;
  // Agencies and schools go by their letters ("NASS", "UCLA"); other sites by their name.
  if (/\.(gov|edu|mil)$/.test(host) && main.length <= 5) return main.toUpperCase();
  return main.charAt(0).toUpperCase() + main.slice(1);
}

// An answer that gave up ("I couldn't find…"): worth one more search before it's shown.
const DEAD_END = /^\s*(i (couldn't|could not|can't|cannot|wasn't able to|was unable to|don't have)|unfortunately|there (is|are) no (information|details|results)|no (information|results)|the (search|provided|available))/i;

// Streams the model's answer to the app. With `gate`, holds back the first ~80 characters: if they
// read like a dead end, nothing is sent and it returns 'dead-end'. `after` is added at the end.
async function streamAnswer(res, base, messages, { gate, after, isClosed }) {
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
      if (event.startsWith('data: [DONE]')) continue; // sent at the very end, after `after`
      if (open) { res.write(event); continue; }
      held.push(event);
      try { heldText += JSON.parse(event.slice(6)).choices?.[0]?.delta?.content || ''; } catch { /* not JSON */ }
      if (heldText.length >= 80) {
        if (DEAD_END.test(heldText)) {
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
    if (gate && DEAD_END.test(heldText)) return 'dead-end';
    held.forEach((e) => res.write(e));
  }
  if (after) res.write(`data: ${JSON.stringify({ choices: [{ delta: { content: after } }] })}\n\n`);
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

  res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache', Connection: 'keep-alive' });
  const meta = (data) => res.write(`data: ${JSON.stringify({ qwen: data })}\n\n`);
  let closed = false;
  res.on('close', () => { closed = true; });

  // Is the fast model up? Asked now, in parallel with everything below, not after the search.
  const fastUp = online(FAST);
  // Reactions and questions about the last answer are answered from the chat, without searching.
  const kind = options.reuse ? 'new' : await turnKind(history);
  const talk = kind === 'reaction' || kind === 'about_last';
  const question = talk ? null : searchQuestion(history, kind);
  const plan = question ? planFor(question) : { type: 'chat', ...PLAYBOOK.fact, tier: 'fast' };
  log(`[turn] ${kind}${question ? ` -> ${plan.type}` : ''}`);
  const asked = String([...history].reverse().find((m) => m.role === 'user')?.content || '');
  const trace = { kind, plan: question ? plan.type : null, searchFor: question };
  let sources = options.reuse?.sources || null;
  let summary = options.reuse?.summary || null;
  let note = null;
  let searchedNow = false;
  const researching = options.research === true && !talk;
  if (researching && !sources) {
    const topic = searchQuestion(history, kind === 'follow_up' ? 'follow_up' : 'new') || asked;
    try {
      const found = await research(topic, keys, provider, city, (text) => meta({ activity: text }));
      sources = found.results;
      summary = found.summary;
      trace.research = found.queries;
      trace.results = sources.slice(0, 10).map((r) => r.url);
      log(`[research] ${JSON.stringify(topic.slice(0, 120))} -> ${found.queries.length} searches, ${sources.length} results`);
      if (!sources.length) note = 'No web results found.';
    } catch (error) {
      note = String(error.message || error);
    }
  } else if (!sources && options.searchAuto !== false && question) {
    meta({ activity: 'Thinking…' });
    if (await needsSearch(question, options.searchAlways !== false)) {
      meta({ activity: 'Searching the web…' });
      try {
        const outcome = await refine(question, await search(question, keys, provider, city, plan), keys, provider, plan,
          (text) => meta({ activity: text }));
        sources = outcome.results;
        summary = outcome.summary;
        searchedNow = true;
        log(`[${plan.type}] ${JSON.stringify(question.slice(0, 120))} -> ${JSON.stringify(outcome.query)} (${sources.length} results)`);
        trace.query = outcome.query;
        if (outcome.refined) { trace.refined = outcome.refined; log(`[${plan.type}] checked -> ${JSON.stringify(outcome.refined)}`); }
        trace.results = sources.slice(0, 8).map((r) => r.url);
        if (!sources.length) note = 'No web results found.';
      } catch (error) {
        note = String(error.message || error);
      }
    }
  }
  if (closed) return;

  const detailed = options.detailed === true;
  const build = (found, foundSummary) => {
    const messages = [{ role: 'system', content: systemPrompt(options.systemPrompt, detailed, kind) }, ...history];
    if (found && found.length) {
      const last = messages.length - 1;
      if (messages[last].role === 'user') {
        const notes = researching ? researchContext(found, foundSummary) : context(found, foundSummary, detailed, plan.type === 'upcoming');
        messages[last] = { role: 'user', content: `${notes}\n\nQuestion: ${messages[last].content}` };
      }
    }
    return messages;
  };
  const searched = Boolean(sources && sources.length);
  if (searched) meta({ activity: researching ? `Reading ${Math.min(sources.length, 5)} articles…` : 'Reading results…' });
  const pageText = Boolean(sources && sources.some((s) => (s.content || '').length > 0));
  let chosen = options.forceSmart || detailed || researching ? 'smart' : searched ? plan.tier : pickTier(history, searched, pageText);
  if (chosen === 'fast' && !(await fastUp)) chosen = 'smart';
  const base = chosen === 'fast' ? FAST : SMART;
  const shown = (list) => (list && list.length ? list.map(({ content, ...rest }) => rest) : null);
  trace.model = chosen;
  remember(asked, trace);
  meta({ model: await modelNameCached(base), sources: shown(sources), summary, note, activity: null });

  const isClosed = () => closed;
  const first = await streamAnswer(res, base, build(sources, summary), {
    gate: searchedNow && !researching, after: '', isClosed,
  });
  if (first === 'dead-end' && !closed) {
    // Gave up: search once more another way (plain words, no news mode, thorough), then answer.
    meta({ activity: 'Looking again…' });
    try {
      const again = await search(question, keys, provider, city, { ...plan, news: false, deep: true, pages: Math.max(plan.pages, 1) }, true);
      const seen = new Set(again.results.map((r) => r.url));
      sources = [...again.results, ...sources.filter((r) => !seen.has(r.url))];
      summary = again.summary || summary;
      log(`[${plan.type}] retry -> ${JSON.stringify(again.query)} (${again.results.length} results)`);
      trace.retry = { query: again.query, results: again.results.slice(0, 8).map((r) => r.url) };
      remember(asked, trace);
    } catch { /* answer from what we have */ }
    const smart = SMART;
    meta({ model: await modelNameCached(smart), sources: shown(sources), summary, note: null, activity: null });
    await streamAnswer(res, smart, build(sources, summary), { gate: false, after: '', isClosed });
  }
  res.end();
}

function startServer() {
const server = http.createServer(async (req, res) => {
  const url = req.url.split('?')[0];
  if (!authorized(req)) {
    res.writeHead(401, { 'Content-Type': 'application/json' });
    return res.end('{"error":"wrong key"}');
  }
  try {
    if (req.method === 'GET' && url === '/health') {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      return res.end(JSON.stringify({ ok: true, version: VERSION }));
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

server.listen(PORT, '0.0.0.0', () => log(`Qwen brain ${VERSION} listening on ${PORT}`));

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

if (require.main === module) startServer();

module.exports = {
  classify, planFor, PLAYBOOK, shapedQuery, needsSearch, searchQuestion, site, sourceName, DEAD_END, turnKindByRules, clearlyNew,
  trustOf, ranked, deduped, wantsOpinions, timeMode, ANSWER_STYLE, ANSWER_LENGTH, looksCovered, parseVerdict, ASSESS_RULES,
};
