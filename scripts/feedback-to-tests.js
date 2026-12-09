#!/usr/bin/env node
// Turns 👎 reports into test cases. Every 👎 in the app is saved on the Mac in
// ~/.qwen-app/feedback.jsonl, with what the brain did (the trace). This reads that file and, for
// each report, shows the question, what happened then, and what the engine does with it now, as
// a ready-to-paste line for scripts/test-engine.js (fill in what should have happened).
//
//   node scripts/feedback-to-tests.js path/to/feedback.jsonl [how many, newest first]
'use strict';
const fs = require('fs');
const path = require('path');
const E = require(path.join(__dirname, '..', 'mac', 'engine.js'));

const file = process.argv[2];
if (!file) {
  console.log('Usage: node scripts/feedback-to-tests.js feedback.jsonl [count]');
  process.exit(1);
}
const count = Number(process.argv[3] || 20);
const entries = fs.readFileSync(file, 'utf8').split('\n').filter(Boolean)
  .map((line) => { try { return JSON.parse(line); } catch { return null; } })
  .filter(Boolean).reverse().slice(0, count);

for (const entry of entries) {
  const at = Date.parse(entry.at) || Date.now();
  const now = E.understand({ messages: [{ role: 'user', content: entry.question }], now: at, tz: -480 });
  const trace = entry.trace || {};
  console.log(`\n# ${entry.at} ${entry.note ? `(note: ${entry.note})` : ''}`);
  console.log(`#   asked:   ${JSON.stringify(entry.question)}`);
  console.log(`#   answer:  ${JSON.stringify(String(entry.answer || '').slice(0, 160))}`);
  console.log(`#   then:    turn=${trace.turn || trace.kind || '?'} plan=${trace.plan || '?'} query=${JSON.stringify(trace.query || null)} model=${trace.model || entry.model || '?'}`);
  console.log(`#   now:     route=${now.route} plan=${now.search?.plan?.type || '-'} ${JSON.stringify(now.weather || now.sports || now.player || {})}`);
  console.log(`  [${JSON.stringify(entry.question)}, LA(${new Date(at - 8 * 3600e3).getUTCDate()}, ${new Date(at - 8 * 3600e3).getUTCHours()}), '${now.route}', (u) => true /* what should have happened */],`);
}
