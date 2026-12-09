#!/usr/bin/env node
// Checks the brain's rules (mac/brain.js) against real questions before anything ships.
// Run on every push by .github/workflows/build-ipa.yml; a failure stops the build.
// When a question is answered wrong, add it here with what should have happened, then fix the
// rules until this passes. That's how the same mistake is kept from coming back.
'use strict';
const path = require('path');
const brain = require(path.join(__dirname, '..', 'mac', 'brain.js'));

// [question, expected type, extra checks on the plan / query]
const cases = [
  // Recipes and how-tos: no date in the query, no news, read the recipe page.
  ['How do I make meatball salad', 'recipe', { fresh: false, news: false, freshness: false }],
  ['Chocolate chip cookie recipe', 'recipe', { fresh: false }],
  ['chocolate chip cookies recipe from recipe .com', 'site'],
  ['how to bake sourdough bread step by step', 'recipe'],

  // Things that happened: news first, read articles, freshness check, 9B.
  ["Why is Roscoe's closing", 'event', { news: true, freshness: true, tier: 'smart' }],
  ["Why is Roscoe's Chicken and Waffles closing", 'event'],
  ['What happened to the Knicks last night', 'event'],
  ['Did Drake get arrested', 'event'],
  ['Who died today', 'event'],

  // Scores that reach the brain (ESPN answers most of them in the app first).
  ["Today's nba scores", 'scores'],
  ['Last night nba scores', 'scores'],

  // Opinions and products: Reddit too.
  ['best budget headphones', 'product', { reddit: true }],
  ['is the iPhone 18 worth it', 'product'],

  // Local: city added.
  ['best tacos near me', 'local', { local: true }],
  ['is Target open now', 'local'],

  // Timeless explanations: no date, 9B.
  ['How does a heat pump work', 'explain', { fresh: false, tier: 'smart' }],
  ['what is a black hole', 'explain'],

  // Sites by name.
  ['best headphones reddit', 'site'],
  ['reviews on yelp for Roscoes', 'site'],

  // Plain facts.
  ['capital of japan', 'fact'],

  // "Best" about something measurable is a fact (sources: USDA, Wikipedia), not an opinion (Reddit).
  ['The best state to grow strawberries', 'fact', { reddit: false, forums: 'never', verify: true }],
  ['which state grows the most strawberries', 'fact'],
  ['best time to visit Japan', 'fact'],
  ['best month to plant tomatoes in California', 'fact'],
  ['best tacos in LA', 'product', { reddit: true, forums: 'mix' }],
  ['best budget headphones under 100', 'product'],

  // What's next: upcoming dates, never last week's news.
  ['When is the next NBA game?', 'upcoming', { verify: true }],
  ['when does stranger things season 5 come out', 'upcoming'],
  ['next apple event', 'upcoming'],
  ['what time does the Super Bowl start', 'upcoming'],
  ['when was the last full moon', 'fact'],
];

// When a question is about.
const times = [
  ['When is the next NBA game?', 'next'], ['who won the lakers game last night', 'past'],
  ['nba games tonight', 'day'], ['is the game on right now', 'now'], ['when was the last eclipse', 'past'],
  ['weather tomorrow', 'day'], ['upcoming concerts in LA', 'next'], ['what did the Knicks score yesterday', 'past'],
  ['where do I live', 'day'], ['what\'s next to the Getty', 'next'],
];

// The query each plan searches with.
const queries = [
  ['How do I make meatball salad', (q) => !/as of/i.test(q), 'recipe queries have no date'],
  ["Why is Roscoe's closing", (q) => /as of/i.test(q), 'event queries carry the date'],
  ['best tacos near me', (q) => /Los Angeles/.test(q) && !/near me/i.test(q), 'local queries use the city'],
];

// Writing and small talk never search; everything else does (Always search on).
const searching = [
  ['hi', false], ['thanks', false], ['write a poem about rain', false], ['tell me a joke', false],
  ['How do I make meatball salad', true], ["Why is Roscoe's closing", true], ['capital of japan', true],
];

// Follow-ups join the question before; questions that name their own subject don't.
const followUps = [
  [['Chocolate chip cookie recipe', 'from the web'], true],
  [['How many points did Steph Curry score', "Why is Roscoe's closing"], false],
  [['Last night nba scores', 'thanks'], null],
];

// Conversation: what kind of message each one is, given the chat before it (the rules the brain
// falls back on when the model doesn't answer). Reactions and questions about the last answer
// never search.
const espnTonight = 'NBA, Tuesday, Dec 8\n\n- Celtics 111, Hawks 97 · Final\n- Spurs 71, Grizzlies 58 · 8:08 - 3rd';
const turns = [
  [['NBA games tonight', espnTonight, "That's it"], 'reaction'],
  [['NBA games tonight', espnTonight, 'really?'], 'reaction'],
  [['NBA games tonight', espnTonight, 'lol'], 'reaction'],
  [['NBA games tonight', espnTonight, 'why?'], 'about_last'],
  [['NBA games tonight', espnTonight, 'who won?'], 'about_last'],
  [['NBA games tonight', espnTonight, 'what about tomorrow'], 'follow_up'],
  [['Chocolate chip cookie recipe', 'Here it is…', 'from the web'], 'follow_up'],
  [['How many points did Steph Curry score', 'Curry: 47 PTS…', "Why is Roscoe's closing"], 'new'],
  [['hi'], 'new'],
];

// Trust: which kind of source each link is.
const kinds = [
  ['https://www.nass.usda.gov/Statistics', 'official'], ['https://en.wikipedia.org/wiki/Strawberry', 'reference'],
  ['https://www.reddit.com/r/gardening/comments/x', 'forum'], ['https://www.latimes.com/food/x', 'news'],
  ['https://www.rtings.com/headphones', 'specialist'], ['https://ucanr.edu/sites/x', 'official'],
  ['https://www.espn.com/nba/scoreboard', 'specialist'], ['https://someblog.net/post', 'web'],
  ['https://www.quora.com/What-is', 'forum'], ['https://www.nba.com/warriors/schedule', 'official'],
];

// Ranking on made-up results: [question, results, first url expected, (unused), urls that must be gone]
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
const ranking = [
  ['The best state to grow strawberries', strawberries, 'https://www.nass.usda.gov/strawberries', '— per USDA', ['reddit.com']],
  ['best budget headphones', headphones, 'https://www.rtings.com/headphones/best/budget', '— per RTINGS and Reddit users', []],
  ['Warriors Lakers score Curry', warriors, null, null, ['nhl.com/kings']],
];

let failed = 0;
const fail = (message) => { failed += 1; console.log(`FAIL  ${message}`); };

for (const [question, type, checks] of cases) {
  const plan = brain.planFor(question);
  if (plan.type !== type) { fail(`"${question}" was "${plan.type}", expected "${type}"`); continue; }
  for (const [key, value] of Object.entries(checks || {})) {
    if (plan[key] !== value) fail(`"${question}" plan.${key} was ${plan[key]}, expected ${value}`);
  }
}
for (const [question, ok, why] of queries) {
  const query = brain.shapedQuery(question, brain.planFor(question), 'Los Angeles');
  if (!ok(query)) fail(`${why}: "${question}" -> "${query}"`);
}
(async () => {
  for (const [question, expected] of searching) {
    const actual = await brain.needsSearch(question, true);
    if (actual !== expected) fail(`needsSearch("${question}") was ${actual}, expected ${expected}`);
  }
  for (const [asks, joined] of followUps) {
    const messages = asks.map((content) => ({ role: 'user', content }));
    const result = brain.searchQuestion(messages);
    const isJoined = result === null ? null : result.includes('Follow-up:');
    if (isJoined !== joined) fail(`follow-up ${JSON.stringify(asks)} joined=${isJoined}, expected ${joined}`);
  }
  for (const [messages, expected] of turns) {
    const history = messages.map((content, i) => ({ role: i % 2 === 0 ? 'user' : 'assistant', content }));
    const actual = brain.turnKindByRules(history);
    if (actual !== expected) fail(`turn ${JSON.stringify(messages[messages.length - 1])} was ${actual}, expected ${expected}`);
  }
  if (!brain.DEAD_END.test("I couldn't find a recipe for meatball salad in the provided results.")) {
    fail('dead-end answers are not recognized');
  }
  if (brain.DEAD_END.test('The capital of Japan is Tokyo.')) fail('a normal answer was treated as a dead end');

  for (const [url, kind] of kinds) {
    if (brain.trustOf(url) !== kind) fail(`${url} was "${brain.trustOf(url)}", expected "${kind}"`);
  }
  for (const [question, results, first, credit, gone] of ranking) {
    const plan = brain.planFor(question);
    const list = brain.ranked(results, plan, question);
    if (first && list[0]?.url !== first) fail(`"${question}" ranked ${list[0]?.url} first, expected ${first}`);
    for (const g of gone) {
      const top = list.slice(0, 3).map((r) => r.url);
      if (top.some((u) => u.includes(g))) fail(`"${question}" kept ${g} in the top results`);
    }
  }
  // Check before answering: a covered fact skips the model check; a thin one doesn't.
  if (!brain.looksCovered('The best state to grow strawberries', strawberries.slice(3), 'California grows about 90% of US strawberries.')) {
    fail('a covered fact question would still be checked (slower for nothing)');
  }
  if (brain.looksCovered('Who replaced the Warriors coach after the trade', [R('https://someblog.net/x', 'NBA rumors roundup')], null)) {
    fail('thin off-topic results were treated as enough');
  }
  const verdicts = [
    ['ENOUGH', 'enough'], ['READ 2', 'read'], ['SEARCH USDA strawberry production by state 2025', 'search'],
    ['<think>hmm</think>\nSEARCH roscoes closing date', 'search'], ['garbage', 'enough'], ['READ 9', 'enough'],
  ];
  for (const [reply, expected] of verdicts) {
    const v = brain.parseVerdict(reply, 5);
    const got = v.enough ? 'enough' : v.read !== undefined ? 'read' : 'search';
    if (got !== expected) fail(`verdict "${reply}" read as ${got}, expected ${expected}`);
  }
  if (/hands down|undisputed/i.test(brain.ANSWER_STYLE) && !/no hype/i.test(brain.ANSWER_STYLE)) fail('answer style lost its no-hype rule');
  // Clear new questions skip the model check (speed); ones that point back don't.
  const chat = (last) => [{ role: 'user', content: 'nba scores tonight' }, { role: 'assistant', content: 'Celtics 111, Hawks 97' }, { role: 'user', content: last }];
  for (const [last, expected] of [['Why is Roscoe\'s closing', true], ['what is the best state to grow strawberries in', true],
    ['what about tomorrow', false], ['why did they lose that one', false], ['how many points did he score in it', false]]) {
    if (brain.clearlyNew(chat(last)) !== expected) fail(`"${last}" clearlyNew was ${!expected}, expected ${expected}`);
  }
  for (const [question, mode] of times) {
    if (brain.timeMode(question) !== mode) fail(`"${question}" read as ${brain.timeMode(question)}, expected ${mode}`);
  }
  const syndicated = brain.deduped([R('https://a.com/1', 'Roscoe\'s Chicken and Waffles to close Hollywood location - AP'),
    R('https://b.com/2', 'Roscoe\'s Chicken and Waffles to close Hollywood location | KTLA')]);
  if (syndicated.length !== 1) fail('the same story on two sites was kept twice');

  const total = cases.length + queries.length + searching.length + followUps.length + turns.length + 2
    + kinds.length + ranking.length + 1 + 2 + 6 + 1 + times.length + 5;
  if (failed) {
    console.log(`\n${failed} of ${total} checks failed.`);
    process.exit(1);
  }
  console.log(`All ${total} brain checks passed.`);
})();
