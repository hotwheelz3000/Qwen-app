#!/usr/bin/env node
// Checks the engine (mac/engine.js) against real questions before anything ships. The brain and
// the app both run the engine, so this covers both. Run on every push by
// .github/workflows/build-ipa.yml; a failure stops the build.
//
// Every problem reported so far is a case here, with what should have happened. When a question
// is answered wrong (a 👎 report), add it, then fix the engine until this passes. That's how the
// same mistake is kept from coming back.
'use strict';
const path = require('path');
const E = require(path.join(__dirname, '..', 'mac', 'engine.js'));

let failed = 0;
let total = 0;
const fail = (message) => { failed += 1; console.log(`FAIL ${message}`); };
const check = (ok, message) => { total += 1; if (!ok) fail(message); };
const json = (value) => JSON.stringify(value);

// Times of day the cases run at, in Los Angeles (Pacific, UTC-8 in December).
const TZ = -480;
const LA = (day, hour, minute = 0) => Date.UTC(2026, 11, day, hour + 8, minute);
const NOON_TUE = LA(8, 12);           // Tuesday Dec 8, 12:00 p.m.
const LATE_TUE = LA(8, 23, 46);       // Tuesday Dec 8, 11:46 p.m.
const AFTER_MIDNIGHT = LA(9, 0, 30);  // Wednesday Dec 9, 12:30 a.m.

const chat = (...turns) => turns.map((content, i) => ({ role: i % 2 ? 'assistant' : 'user', content }));
const read = (messages, now = NOON_TUE, extra = {}) => E.understand({ messages, now, tz: TZ, city: 'Los Angeles', ...extra });
const ask = (text, now = NOON_TUE, extra = {}) => read(chat(text), now, extra);

// ---------- Routes: where each question goes ----------
// [question, time, route, checks on the result]
const routes = [
  // Weather (Open-Meteo in the app).
  ["What's the weather tomorrow", AFTER_MIDNIGHT, 'weather', (u) => json(u.weather.days) === '[1]' && u.weather.label === 'Tomorrow' && u.weather.place === null && !u.weather.current],
  ["What's the weather for tomorrow and the next day", AFTER_MIDNIGHT, 'weather', (u) => json(u.weather.days) === '[1,2]' && u.weather.place === null],
  ['weather for Chicago tomorrow', NOON_TUE, 'weather', (u) => u.weather.place === 'Chicago' && json(u.weather.days) === '[1]'],
  ['weather in Austin, TX this weekend', NOON_TUE, 'weather', (u) => u.weather.place === 'Austin, TX' && json(u.weather.days) === '[4,5]'],
  ['will it rain tonight', AFTER_MIDNIGHT, 'weather', (u) => json(u.weather.days) === '[0]' && u.weather.label === 'Tonight'],
  ["what's the weather", NOON_TUE, 'weather', (u) => u.weather.current === true],
  ['weather at night', NOON_TUE, 'weather', (u) => u.weather.place === null],
  ['weather next week', NOON_TUE, 'weather', (u) => u.weather.days.length === 7 && u.weather.days[0] === 6],
  ['is it going to rain friday', NOON_TUE, 'weather', (u) => json(u.weather.days) === '[3]'],
  ['train schedule to San Diego', NOON_TUE, 'search', () => true],
  ['a song about rain', NOON_TUE, 'search', () => true],

  // Sports (ESPN in the app).
  ['When is the next NBA game?', LATE_TUE, 'sports', (u) => u.sports.next && u.sports.team === null && u.sports.league === 'nba'],
  ['next Warriors game', NOON_TUE, 'sports', (u) => u.sports.next && u.sports.team === 'warriors'],
  ['Next warriors game home or away', NOON_TUE, 'sports', (u) => u.sports.next && u.sports.team === 'warriors'],
  ['when do the Knicks play', NOON_TUE, 'sports', (u) => u.sports.next && u.sports.team === 'knicks'],
  ['NBA games tonight', NOON_TUE, 'sports', (u) => u.sports.offset === 0 && !u.sports.next],
  ['nba scores tonight', AFTER_MIDNIGHT, 'sports', (u) => u.sports.offset === -1 && u.sports.dayLabel === 'Last night'],
  // Asking what's on after midnight means the day under way ("No NBA games last night" was the
  // answer once, at 12:03 a.m.).
  ['What are the NBA games today?', AFTER_MIDNIGHT, 'sports', (u) => u.sports.offset === 0 && u.sports.dayLabel === 'Today'],
  ['nba games tonight', AFTER_MIDNIGHT, 'sports', (u) => u.sports.offset === 0],
  ['who won the lakers game tonight', AFTER_MIDNIGHT, 'sports', (u) => u.sports.offset === -1],
  ['who won the lakers game last night', NOON_TUE, 'sports', (u) => u.sports.offset === -1 && u.sports.results && u.sports.dayNamed],
  ['who won the lakers game', NOON_TUE, 'sports', (u) => u.sports.offset === 0 && u.sports.results && !u.sports.dayNamed],
  ['Last night nba scores', NOON_TUE, 'sports', (u) => u.sports.offset === -1],
  ['nba scorers last night', NOON_TUE, 'sports', (u) => u.sports.stat === 'points'],
  ['76ers score', NOON_TUE, 'sports', (u) => u.sports.espnTeam === '76ers'],
  ['sixers score', NOON_TUE, 'sports', (u) => u.sports.espnTeam === '76ers'],
  ['nfl games tomorrow', NOON_TUE, 'sports', (u) => u.sports.offset === 1 && u.sports.league === 'nfl'],
  ['dodgers score', NOON_TUE, 'sports', (u) => u.sports.league === 'mlb'],
  ['where can I play soccer near me', NOON_TUE, 'search', () => true],
  ['lakers trade rumors', NOON_TUE, 'search', () => true],
  ['that game was wild', NOON_TUE, 'search', () => true],
  ['nba 2k26 best build', NOON_TUE, 'search', () => true],

  // One player's line (ESPN box scores).
  ['how many points did steph curry score tonight', NOON_TUE, 'player', (u) => u.player.name === 'steph curry' && u.player.dateGiven],
  ['how did LeBron do last night', NOON_TUE, 'player', (u) => u.player.name === 'lebron' && u.player.offset === -1],
  ['how did the knicks do', NOON_TUE, 'sports', (u) => u.sports.team === 'knicks'],

  // Everything else searches.
  ['The best state to grow strawberries', NOON_TUE, 'search', (u) => u.search.plan.type === 'fact'],
  ["Why is Roscoe's closing", NOON_TUE, 'search', (u) => u.search.plan.type === 'event'],
  ['How do I make meatball salad', NOON_TUE, 'search', (u) => u.search.plan.type === 'recipe'],
  ['capital of japan', NOON_TUE, 'search', (u) => u.search.plan.type === 'fact'],

  // Writing and small talk don't.
  ['hi', NOON_TUE, 'chat', () => true],
  ['write a poem about rain', NOON_TUE, 'chat', () => true],
  ['tell me a joke', NOON_TUE, 'chat', () => true],
];
for (const [question, now, route, test] of routes) {
  const u = ask(question, now);
  check(u.route === route && test(u), `"${question}" went to ${u.route} ${json(u.weather || u.sports || u.player || u.search?.plan?.type || '')}, expected ${route}`);
}

// ---------- Conversations ----------
// [messages, time, expected turn, expected route, checks]
const scores = 'NBA, Tuesday, Dec 8\n\n- Celtics 111, Hawks 97 · Final\n- Spurs 109, Grizzlies 91 · Final';
const conversations = [
  // "That's it" after the scores answered from the chat, never a search (it once hallucinated).
  [chat('NBA games tonight', scores, "That's it"), LATE_TUE, 'reaction', 'chat'],
  [chat('NBA games tonight', scores, 'really?'), LATE_TUE, 'reaction', 'chat'],
  [chat('NBA games tonight', scores, 'lol'), LATE_TUE, 'reaction', 'chat'],
  [chat('NBA games tonight', scores, 'why?'), LATE_TUE, 'about_last', 'chat'],
  [chat('NBA games tonight', scores, 'who won?'), LATE_TUE, 'about_last', 'chat'],
  // Follow-ups keep their topic and source.
  [chat('NBA games tonight', scores, 'what about tomorrow'), NOON_TUE, 'follow_up', 'sports', (u) => u.sports.offset === 1],
  [chat("What's the weather tomorrow", 'Thursday: clear', 'What about the next day?'), AFTER_MIDNIGHT, 'follow_up', 'weather', (u) => json(u.weather.days) === '[2]'],
  [chat('weather in Chicago', 'Chicago: 30°', 'what about tomorrow'), NOON_TUE, 'follow_up', 'weather', (u) => u.weather.place === 'Chicago' && json(u.weather.days) === '[1]'],
  [chat('weather in Chicago', 'Chicago: 30°', 'and saturday?'), NOON_TUE, 'follow_up', 'weather', (u) => json(u.weather.days) === '[4]'],
  // The latest message wins when it names its own source.
  [chat("What's the weather", 'Clear, 70°', 'what about the lakers game'), NOON_TUE, 'follow_up', 'sports', (u) => u.sports.team === 'lakers'],
  // A question that names its own subject is new, however short ("Why is Roscoe's closing" was
  // once treated as a follow-up to the question before it).
  [chat('How many points did Steph Curry score', 'Curry: 47 PTS', "Why is Roscoe's closing"), NOON_TUE, 'new', 'search', (u) => u.search.question === "Why is Roscoe's closing"],
  [chat('Chocolate chip cookie recipe', 'Here it is…', 'from the web'), NOON_TUE, 'follow_up', 'search', (u) => u.search.question.includes('Follow-up:')],
  [chat('Last night nba scores', scores, 'thanks'), NOON_TUE, 'reaction', 'chat'],
  // Narrowing the last question down stays on its topic, even naming a place ("USC" once made
  // this a new question searched on its own).
  [chat('Where the best affordable peaking duck I can have delivered', 'Sam Woo…', "I'm looking for something near USC"), LATE_TUE, 'follow_up', 'search',
    (u) => u.search.question.includes('peaking duck') && u.search.question.includes('USC') && u.search.plan.type === 'local'],
  [chat('best tacos in LA', 'Leo’s…', 'cheaper'), NOON_TUE, 'follow_up', 'search', (u) => u.search.question.includes('tacos')],
  [chat('best tacos in LA', 'Leo’s…', 'what is the best pizza near USC'), NOON_TUE, 'new', 'search', (u) => !u.search.question.includes('tacos')],
];
for (const [messages, now, turn, route, test = () => true] of conversations) {
  const u = read(messages, now);
  check(u.turn === turn && u.route === route && test(u), `${json(messages.map((m) => m.content.slice(0, 30)))} → ${u.turn}/${u.route}, expected ${turn}/${route}`);
}

// Clear new questions skip the model's turn check (speed); ones that point back don't.
for (const [last, unsure] of [["Why is Roscoe's closing", false], ['what is the best state to grow strawberries in', false],
  ['what about tomorrow', false], ['why did they lose that one', true], ['how many points did he score in it', true]]) {
  const u = read(chat('nba scores tonight', scores, last));
  check(u.unsure === unsure, `"${last}" unsure was ${u.unsure}, expected ${unsure}`);
}

// ---------- Time words ----------
// [question, time, mode, days, label]
const times = [
  ['When is the next NBA game?', NOON_TUE, 'next'], ['who won the lakers game last night', NOON_TUE, 'past', [-1]],
  ['nba games tonight', NOON_TUE, 'day', [0], 'Tonight'], ['nba games tonight', AFTER_MIDNIGHT, 'past', [-1], 'Last night'],
  ['is the game on right now', NOON_TUE, 'now'], ['when was the last eclipse', NOON_TUE, 'past'],
  ['weather tomorrow', NOON_TUE, 'day', [1], 'Tomorrow'], ['weather tomorrow', AFTER_MIDNIGHT, 'day', [1], 'Tomorrow'],
  ['day after tomorrow', NOON_TUE, 'day', [2], 'Thursday'], ['upcoming concerts in LA', NOON_TUE, 'next'],
  ['what did the Knicks score yesterday', NOON_TUE, 'past', [-1]], ['where do I live', NOON_TUE, 'day'],
  ['next friday', NOON_TUE, 'next', [3], 'Friday'], ['games this weekend', NOON_TUE, 'day', [4, 5]],
  ['games this weekend', LA(13, 12), 'day', [0]], ['games this weekend', LA(12, 12), 'day', [0, 1]],
  ['next week', LA(14, 12), 'next', [7, 8, 9, 10, 11, 12, 13]], ['last friday', NOON_TUE, 'past', [-4]],
  ['tomorrow and the next day', NOON_TUE, 'day', [1, 2], 'Tomorrow and Thursday'],
];
for (const [text, now, mode, days, label] of times) {
  const t = E.readTime(text, E.makeClock(now, TZ));
  check(t.mode === mode && (!days || json(t.days) === json(days)) && (!label || t.label === label),
    `time "${text}" read as ${json(t)}, expected ${mode} ${json(days || '')} ${label || ''}`);
}

// ---------- Search plans ----------
// [question, type, plan checks]
const plans = [
  ['How do I make meatball salad', 'recipe', { fresh: false, news: false, freshness: false }],
  ['Chocolate chip cookie recipe', 'recipe', { fresh: false }],
  ['chocolate chip cookies recipe from recipe .com', 'site'],
  ['how to bake sourdough bread step by step', 'recipe'],
  ["Why is Roscoe's closing", 'event', { news: true, freshness: true, tier: 'smart' }],
  ["Why is Roscoe's Chicken and Waffles closing", 'event'],
  ['What happened to the Knicks last night', 'event'],
  ['Did Drake get arrested', 'event'],
  ["Today's nba scores", 'scores'],
  ['best budget headphones', 'product', { reddit: true, forums: 'mix' }],
  ['is the iPhone 18 worth it', 'product'],
  ['best tacos near me', 'local', { local: true }],
  ['is Target open now', 'local'],
  ['How does a heat pump work', 'explain', { fresh: false, tier: 'smart' }],
  ['what is a black hole', 'explain'],
  ['best headphones reddit', 'site'],
  ['reviews on yelp for Roscoes', 'site'],
  ['capital of japan', 'fact'],
  // "Best" about something measurable is a fact (USDA, Wikipedia), not an opinion (Reddit).
  ['The best state to grow strawberries', 'fact', { reddit: false, forums: 'never', verify: true, check: true }],
  ['which state grows the most strawberries', 'fact'],
  ['best time to visit Japan', 'fact'],
  ['best tacos in LA', 'product', { reddit: true }],
  // What's next: upcoming dates, never last week's news.
  ['When is the next NBA game?', 'upcoming', { verify: true }],
  ['when does stranger things season 5 come out', 'upcoming'],
  ['next apple event', 'upcoming'],
  ['what time does the Super Bowl start', 'upcoming'],
  ['when was the last full moon', 'fact'],
];
for (const [question, type, expect = {}] of plans) {
  const plan = E.planFor(question);
  const wrong = Object.entries(expect).filter(([k, v]) => plan[k] !== v);
  check(plan.type === type && !wrong.length, `plan "${question}" was ${plan.type} ${json(wrong)}, expected ${type}`);
}

// Queries: recipes carry no date, events do, local questions get the city, "tonight" becomes the date.
const clock = E.makeClock(NOON_TUE, TZ);
const queries = [
  ['How do I make meatball salad', (q) => !/as of/i.test(q)],
  ["Why is Roscoe's closing", (q) => /as of December 2026/.test(q)],
  ['best tacos near me', (q) => /Los Angeles/.test(q) && !/near me/i.test(q)],
  ['lakers score tonight', (q) => /December 8, 2026/.test(q)],
  ['when does stranger things season 5 come out', (q) => /date|come out/.test(q)],
];
for (const [question, test] of queries) {
  const q = E.shapedQuery(question, E.planFor(question), 'Los Angeles', clock);
  check(test(q), `query for "${question}" was "${q}"`);
}

// ---------- Sources and ranking ----------
const kinds = [
  ['https://www.nass.usda.gov/Statistics', 'official'], ['https://en.wikipedia.org/wiki/Strawberry', 'reference'],
  ['https://www.reddit.com/r/gardening/comments/x', 'forum'], ['https://www.latimes.com/food/x', 'news'],
  ['https://www.rtings.com/headphones', 'specialist'], ['https://ucanr.edu/sites/x', 'official'],
  ['https://www.espn.com/nba/scoreboard', 'specialist'], ['https://someblog.net/post', 'web'],
  ['https://www.quora.com/What-is', 'forum'], ['https://www.nba.com/warriors/schedule', 'official'],
];
for (const [url, kind] of kinds) check(E.trustOf(url) === kind, `${url} was ${E.trustOf(url)}, expected ${kind}`);

const R = (url, title, date) => ({ url, title, snippet: title, date: date || null });
const strawberries = [
  R('https://www.reddit.com/r/gardening/a', 'Best state to grow strawberries?'),
  R('https://www.reddit.com/r/farming/b', 'strawberries in which state'),
  R('https://someblog.net/strawberry-states', 'Top strawberry growing states'),
  R('https://www.nass.usda.gov/strawberries', 'Strawberries: production by state'),
  R('https://en.wikipedia.org/wiki/Strawberry', 'Strawberry'),
];
const headphones = [
  R('https://www.reddit.com/r/headphones/a', 'best budget headphones'),
  R('https://shop.example.com/deals', 'Headphones deals today'),
  R('https://www.rtings.com/headphones/best/budget', 'The best budget headphones'),
];
const warriors = [
  R('https://www.nhl.com/kings/news/x', 'Kings beat Ducks in shootout', '2026-12-07'),
  R('https://www.espn.com/nba/game/x', 'Warriors 118, Lakers 112: Curry scores 40', '2026-12-07'),
  R('https://www.nba.com/warriors/news/y', 'Warriors top Lakers behind Curry', '2026-12-07'),
  R('https://apnews.com/article/warriors-lakers', 'Curry leads Warriors past Lakers', '2026-12-07'),
];
for (const [question, results, first, gone] of [
  ['The best state to grow strawberries', strawberries, 'https://www.nass.usda.gov/strawberries', ['reddit.com']],
  ['best budget headphones', headphones, 'https://www.rtings.com/headphones/best/budget', []],
  ['Warriors Lakers score Curry', warriors, null, ['nhl.com/kings']],
]) {
  const list = E.ranked(results, E.planFor(question), question);
  check(!first || list[0].url === first, `"${question}" ranked ${list[0]?.url} first, expected ${first}`);
  for (const g of gone) check(!list.slice(0, 3).some((r) => r.url.includes(g)), `"${question}" kept ${g} near the top`);
}
check(E.deduped([R('https://a.com/1', "Roscoe's Chicken and Waffles to close Hollywood location - AP"),
  R('https://b.com/2', "Roscoe's Chicken and Waffles to close Hollywood location | KTLA")]).length === 1, 'the same story on two sites was kept twice');
check(E.looksCovered('The best state to grow strawberries', strawberries.slice(3), 'California grows about 90% of US strawberries.'),
  'a covered fact question would still be checked (slower for nothing)');
check(!E.looksCovered('Who replaced the Warriors coach after the trade', [R('https://someblog.net/x', 'NBA rumors roundup')], null),
  'thin off-topic results were treated as enough');
for (const [reply, expected] of [['ENOUGH', 'enough'], ['READ 2', 'read'], ['SEARCH USDA strawberry production by state', 'search'],
  ['<think>hmm</think>\nSEARCH roscoes closing date', 'search'], ['garbage', 'enough'], ['READ 9', 'enough']]) {
  const v = E.parseVerdict(reply, 5);
  const got = v.enough ? 'enough' : v.read !== undefined ? 'read' : 'search';
  check(got === expected, `verdict "${reply}" read as ${got}, expected ${expected}`);
}

// ---------- The search, step by step, with a pretend web ----------
// Runs the engine's search steps against made-up results and model replies, checking that each
// kind of question takes the right steps (and only those).
function run(question, { web = () => [], model = () => 'ENOUGH', page = () => null, now = NOON_TUE, plan, retrying, research } = {}) {
  const steps = [];
  let state = E.searchStart({ question, now, tz: TZ, city: 'Los Angeles', plan, retrying, research });
  for (let i = 0; i < 20 && state.step.kind !== 'done'; i += 1) {
    const step = state.step;
    steps.push(step.kind === 'search' ? `search:${step.calls.map((c) => c.tag).join('+')}` : `${step.kind}${step.purpose ? `:${step.purpose}` : ''}`);
    let result = null;
    if (step.kind === 'search') result = step.calls.map((c) => ({ tag: c.tag, results: web(c), summary: null }));
    if (step.kind === 'complete') result = model(step);
    if (step.kind === 'read') result = page(step.url);
    state = E.searchNext(state, result, now + 1000 * (i + 1));
  }
  return { steps, outcome: state.step.outcome };
}
const usda = [R('https://www.nass.usda.gov/strawberries', 'Where strawberries are grown: production by state, California leads'),
  R('https://en.wikipedia.org/wiki/Strawberry', 'Strawberry - Wikipedia'), R('https://someblog.net/s', 'strawberry states')];
{
  // A short fact question: its own query, one search, ranked, no model at all.
  const { steps, outcome } = run('The best state to grow strawberries', { web: () => usda });
  check(json(steps) === json(['search:main']), `strawberries took ${json(steps)}`);
  check(outcome.results[0].url.includes('usda.gov'), 'strawberries: USDA not first');
}
{
  // Opinion questions read Reddit alongside, in the same step.
  const { steps } = run('best budget headphones', { web: () => headphones });
  check(json(steps) === json(['search:main+reddit']), `headphones took ${json(steps)}`);
}
{
  // Nothing trusted for a fact: one trusted-sites search, then the check before answering.
  const { steps } = run('who designed the Getty Center', {
    web: (c) => (c.tag === 'verify' ? [R('https://en.wikipedia.org/wiki/Getty_Center', 'Getty Center Richard Meier')] : [R('https://someblog.net/a', 'Getty Center tour'), R('https://other.net/b', 'Getty Center designer'), R('https://third.net/c', 'Getty Center visit')]),
    model: () => 'ENOUGH',
  });
  check(json(steps) === json(['search:main', 'search:verify', 'complete:assess']), `getty took ${json(steps)}`);
}
{
  // The check asks for another search, which goes first.
  const { steps, outcome } = run('who designed the Getty Center', {
    web: (c) => (c.tag === 'refine' ? [R('https://www.getty.edu/about', 'Richard Meier designed the Getty Center')] : [R('https://someblog.net/a', 'Getty Center tour'), R('https://other.net/b', 'Getty visit'), R('https://en.wikipedia.org/wiki/Getty', 'Getty')]),
    model: () => 'SEARCH Getty Center architect',
  });
  check(steps.includes('search:refine') && outcome.results[0].url.includes('getty.edu'), `refine: ${json(steps)} first ${outcome.results[0]?.url}`);
}
{
  // A long question is rewritten by the model first.
  const { steps, outcome } = run('can you tell me what the population of los angeles county is these days please right now in total', {
    web: () => usda, model: (s) => (s.purpose === 'rewrite' ? 'Los Angeles County population 2026' : 'ENOUGH'),
  });
  check(steps[0] === 'complete:rewrite' && outcome.query === 'Los Angeles County population 2026', `rewrite: ${json(steps)} ${outcome.query}`);
}
{
  // Several things asked at once: one search each, in the same step.
  const { steps } = run('lakers vs warriors which team has the better record', {
    web: () => warriors, model: (s) => (s.purpose === 'split' ? 'Lakers record 2026\nWarriors record 2026' : 'ENOUGH'),
  });
  check(steps[0] === 'complete:split' && steps[1] === 'search:part0+part1', `split: ${json(steps)}`);
}
{
  // A recipe: no date, a page read in the same search, no check.
  const { steps, outcome } = run('How do I make meatball salad', {
    web: () => [R('https://www.allrecipes.com/x', 'Meatball Salad Recipe'), R('https://a.com/1', 'Meatball salad'), R('https://b.com/2', 'Salad with meatballs')],
  });
  check(json(steps) === json(['search:main']) && !/as of/.test(outcome.query), `recipe: ${json(steps)} ${outcome.query}`);
}
{
  // Old results for news: the past month searched again in the same step as any other extra.
  const { steps } = run("Why is Roscoe's closing", {
    web: (c) => (c.tag === 'fresh' ? [R('https://www.latimes.com/x', "Roscoe's closing", '2026-12-01')] : [R('https://www.latimes.com/y', "Roscoe's", '2025-01-01')]),
  });
  check(steps[1] === 'search:thin+fresh', `roscoe's: ${json(steps)}`);
}
{
  // A site by name: searched on that site, no ranking or check.
  const { steps, outcome } = run('chocolate chip cookies recipe from recipe .com', { web: (c) => (c.opts.site === 'recipe.com' ? [R('https://www.recipe.com/a', 'Cookies'), R('https://www.recipe.com/b', 'Cookies 2'), R('https://www.recipe.com/c', 'Cookies 3')] : []) });
  check(json(steps) === json(['search:main']) && outcome.results.length === 2, `site: ${json(steps)} ${outcome.results.length}`);
}
{
  // Research mode: planned queries, all at once.
  const { steps } = run('history of the Dodgers move to LA', { research: true, web: () => usda, model: () => 'Dodgers move Brooklyn LA 1958\nChavez Ravine history\nWalter O Malley' });
  check(json(steps) === json(['complete:research', 'search:r0+r1+r2']), `research: ${json(steps)}`);
}
{
  // No results at all: done, with the error kept.
  let state = E.searchStart({ question: 'capital of japan', now: NOON_TUE, tz: TZ });
  state = E.searchNext(state, [{ tag: 'main', error: 'Add your Tavily key in Settings to search the web.' }], NOON_TUE);
  for (let i = 0; i < 5 && state.step.kind !== 'done'; i += 1) state = E.searchNext(state, state.step.calls ? state.step.calls.map((c) => ({ tag: c.tag, results: [] })) : null, NOON_TUE);
  check(state.step.kind === 'done' && /Tavily key/.test(state.step.outcome.error || ''), `no results: ${json(state.step)}`);
}

// ---------- Prompts ----------
const system = E.systemPrompt({ now: AFTER_MIDNIGHT, tz: TZ });
check(system.includes('Wednesday, December 9, 2026') && !system.includes('reacting'), 'system prompt date, or a per-message line in it');
// The instructions stay the same from message to message (the model reuses what it read); the
// turn's note rides on the latest message.
check(E.systemPrompt({ now: AFTER_MIDNIGHT, tz: TZ, turn: 'reaction', detailed: true }) === system, 'system prompt changes with the turn');
check(/reacting to your last answer/.test(E.turnNote({ turn: 'reaction' })) && E.turnNote({ turn: 'new' }) === null, 'turn notes');
check(E.lastMessage({ content: 'why?', note: 'n' }) === 'why?\n\n(n)' && E.lastMessage({ content: 'q', context: 'c' }) === 'c\n\nQuestion: q', 'last message');
// The 4B reads less.
const long = Array.from({ length: 21 }, (_, i) => ({ role: i % 2 ? 'assistant' : 'user', content: i % 2 ? 'x'.repeat(5000) : `q${i}` }));
const trimmed = E.trimHistory({ messages: long, tier: 'fast' });
check(trimmed.length <= 9 && trimmed[0].role === 'user' && trimmed.slice(0, -1).every((m) => m.content.length <= 1201), `trimmed history ${trimmed.length}`);
// The window's start stays put for a couple of turns (the model reuses what it read).
const firstOf = (n) => E.trimHistory({ messages: long.slice(0, n), tier: 'fast' })[0].content;
check(firstOf(11) === firstOf(13) && firstOf(15) === firstOf(17), `trim window moved every turn`);
check(E.searchContext({ results: strawberries, tier: 'fast', now: NOON_TUE, tz: TZ }).length < E.searchContext({ results: strawberries, now: NOON_TUE, tz: TZ }).length, 'the 4B gets a shorter context');
// Remembering: same question, same day, same key; scores stay fresh a minute, recipes a day.
const c1 = E.cacheInfo({ question: 'Chocolate chip cookie recipe?', now: NOON_TUE, tz: TZ });
const c2 = E.cacheInfo({ question: 'chocolate chip cookie recipe', now: NOON_TUE + 3600e3, tz: TZ });
check(c1.key === c2.key && c1.ttl === 24 * 3600e3, `cache key/ttl ${json(c1)} ${json(c2)}`);
check(E.cacheInfo({ question: 'lakers score', now: NOON_TUE, tz: TZ }).ttl <= 2 * 60e3, 'scores stay fresh only briefly');
check(E.cacheInfo({ question: 'what time is it in Tokyo', now: NOON_TUE, tz: TZ }).ttl <= 2 * 60e3, 'time questions stay fresh only briefly');
const context = E.searchContext({ results: strawberries, plan: 'upcoming', now: NOON_TUE, tz: TZ });
check(context.includes('forum post: personal opinion') && context.includes('has not happened yet'), 'search context labels or upcoming rule');
check(E.isDeadEnd("I couldn't find anything about that") && !E.isDeadEnd('The capital of Japan is Tokyo.'), 'dead-end check');

// ---------- Holidays and dates (Wednesday Dec 23, 1 p.m.) ----------
const DEC23 = LA(23, 13);
const c23 = E.makeClock(DEC23, TZ);
const dates = [
  ['Christmas Day', 2, 'Christmas Day', 'day'], ['christmas eve', 1, 'Tomorrow', 'day'], ['xmas', 2, 'Christmas Day', 'day'],
  ["new year's eve", 8, "New Year's Eve", 'day'], ['New Years Day', 9, "New Year's Day", 'day'],
  ['last christmas', -363, 'Christmas Day', 'past'], ['who won on thanksgiving', -27, 'Thanksgiving', 'past'],
  ['thanksgiving', 337, 'Thanksgiving', 'day'], ['july 4th', 193, 'July 4th', 'day'], ['easter', 95, 'Easter', 'day'],
  ['mlk day', 26, 'MLK Day', 'day'], ['black friday', 338, 'Black Friday', 'day'],
  ['Dec 25', 2, 'Friday, Dec 25', 'day'], ['december 26th', 3, 'Saturday, Dec 26', 'day'], ['12/25', 2, 'Friday, Dec 25', 'day'],
  ['25th of december', 2, 'Friday, Dec 25', 'day'], ['jan 3 2027', 11, 'Sunday, Jan 3', 'day'], ['the 31st', 8, 'Thursday, Dec 31', 'day'],
  ['in 3 days', 3, 'Saturday, Dec 26', 'day'], ['2 days ago', -2, 'Monday, Dec 21', 'past'], ['Dec 20', -3, 'Sunday, Dec 20', 'past'],
  ['dec 22', -1, 'Yesterday', 'past'],
];
for (const [text, offset, label, mode] of dates) {
  const t = E.readTime(text, c23);
  check(t.offset === offset && t.label === label && t.mode === mode && t.named, `"${text}" read as ${json(t)}, expected ${offset}/${label}/${mode}`);
}
for (const text of ['3/4 cup flour', 'who won the 2nd half', 'the 76ers', 'super bowl', 'what may happen']) {
  check(!E.readTime(text, c23).named, `"${text}" should not name a day`);
}
// A bare day after a question is a sure follow-up, looked up (never answered from memory).
for (const [first, route, test] of [
  ['When is the next NBA game?', 'sports', (u) => u.sports.offset === 2 && !u.sports.next && u.sports.dayNamed],
  ['weather in LA', 'weather', (u) => u.weather.days[0] === 2 && u.weather.place === 'LA' && !u.weather.current],
]) {
  for (const last of ['Christmas Day', 'what about Christmas?', 'Dec 25', 'and on the 25th']) {
    const u = read(chat(first, 'answer', last), DEC23);
    check(u.turn === 'follow_up' && !u.unsure && u.route === route && test(u), `"${first}" then "${last}" → ${u.turn}/${u.unsure}/${u.route} ${json(u.sports || u.weather)}`);
  }
}
check(ask('NBA games on Christmas', DEC23).sports?.offset === 2, 'NBA games on Christmas');
check(ask('weather on july 4th', DEC23).route === 'search', 'a day past the forecast goes to search, not today');
check(E.shapedQuery('NBA games Christmas Day', { type: 'event' }, null, c23).includes('2026'), 'holiday query gets its year');
check(E.shapedQuery('Thanksgiving NFL games', { type: 'event' }, null, c23).includes('2027'), 'next Thanksgiving gets next year');
check(read(chat('weather in LA', 'answer', 'What is Christmas like in New York?'), DEC23).turn === 'new', 'a real question about a holiday is new');
check(E.selfTest() === true, 'self-test');

if (failed) {
  console.log(`\n${failed} of ${total} engine checks failed.`);
  process.exit(1);
}
console.log(`All ${total} engine checks passed.`);
