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

  const total = cases.length + queries.length + searching.length + followUps.length + turns.length + 2;
  if (failed) {
    console.log(`\n${failed} of ${total} checks failed.`);
    process.exit(1);
  }
  console.log(`All ${total} brain checks passed.`);
})();
