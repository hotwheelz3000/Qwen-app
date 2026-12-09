#!/usr/bin/env node
// Keeps the app's own search (used when the Mac brain is offline) in step with the brain.
// The source lists, trusted sites, answer style and the "best = fact" patterns must match
// between mac/brain.js and Sources/Qwen. Run on every push; a mismatch stops the build.
// When you change one side, change the other in the same commit.
'use strict';
const fs = require('fs');
const path = require('path');
const root = path.join(__dirname, '..');
const js = fs.readFileSync(path.join(root, 'mac', 'brain.js'), 'utf8');
const swiftTrust = fs.readFileSync(path.join(root, 'Sources', 'Qwen', 'SourceTrust.swift'), 'utf8');
const swiftDecision = fs.readFileSync(path.join(root, 'Sources', 'Qwen', 'SearchDecision.swift'), 'utf8');

const strings = (text, quote) => [...text.matchAll(new RegExp(`${quote}([^${quote}]+)${quote}`, 'g'))].map((m) => m[1]);
function jsList(name) {
  const m = js.match(new RegExp(`const ${name} = \\[([\\s\\S]*?)\\];`));
  if (!m) throw new Error(`brain.js has no ${name}`);
  // Read as JavaScript, so escaped apostrophes ('when\'s') come out right.
  return Function(`"use strict"; return [${m[1]}];`)();
}
function swiftList(name) {
  const m = swiftTrust.match(new RegExp(`// parity:${name}\\n[^\\[]*\\[([\\s\\S]*?)\\]\\n`));
  if (!m) throw new Error(`SourceTrust.swift has no parity:${name}`);
  return strings(m[1], '"');
}

let failed = 0;
const compare = (label, a, b) => {
  const only = (x, y) => [...new Set(x)].filter((v) => !y.includes(v));
  const left = only(a, b);
  const right = only(b, a);
  if (left.length || right.length) {
    failed += 1;
    console.log(`MISMATCH ${label}\n  only in brain: ${left.join(', ') || '-'}\n  only in app:   ${right.join(', ') || '-'}`);
  }
};

for (const name of ['OFFICIAL', 'REFERENCE', 'NEWS', 'SPECIALIST', 'FORUM', 'TRUSTED_SITES']) {
  compare(name, jsList(name), swiftList(name));
}
// "Best" fact patterns: the alternatives inside the regexes.
const inner = (text, re) => { const m = text.match(re); if (!m) throw new Error(`pattern missing: ${re}`); return m[1].replace(/\\\\/g, '\\'); };
compare('FACT_BEST', [inner(js, /const FACT_BEST = \/\\bbest \((.*)\)\\b\/i;/)], [inner(swiftDecision, /factBest = #"\(\?i\)\\bbest \((.*)\)\\b"#/)]);
compare('FACT_WORDS', [inner(js, /const FACT_WORDS = \/\\b\((.*)\)\\b\/i;/)], [inner(swiftDecision, /factWords = #"\(\?i\)\\b\((.*)\)\\b"#/)]);

// How answers are written.
const swiftSearch = fs.readFileSync(path.join(root, 'Sources', 'Qwen', 'WebSearch.swift'), 'utf8');
for (const [jsName, swName] of [['ANSWER_STYLE', 'answerStyle'], ['ANSWER_LENGTH', 'answerLength']]) {
  compare(jsName, [js.match(new RegExp(`const ${jsName} = '(.*)';`))[1]], [swiftSearch.match(new RegExp(`static let ${swName} = "(.*)"`))[1]]);
}
// When a question is about: the time words, and the rule for "what's next" answers.
const swiftTime = fs.readFileSync(path.join(root, 'Sources', 'Qwen', 'TimeIntent.swift'), 'utf8');
for (const name of ['PAST_WORDS', 'NOW_WORDS', 'NEXT_WORDS']) {
  const m = swiftTime.match(new RegExp(`// parity:${name}\\n[^\\[]*\\[([\\s\\S]*?)\\]\\n`));
  if (!m) throw new Error(`TimeIntent.swift has no parity:${name}`);
  compare(name, jsList(name), strings(m[1], '"'));
}
compare('UPCOMING_RULE', [js.match(/const UPCOMING_RULE = '(.*)';/)[1]], [swiftSearch.match(/static let upcomingRule = "(.*)"/)[1]]);
// The check-before-answering instructions the fast model gets.
compare('ASSESS_RULES', [js.match(/const ASSESS_RULES = '(.*)';/)[1]],
  [fs.readFileSync(path.join(root, 'Sources', 'Qwen', 'WebSearch.swift'), 'utf8').match(/static let assessRules = "(.*)"/)[1]]);

if (failed) {
  console.log(`\n${failed} list(s) differ between the brain and the app. Update both sides.`);
  process.exit(1);
}
console.log('App and brain search rules match.');
