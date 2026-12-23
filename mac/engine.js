// Qwen engine: every decision about a question, in one place.
//
// The Mac brain (Node) and the iPhone app (JavaScriptCore) both run this same file, so they can't
// disagree. It does no network and no model calls itself: it reads the question, plans what to
// look up, and drives the search one step at a time ("search this", "ask the model this", "read
// this page", "done"); the brain or the app carries each step out and hands back what came back.
// The app downloads the newest copy of this file from GitHub (and keeps a built-in one), so most
// fixes reach the phone without a new build. scripts/test-engine.js checks it on every push.
//
// Sections: text helpers · clock · time words · turns · instant sources (weather, sports, player)
// · when to search · the playbook · source trust and ranking · the search steps · prompts · understand()
'use strict';

(function (root) {
  const Engine = {};
  Engine.VERSION = 24; // bump on every change; the app uses a downloaded copy only if it's newer
  Engine.API = 1;      // bump only when the app's side of the contract changes

  // ---------- Text helpers ----------

  const lowerOf = (text) => String(text || '').toLowerCase().replace(/[’‘]/g, "'");
  const wordsOf = (text) => new Set(lowerOf(text).split(/[^\p{L}\p{N}]+/u).filter(Boolean));
  const escapeRe = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  // Whole words: "next" must not match "nextdoor", "live" not "deliver", "rain" not "brain".
  const hasPhrase = (phrase, lower) => new RegExp(`(^|[^a-z0-9])${escapeRe(phrase)}($|[^a-z0-9])`).test(lower);
  const countWords = (text) => String(text || '').split(/\s+/).filter(Boolean).length;
  // A capitalized word after the first one is usually a name: a person, place, team or product.
  // (Days, months and holidays don't count: "Christmas Day" names a day, not a subject.)
  const TIME_PROPER = /^(day|eve|night|morning|christmas|xmas|new|year'?s?|thanksgiving|halloween|easter|valentine'?s?|independence|memorial|labor|veterans'?|presidents'?|mother'?s|father'?s|boxing|friday|juneteenth|cinco|mayo|patrick'?s|st\.?|mlk|columbus|sunday|monday|tuesday|wednesday|thursday|saturday|january|february|march|april|may|june|july|august|september|sept|october|november|december|jan|feb|mar|apr|jun|jul|aug|sep|oct|nov|dec)$/;
  const namesSomething = (text) => String(text || '').split(/\s+/).slice(1)
    .some((w) => /^[A-Z]/.test(w) && w.length > 1 && w !== 'I' && !w.startsWith("I'") && !w.startsWith('I’')
      && !TIME_PROPER.test(w.toLowerCase().replace(/[’]/g, "'").replace(/[^a-z'.]/g, '')));

  function hostOf(url) {
    const m = /^[a-z][a-z0-9+.-]*:\/\/([^/?#:]+)(?::\d+)?([^?#]*)/i.exec(String(url || ''));
    if (!m) return null;
    return { host: m[1].toLowerCase().replace(/^www\./, ''), path: (m[2] || '/').toLowerCase() };
  }

  // ---------- Clock ----------
  //
  // Times are read in the phone's time zone (tz: minutes east of UTC, e.g. -480 for Pacific), so
  // "tonight" means the same thing on the phone and on the Mac, even when you travel.

  const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September',
    'October', 'November', 'December'];
  const WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

  function makeClock(now, tz) {
    const ms = Number.isFinite(now) ? now : Date.now();
    const offset = Number.isFinite(tz) ? tz : -new Date(ms).getTimezoneOffset();
    const local = new Date(ms + offset * 60000);
    const y = local.getUTCFullYear();
    const m = local.getUTCMonth();
    const d = local.getUTCDate();
    const pad = (n) => String(n).padStart(2, '0');
    const clock = {
      now: ms, tz: offset, hour: local.getUTCHours(), weekday: local.getUTCDay(), year: y,
      // Before 5 a.m., "tonight" and "last night" mean the evening that just ended.
      early: local.getUTCHours() < 5,
      day(offsetDays) {
        const t = new Date(Date.UTC(y, m, d + offsetDays));
        return {
          offset: offsetDays, weekday: WEEKDAYS[t.getUTCDay()],
          iso: `${t.getUTCFullYear()}-${pad(t.getUTCMonth() + 1)}-${pad(t.getUTCDate())}`,
          stamp: `${t.getUTCFullYear()}${pad(t.getUTCMonth() + 1)}${pad(t.getUTCDate())}`,
          long: `${MONTHS[t.getUTCMonth()]} ${t.getUTCDate()}, ${t.getUTCFullYear()}`,
          short: `${MONTHS[t.getUTCMonth()].slice(0, 3)} ${t.getUTCDate()}`,
        };
      },
    };
    clock.today = clock.day(0);
    clock.longToday = `${WEEKDAYS[clock.weekday]}, ${clock.today.long}`;
    clock.monthYear = `${MONTHS[m]} ${y}`;
    return clock;
  }

  // "Today", "Tomorrow", "Yesterday", else the weekday ("Thursday").
  function dayLabel(offset, clock) {
    if (offset === 0) return 'Today';
    if (offset === 1) return 'Tomorrow';
    if (offset === -1) return 'Yesterday';
    return clock.day(offset).weekday;
  }

  // ---------- Time words ----------
  //
  //   past   "last night", "yesterday", "who won", "how did … do", "when was"
  //   now    "right now", "live score", "on now"
  //   next   "next", "upcoming", "when is", "schedule", "release date": what hasn't happened yet
  //   day    a day with no past/next words: today (the default), tonight, tomorrow, a weekday,
  //          this weekend, this week, next week
  //
  // "Tomorrow" is always the next calendar day (at 12:30 a.m. Wednesday, Thursday). A follow-up
  // joined to the question before it ("weather tomorrow\nwhat about the next day?") is read line by
  // line: the latest line wins when it names its own day; "the next day" moves one day past the
  // earlier one; otherwise the earlier day carries over.

  const PAST_WORDS = ['last night', 'yesterday', 'last week', 'who won', 'did they win', 'how did', 'final score',
    'what was the score', 'results from', 'earlier today', "this morning's", 'ago', 'when was', 'when did', 'last time'];
  const NOW_WORDS = ['right now', 'live score', 'live game', 'playing now', 'on now', 'currently', 'at the moment',
    'still going', 'in progress'];
  const NEXT_WORDS = ['next', 'upcoming', 'coming up', 'when is', "when's", 'when do', 'when does', 'when are',
    'when will', 'what time is', 'what time does', 'what time do', 'schedule', 'release date', 'come out',
    'comes out', 'coming out', 'premiere', 'starts', 'start time', 'tip off', 'tipoff', 'kickoff', 'kick off'];
  const RELATIVE_NEXT = ['next day', 'day after', 'following day'];

  // ---------- Holidays and dates ----------
  //
  // "Christmas Day", "Thanksgiving", "Dec 25", "December 25th", "12/25", "the 25th", "in 3 days"
  // become a day offset. A holiday means the next one coming (today counts) unless the question
  // says "last" or asks about a result ("who won on Thanksgiving"); a written date up to a month
  // back means that past day, otherwise the next one.

  const MONTH_KEYS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  const MONTH_RE = '(january|february|march|april|may|june|july|august|september|sept|october|november|december|jan|feb|mar|apr|jun|jul|aug|sep|oct|nov|dec)';
  const monthIndex = (word) => MONTH_KEYS.indexOf(word.slice(0, 3));
  const NUMBER_WORDS = { a: 1, one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10 };

  // The nth weekday of a month (n = -1: the last one). weekday 0 = Sunday.
  function nthWeekday(year, month, weekday, n) {
    if (n > 0) {
      const first = new Date(Date.UTC(year, month, 1)).getUTCDay();
      return [month, 1 + ((weekday - first + 7) % 7) + (n - 1) * 7];
    }
    const lastDay = new Date(Date.UTC(year, month + 1, 0)).getUTCDate();
    const last = new Date(Date.UTC(year, month, lastDay)).getUTCDay();
    return [month, lastDay - ((last - weekday + 7) % 7)];
  }
  function easter(year) {
    const a = year % 19; const b = Math.floor(year / 100); const c = year % 100;
    const d = Math.floor(b / 4); const e = b % 4; const f = Math.floor((b + 8) / 25);
    const g = Math.floor((b - f + 1) / 3); const h = (19 * a + b - d - g + 15) % 30;
    const i = Math.floor(c / 4); const k = c % 4; const l = (32 + 2 * e + 2 * i - h - k) % 7;
    const m = Math.floor((a + 11 * h + 22 * l) / 451);
    const month = Math.floor((h + l - 7 * m + 114) / 31);
    return [month - 1, ((h + l - 7 * m + 114) % 31) + 1];
  }
  // Longest names first, so "christmas eve" wins over "christmas".
  const HOLIDAYS = [
    [/\bchristmas eve\b|\bxmas eve\b/, 'Christmas Eve', () => [11, 24]],
    [/\bnew year'?s eve\b|\bnye\b/, "New Year's Eve", () => [11, 31]],
    [/\bnew year'?s( day)?\b/, "New Year's Day", () => [0, 1]],
    [/\bchristmas( day)?\b|\bxmas\b/, 'Christmas Day', () => [11, 25]],
    [/\bboxing day\b/, 'Boxing Day', () => [11, 26]],
    [/\bvalentine'?s( day)?\b/, "Valentine's Day", () => [1, 14]],
    [/\b(st\.? |saint )patrick'?s( day)?\b/, "St. Patrick's Day", () => [2, 17]],
    [/\bcinco de mayo\b/, 'Cinco de Mayo', () => [4, 5]],
    [/\bjuneteenth\b/, 'Juneteenth', () => [5, 19]],
    [/\b(independence day|(the )?(4th|fourth) of july|july (4th|fourth))\b/, 'July 4th', () => [6, 4]],
    [/\bhalloween\b/, 'Halloween', () => [9, 31]],
    [/\bveterans'? day\b/, 'Veterans Day', () => [10, 11]],
    [/\b(mlk|martin luther king( jr\.?)?)( jr\.?)? day\b/, 'MLK Day', (y) => nthWeekday(y, 0, 1, 3)],
    [/\bpresidents'? day\b/, "Presidents' Day", (y) => nthWeekday(y, 1, 1, 3)],
    [/\bmother'?s day\b/, "Mother's Day", (y) => nthWeekday(y, 4, 0, 2)],
    [/\bmemorial day\b/, 'Memorial Day', (y) => nthWeekday(y, 4, 1, -1)],
    [/\bfather'?s day\b/, "Father's Day", (y) => nthWeekday(y, 5, 0, 3)],
    [/\blabor day\b/, 'Labor Day', (y) => nthWeekday(y, 8, 1, 1)],
    [/\b(columbus|indigenous peoples'?) day\b/, 'Columbus Day', (y) => nthWeekday(y, 9, 1, 2)],
    [/\bblack friday\b/, 'Black Friday', (y) => { const [mo, d] = nthWeekday(y, 10, 4, 4); return [mo, d + 1]; }],
    [/\bthanksgiving( day)?\b/, 'Thanksgiving', (y) => nthWeekday(y, 10, 4, 4)],
    [/\beaster( sunday)?\b/, 'Easter', (y) => easter(y)],
  ];

  function namedDate(lower, clock) {
    const t = clock.today.iso.split('-').map(Number);
    const base = Date.UTC(t[0], t[1] - 1, t[2]);
    const offsetOf = (y, mo, d) => Math.round((Date.UTC(y, mo, d) - base) / 86400000);
    const back = PAST_WORDS.some((w) => hasPhrase(w, lower));
    // Pick a year: the next one coming, or the last one for "last …" / results.
    const pick = (at, { last, recentDays = 0 }) => {
      const thisYear = offsetOf(t[0], ...at(t[0]));
      if (last) return thisYear < 0 ? thisYear : offsetOf(t[0] - 1, ...at(t[0] - 1));
      if (thisYear >= 0) return thisYear;
      if (back || thisYear >= -recentDays) return thisYear;
      return offsetOf(t[0] + 1, ...at(t[0] + 1));
    };
    for (const [re, name, at] of HOLIDAYS) {
      const m = re.exec(lower);
      if (!m) continue;
      const before = lower.slice(Math.max(0, m.index - 6), m.index);
      const year = /\b((19|20)\d{2})\b/.exec(lower.slice(m.index));
      const offset = year ? offsetOf(Number(year[1]), ...at(Number(year[1]))) : pick(at, { last: /\blast $/.test(before) });
      return { offset, name };
    }
    const dated = (mo, d, y) => {
      if (mo < 0 || mo > 11 || d < 1 || d > 31) return null;
      const at = () => [mo, d];
      return { offset: y ? offsetOf(y, mo, d) : pick(at, { last: false, recentDays: 31 }), name: null };
    };
    const yearOf = (s) => (s ? (s.length === 2 ? 2000 + Number(s) : Number(s)) : null);
    let m = new RegExp(`\\b${MONTH_RE}\\.? (\\d{1,2})(st|nd|rd|th)?\\b(,? ((19|20)\\d{2}))?`).exec(lower);
    if (m) return dated(monthIndex(m[1]), Number(m[2]), yearOf(m[5]));
    m = new RegExp(`\\b(\\d{1,2})(st|nd|rd|th)? (of )?${MONTH_RE}\\b(,? ((19|20)\\d{2}))?`).exec(lower);
    if (m) return dated(monthIndex(m[4]), Number(m[1]), yearOf(m[6]));
    // 12/25 or 12/25/2026, only where it reads as a date (not "3/4 cup").
    m = /(^|\b(on|for|of|from|since|until|by)\s+)(\d{1,2})\/(\d{1,2})(\/(\d{2}|\d{4}))?\b(?!\s*(cup|cups|tsp|tbsp|teaspoon|tablespoon|inch|in\b|oz|lb|of a|mile|mi\b))/.exec(lower);
    if (m) return dated(Number(m[3]) - 1, Number(m[4]), yearOf(m[6]));
    // "the 25th": this month, or next month once it has passed.
    m = /\bthe (\d{1,2})(st|nd|rd|th)\b/.exec(lower);
    if (m && !/\b(century|anniversary|amendment|pick|seed|place|floor|street|st|ave|half|quarter|period|inning|round|game|time|week|season|grade|hole|lap|set)\b/.test(lower)) {
      const d = Number(m[1]);
      if (d >= 1 && d <= 31) {
        let offset = offsetOf(t[0], t[1] - 1, d);
        if (offset < 0 && !back) offset = offsetOf(t[0], t[1], d);
        return { offset, name: null };
      }
    }
    m = /\bin (\d{1,2}|a|one|two|three|four|five|six|seven|eight|nine|ten) days?\b/.exec(lower);
    if (m) return { offset: NUMBER_WORDS[m[1]] || Number(m[1]), name: null };
    m = /\b(\d{1,2}|a|one|two|three|four|five|six|seven) days? ago\b/.exec(lower);
    if (m) return { offset: -(NUMBER_WORDS[m[1]] || Number(m[1])), name: null };
    return null;
  }

  // The label for a named date: Today/Tomorrow/Yesterday when it's that close, else the holiday
  // ("Christmas Day") or the weekday and date ("Friday, Dec 25").
  function dateLabel(found, clock) {
    if (found.offset >= -1 && found.offset <= 1) return dayLabel(found.offset, clock);
    if (found.name) return found.name;
    const day = clock.day(found.offset);
    return `${day.weekday}, ${day.short}`;
  }

  // Only a time, nothing else ("Christmas Day", "what about Dec 26?", "and tomorrow"): a follow-up
  // to the last question, never a reaction or a new subject.
  const TIME_FILLER = /\b(what|how|about|and|or|on|for|the|this|that|next|last|day|night|morning|afternoon|evening|then|instead|at|of|is|it|its|in|days|ago|eve|of)\b/g;
  function timeOnly(text, clock) {
    const raw = lowerOf(text).trim();
    if (!raw || countWords(raw) > 7) return false;
    if (!readTimeLine(raw, clock).named) return false;
    let rest = raw.replace(/[?!.,]/g, ' ');
    for (const [re] of HOLIDAYS) rest = rest.replace(new RegExp(re.source, 'g'), ' ');
    rest = rest.replace(new RegExp(`\\b${MONTH_RE}\\b`, 'g'), ' ')
      .replace(/\b\d{1,4}(st|nd|rd|th)?\b|\//g, ' ')
      .replace(/\b(today|tonight|tomorrow|yesterday|weekend|week|sunday|monday|tuesday|wednesday|thursday|friday|saturday|a|one|two|three|four|five|six|seven|eight|nine|ten|after|following|day after tomorrow)\b/g, ' ')
      .replace(TIME_FILLER, ' ');
    return rest.trim() === '';
  }

  function readTimeLine(text, clock) {
    const lower = lowerOf(text);
    const todayOffset = clock.early ? -1 : 0;
    const wd = clock.weekday;
    let days = null;
    let label = null;
    const found = namedDate(lower, clock);
    if (found) {
      days = [found.offset]; label = dateLabel(found, clock);
    } else if (lower.includes('day after tomorrow')) {
      days = [2]; label = dayLabel(2, clock);
    } else if (hasPhrase('last night', lower)) {
      days = [-1]; label = 'Last night';
    } else if (hasPhrase('yesterday', lower)) {
      days = [-1]; label = 'Yesterday';
    } else if (hasPhrase('tomorrow', lower)) {
      days = [1]; label = 'Tomorrow';
    } else if (hasPhrase('tonight', lower)) {
      days = [todayOffset]; label = clock.early ? 'Last night' : 'Tonight';
    } else if (hasPhrase('next week', lower)) {
      const toMonday = (8 - wd) % 7 || 7;
      days = [0, 1, 2, 3, 4, 5, 6].map((i) => toMonday + i); label = 'Next week';
    } else if (lower.includes('weekend')) {
      const toSaturday = (6 - wd + 7) % 7;
      days = wd === 0 ? [0] : [toSaturday, toSaturday + 1]; label = 'This weekend';
    } else if (hasPhrase('this week', lower) || hasPhrase('the week', lower) || lower.includes('7 day')
      || lower.includes('seven day')) {
      days = [0, 1, 2, 3, 4, 5, 6]; label = 'This week';
    } else {
      const index = WEEKDAYS.findIndex((name) => hasPhrase(name.toLowerCase(), lower));
      if (index >= 0) {
        const name = WEEKDAYS[index].toLowerCase();
        let ahead = (index - wd + 7) % 7;
        if (ahead === 0 && hasPhrase(`next ${name}`, lower)) ahead = 7;
        if (hasPhrase(`last ${name}`, lower)) ahead = ahead === 0 ? -7 : ahead - 7;
        days = [ahead]; label = WEEKDAYS[index];
      } else if (/\b(this morning|this afternoon|this evening|today)\b/.test(lower)) {
        days = [todayOffset]; label = clock.early ? 'Last night' : 'Today';
      }
    }
    // "Tomorrow and the next day", "Friday and the day after": one more day.
    if (days && days.length === 1 && /\band the (next|following) day\b|\band the day after\b/.test(lower)) {
      days = [days[0], days[0] + 1];
      label = `${label} and ${dayLabel(days[1], clock)}`;
    }
    const past = PAST_WORDS.some((w) => hasPhrase(w, lower)) || (days !== null && days[0] < 0);
    let mode = 'day';
    if (past) mode = 'past';
    else if (NOW_WORDS.some((w) => hasPhrase(w, lower))) mode = 'now';
    // "The next day" is a day, not "what's next".
    else if (NEXT_WORDS.some((w) => hasPhrase(w, lower.replace(/\b(the )?(next|following) day\b/g, ' ')))) mode = 'next';
    const named = days !== null && !/^(today)$/i.test(label || '');
    return {
      mode, named,
      days: days || [todayOffset],
      label: label || (clock.early ? 'Last night' : 'Today'),
      offset: (days || [todayOffset])[0],
    };
  }

  function readTime(text, clock) {
    const lines = String(text || '').split('\n').map((l) => l.replace(/^Follow-up:\s*/i, '')).filter((l) => l.trim());
    if (lines.length < 2) return readTimeLine(lines[0] || '', clock);
    const latestText = lines[lines.length - 1];
    const before = readTime(lines.slice(0, -1).join('\n'), clock);
    const latest = readTimeLine(latestText, clock);
    const lower = lowerOf(latestText);
    if (!latest.named && RELATIVE_NEXT.some((w) => lower.includes(w))) {
      const day = before.days[before.days.length - 1] + 1;
      return { mode: before.mode === 'past' ? 'day' : before.mode, named: true, days: [day], label: dayLabel(day, clock), offset: day };
    }
    if (latest.named) return latest;
    return { mode: latest.mode === 'day' ? before.mode : latest.mode, named: before.named, days: before.days, label: before.label, offset: before.offset };
  }

  // ---------- Turns: what kind of message is this? ----------
  //
  //   reaction    a comment on the last answer ("that's it?", "wow", "lol"): answered from the chat
  //   about_last  a question the chat already answers ("why?", "which one?"): answered from the chat
  //   follow_up   needs new info on the same topic ("what about tomorrow?"): joined with the topic
  //   new         a different subject
  //
  // Rules decide most messages; when they can't tell (short or pointing back), the brain asks the
  // fast model (turnPrompt) and the app goes with the rules.

  const REACTION = /^(that'?s (it|all|crazy|wild|cool|nice|great|good|funny|sad)|is that (it|all|right|true)|really|wow|whoa|nice|cool|ok(ay)?|lol|lmao|haha+|damn|dang|crazy|wild|interesting|no way|for real|fr|seriously|got it|thanks?( you)?|thank you|thx|great|awesome|perfect|bet|word|facts|true|hmm+|oh+|ah+|yikes|sheesh|ugh|nah|yep|yup|yes|no)\b[\s.!?]*$/i;
  const ABOUT_LAST = /^(why|how come|how|which|who|what do you mean|what does that mean|huh|wait)\b/i;
  const FOLLOW_UP = ['what about', 'how about', 'and ', 'also', 'more', 'from the', 'from ', 'on the web', 'search',
    'look it up', 'same', 'that', 'this', 'it ', 'them', 'those', 'why', 'really', 'source', 'where'];
  const POINTS_BACK = /\b(it|its|that|this|those|these|they|them|their|he|him|his|she|her|there|then|same|one|ones|else|instead|also|too|something|anything|somewhere|anywhere|cheaper|closer|nearer|better|bigger|smaller)\b/i;
  // Narrowing the last question down ("something near USC", "cheaper", "but open late"): a
  // follow-up, even when it names a place.
  const NARROWING = /^(i'?m looking for (something|somewhere|one|a place)|something|anything|somewhere|anywhere|near |nearby|closer|cheaper|preferably|ideally|but |only |any |one that|ones that|what if|in |around |by |for |with |without )/i;

  const userAsks = (messages) => messages.filter((m) => m.role === 'user').map((m) => String(m.content || '').trim());

  function turnByRules(messages) {
    if (!messages.some((m) => m.role === 'assistant')) return 'new';
    const asks = userAsks(messages);
    const last = asks[asks.length - 1] || '';
    if (REACTION.test(last)) return 'reaction';
    if (timeOnly(last, makeClock())) return 'follow_up';
    const words = countWords(last);
    const names = Boolean(siteIn(last)) || namesSomething(last);
    if (!names && words <= 3 && ABOUT_LAST.test(last)) return 'about_last';
    const lower = lowerOf(last);
    if (words <= 12 && NARROWING.test(lower) && !hasQuestionWord(lower)) return 'follow_up';
    if (!names && (words <= 4 || (words <= 10 && FOLLOW_UP.some((p) => lower.startsWith(p))))) return 'follow_up';
    return 'new';
  }
  // A question with its own question word and subject ("what is the best pizza near USC") stands alone.
  const hasQuestionWord = (lower) => /\b(what|who|when|where|why|how|which|is|are|does|do|can)\b/.test(lower.split(' ').slice(0, 2).join(' '));

  // A clear new question: one that names its own subject, or a full question that doesn't point back.
  function clearlyNew(messages) {
    const asks = userAsks(messages);
    const last = asks[asks.length - 1] || '';
    const words = countWords(last);
    if (NARROWING.test(lowerOf(last)) && !hasQuestionWord(lowerOf(last))) return false;
    if ((Boolean(siteIn(last)) || namesSomething(last)) && words >= 3 && !/\b(something|anything|somewhere|anywhere)\b/i.test(last)) return true;
    return words >= 7 && !POINTS_BACK.test(last);
  }

  // Should the brain ask the fast model what kind of message this is? (It costs 2-5 s.)
  function turnUnsure(messages) {
    if (!messages.some((m) => m.role === 'assistant')) return false;
    const ruled = turnByRules(messages);
    if (ruled === 'reaction') return false;
    // Just a day ("Christmas Day", "what about Friday?"): sure, it's a follow-up.
    const asks = userAsks(messages);
    if (ruled === 'follow_up' && timeOnly(asks[asks.length - 1] || '', makeClock())) return false;
    return !(ruled === 'new' && clearlyNew(messages));
  }

  function turnPrompt(messages) {
    const recent = messages.slice(-4).map((m) => `${m.role === 'user' ? 'User' : 'Assistant'}: ${String(m.content).slice(0, 300)}`).join('\n');
    return {
      system: 'Classify the LAST user message in this chat. Reply with exactly one word:\n'
        + 'reaction - a comment or feeling about the last answer, no real question (e.g. "that\'s it?", "wow", "nice")\n'
        + 'about_last - a question the chat already answers or that asks about the last answer (e.g. "why?", "which one won?", "what does that mean?")\n'
        + 'follow_up - needs new information about the same topic (e.g. "what about tomorrow?", "and the Lakers?")\n'
        + 'new - a different subject',
      user: recent, maxTokens: 4,
    };
  }

  function parseTurn(reply, fallback) {
    const text = lowerOf(reply);
    for (const kind of ['about_last', 'follow_up', 'reaction', 'new']) {
      if (text.includes(kind) || text.includes(kind.replace('_', ' '))) return kind;
    }
    return fallback;
  }

  // What to search for: the latest message, joined with the one before it for a follow-up.
  const ACKS = new Set(['thanks', 'thank you', 'thx', 'ty', 'ok', 'okay', 'k', 'cool', 'nice', 'great', 'lol', 'lmao',
    'yes', 'no', 'yep', 'nope', 'got it', 'perfect', 'awesome', 'bet', 'word', 'good', 'wow', 'hi', 'hello', 'hey']);

  function topicOf(messages, turn) {
    const asks = userAsks(messages);
    if (!asks.length) return null;
    const last = asks[asks.length - 1];
    if (ACKS.has(lowerOf(last).replace(/[^\p{L}\p{N} ]/gu, '').trim())) return null;
    if (asks.length >= 2 && turn === 'follow_up') return `${asks[asks.length - 2]}\nFollow-up: ${last}`;
    return last;
  }

  // ---------- Websites named in a question ----------

  const NAMED_SITES = [['youtube', 'youtube.com'], ['wikipedia', 'wikipedia.org'], ['imdb', 'imdb.com'],
    ['rotten tomatoes', 'rottentomatoes.com'], ['yelp', 'yelp.com'], ['amazon', 'amazon.com'],
    ['allrecipes', 'allrecipes.com'], ['genius', 'genius.com'], ['espn', 'espn.com'], ['tiktok', 'tiktok.com'],
    ['twitter', 'x.com'], ['letterboxd', 'letterboxd.com'], ['goodreads', 'goodreads.com'], ['github', 'github.com'],
    ['stack overflow', 'stackoverflow.com'], ['tripadvisor', 'tripadvisor.com'], ['pitchfork', 'pitchfork.com'],
    ['metacritic', 'metacritic.com']];

  // The website a question names ("recipe.com", "from recipe .com", "on reddit"). Reddit counts
  // whenever it's mentioned; the others only after "on", "from", "in" or "according to".
  function siteIn(text) {
    const lower = lowerOf(text).replace(/\s+\.\s*/g, '.');
    const domains = [...lower.matchAll(/\b((?:[a-z0-9-]+\.)+(?:com|org|net|io|co|gov|edu|tv|dev|app|me|us|uk|ca|news|info|ai|fm))\b/g)];
    if (domains.length) return domains[domains.length - 1][1].replace(/^www\./, '');
    if (/\b(reddit|subreddit|r\/[a-z0-9_]+)\b/.test(lower)) return 'reddit.com';
    for (const [name, domain] of NAMED_SITES) {
      if (new RegExp(`\\b(on|from|in|at|according to|via)\\s+${escapeRe(name)}\\b`).test(lower)) return domain;
    }
    return null;
  }

  // ---------- Instant sources: weather ----------

  const WEATHER_TRIGGERS = ['weather', 'forecast', 'rain', 'raining', 'snow', 'temperature', 'how hot', 'how cold',
    'umbrella', 'sunny', 'cloudy', 'windy', 'humid', 'degrees outside', 'jacket', 'sunrise', 'sunset', 'uv',
    'uv index', 'air quality', 'aqi', 'smog', 'smoke'];
  const WEATHER_SKIP = ['song', 'lyrics', 'movie', 'album', 'recipe', 'brain'];
  const PLACE_STOPS = [' today', ' tonight', ' tomorrow', ' this', ' next', ' on ', ' right now', ' now', ' over',
    ' during', ' later', ' and ', ' for the', ' at night', ' in the', ' this weekend'];
  const TIME_STARTS = ['today', 'tonight', 'tomorrow', 'this ', 'next ', 'the next', 'the day', 'day after',
    'the following', 'now', 'later', 'the rest', 'the weekend', 'the week', 'the morning', 'the afternoon',
    'the evening', 'night', 'noon', ...WEEKDAYS.map((d) => d.toLowerCase())];
  const NOT_PLACES = ['the', 'a', 'my area', 'here', 'my city', 'town', 'the night', 'work', 'home', 'school',
    'the moment', 'general', 'a bit', 'an hour', 'the day', 'this', 'next', 'me', 'us', 'it'];

  function weatherPlace(text) {
    const matches = [...String(text).matchAll(/\b(?:in|for|at|near)\s+([A-Za-z][A-Za-z .'\-]*(?:,\s*[A-Za-z .]+)?)/gi)];
    for (const match of matches.reverse()) {
      let candidate = match[1];
      for (const stop of PLACE_STOPS) {
        const at = candidate.toLowerCase().indexOf(stop);
        if (at >= 0) candidate = candidate.slice(0, at);
      }
      candidate = candidate.replace(/^[\s.,'!?-]+|[\s.,'!?-]+$/g, '');
      const lower = candidate.toLowerCase();
      if (!candidate || NOT_PLACES.includes(lower)) continue;
      if (TIME_STARTS.some((t) => lower === t.trim() || lower.startsWith(t))) continue;
      return candidate;
    }
    return null;
  }

  function weatherAsk(text, clock) {
    const lower = lowerOf(text);
    if (!WEATHER_TRIGGERS.some((t) => hasPhrase(t, lower))) return null;
    if (WEATHER_SKIP.some((s) => hasPhrase(s, lower))) return null;
    const lines = String(text).split('\n');
    // The place: the latest line that names one, else an earlier line (a follow-up keeps its city).
    let place = null;
    for (const line of lines.slice().reverse()) {
      place = weatherPlace(line);
      if (place) break;
    }
    const time = readTime(text, clock);
    // A forecast can't look back, and late at night "tonight" still means the night under way.
    // Past the 16-day forecast ("weather on July 4th" in December): no forecast exists yet, so
    // this goes to a search (typical weather for that day) instead of showing today's.
    if (time.named && time.days.every((d) => d >= 16)) return null;
    let days = time.days.map((d) => Math.max(0, d)).filter((d) => d < 16);
    days = [...new Set(days)].sort((a, b) => a - b);
    if (!days.length) days = [0];
    let label = time.label;
    if (time.offset < 0) label = hasPhrase('tonight', lowerOf(lines[lines.length - 1])) || hasPhrase('tonight', lower) ? 'Tonight' : 'Today';
    else if (days.length === 1 && days[0] === 0 && hasPhrase('tonight', lower)) label = 'Tonight';
    // "Now" only when today was asked for, not for a "tomorrow" that has already begun.
    return { place, days, label, current: days.length === 1 && days[0] === 0 && (label === 'Today' || label === 'Tonight') };
  }

  // ---------- Instant sources: sports (ESPN) ----------

  const LEAGUES = {
    nba: { path: 'basketball/nba', site: 'nba', label: 'NBA' },
    wnba: { path: 'basketball/wnba', site: 'wnba', label: 'WNBA' },
    nfl: { path: 'football/nfl', site: 'nfl', label: 'NFL' },
    mlb: { path: 'baseball/mlb', site: 'mlb', label: 'MLB' },
    nhl: { path: 'hockey/nhl', site: 'nhl', label: 'NHL' },
    cfb: { path: 'football/college-football', site: 'college-football', label: 'College football' },
    cbb: { path: 'basketball/mens-college-basketball', site: 'mens-college-basketball', label: 'College basketball' },
    wcbb: { path: 'basketball/womens-college-basketball', site: 'womens-college-basketball', label: "Women's college basketball" },
    epl: { path: 'soccer/eng.1', site: 'soccer', label: 'Premier League' },
    mls: { path: 'soccer/usa.1', site: 'soccer', label: 'MLS' },
    ucl: { path: 'soccer/uefa.champions', site: 'soccer', label: 'Champions League' },
    laliga: { path: 'soccer/esp.1', site: 'soccer', label: 'La Liga' },
    seriea: { path: 'soccer/ita.1', site: 'soccer', label: 'Serie A' },
    bundesliga: { path: 'soccer/ger.1', site: 'soccer', label: 'Bundesliga' },
    ligue1: { path: 'soccer/fra.1', site: 'soccer', label: 'Ligue 1' },
    ligamx: { path: 'soccer/mex.1', site: 'soccer', label: 'Liga MX' },
    f1: { path: 'racing/f1', site: 'f1', label: 'Formula 1' },
    ufc: { path: 'mma/ufc', site: 'mma', label: 'UFC' },
  };
  const LEAGUE_WORDS = [['premier league', 'epl'], ['epl', 'epl'], ['mls', 'mls'], ['champions league', 'ucl'],
    ['ucl', 'ucl'], ['la liga', 'laliga'], ['serie a', 'seriea'], ['bundesliga', 'bundesliga'], ['ligue 1', 'ligue1'],
    ['liga mx', 'ligamx'], ['soccer', 'epl'], ['formula 1', 'f1'], ['formula one', 'f1'], ['f1', 'f1'],
    ['grand prix', 'f1'], ['ufc', 'ufc'], ['mma', 'ufc'], ["women's college basketball", 'wcbb'],
    ['womens college basketball', 'wcbb'], ['wnba', 'wnba'], ['nba', 'nba'], ['nfl', 'nfl'], ['mlb', 'mlb'],
    ['baseball', 'mlb'], ['nhl', 'nhl'], ['hockey', 'nhl'], ['college football', 'cfb'], ['ncaaf', 'cfb'],
    ['college basketball', 'cbb'], ['ncaab', 'cbb'], ['march madness', 'cbb'], ['basketball', 'nba'], ['football', 'nfl']];
  const TEAMS = (() => {
    const map = {};
    const add = (league, names) => names.forEach((n) => { if (!map[n]) map[n] = league; });
    add('nba', ['hawks', 'celtics', 'nets', 'hornets', 'bulls', 'cavaliers', 'cavs', 'mavericks', 'mavs', 'nuggets',
      'pistons', 'warriors', 'rockets', 'pacers', 'clippers', 'lakers', 'grizzlies', 'heat', 'bucks', 'timberwolves',
      'wolves', 'pelicans', 'knicks', 'thunder', 'magic', '76ers', 'sixers', 'suns', 'trail blazers', 'blazers',
      'kings', 'spurs', 'raptors', 'jazz', 'wizards']);
    add('nfl', ['cardinals', 'falcons', 'ravens', 'bills', 'panthers', 'bears', 'bengals', 'browns', 'cowboys',
      'broncos', 'lions', 'packers', 'texans', 'colts', 'jaguars', 'chiefs', 'raiders', 'chargers', 'rams', 'dolphins',
      'vikings', 'patriots', 'saints', 'giants', 'jets', 'eagles', 'steelers', '49ers', 'niners', 'seahawks',
      'buccaneers', 'bucs', 'titans', 'commanders']);
    // (Nicknames that are also everyday words, like "wild" or "stars", are left out: "that game
    // was wild" isn't about Minnesota. Name the league for those: "NHL scores".)
    add('nhl', ['ducks', 'bruins', 'sabres', 'flames', 'hurricanes', 'blackhawks', 'avalanche', 'blue jackets',
      'red wings', 'oilers', 'canadiens', 'predators', 'islanders', 'rangers', 'flyers', 'penguins', 'kraken',
      'maple leafs', 'canucks', 'golden knights', 'capitals', 'utah hockey club']);
    add('mlb', ['dodgers', 'angels', 'yankees', 'mets', 'red sox', 'cubs', 'white sox', 'astros', 'braves',
      'phillies', 'padres', 'mariners', 'orioles', 'blue jays', 'guardians', 'brewers', 'nationals', 'marlins',
      'rockies', 'diamondbacks', 'dbacks']);
    add('epl', ['arsenal', 'chelsea', 'liverpool', 'man city', 'manchester city', 'man united', 'man utd',
      'manchester united', 'tottenham', 'newcastle', 'aston villa', 'everton', 'west ham', 'brighton', 'fulham',
      'brentford', 'crystal palace', 'wolverhampton', 'nottingham forest', 'bournemouth']);
    add('mls', ['lafc', 'la galaxy', 'galaxy', 'inter miami', 'seattle sounders', 'sounders', 'atlanta united',
      'nycfc', 'red bulls', 'columbus crew', 'fc cincinnati']);
    add('laliga', ['real madrid', 'barcelona', 'barca', 'atletico madrid', 'sevilla', 'real sociedad', 'villarreal']);
    add('seriea', ['juventus', 'inter milan', 'ac milan', 'napoli', 'roma', 'lazio', 'atalanta']);
    add('bundesliga', ['bayern', 'bayern munich', 'dortmund', 'leverkusen']);
    add('ligue1', ['psg', 'paris saint-germain', 'marseille', 'lyon', 'monaco']);
    return map;
  })();
  // Nicknames ESPN spells differently, and clubs whose ESPN name differs from what people say.
  const TEAM_ALIASES = { sixers: '76ers', cavs: 'cavaliers', mavs: 'mavericks', wolves: 'timberwolves', niners: '49ers',
    bucs: 'buccaneers', barca: 'barcelona', 'man city': 'manchester city', 'man united': 'manchester united',
    'man utd': 'manchester united', psg: 'paris saint-germain', dbacks: 'diamondbacks' };
  const SCORE_TRIGGERS = ['score', 'scores', 'game', 'games', 'result', 'results', 'won', 'win', 'lose', 'lost',
    'beat', 'final', 'scoreboard', 'match', 'matches', 'fixtures', 'race', 'qualifying', 'fight', 'fights', 'winner',
    'scorer', 'scorers', 'leaders', 'leader', 'stats', 'points', 'rebounds', 'assists', 'performers', 'scored', 'play',
    'plays', 'playing', 'schedule', 'kickoff', 'tipoff'];
  const STAT_WORDS = [['rebound', 'rebounds'], ['assist', 'assists'], ['scorer', 'points'], ['scored', 'points'],
    ['points', 'points'], ['leader', 'points'], ['leading', 'points'], ['stats', 'points'], ['performer', 'points'],
    ['best player', 'points'], ['dropped', 'points']];
  // Anything that needs reading or opinion (odds, predictions, analysis) goes to the web, and so do
  // questions about playing a sport yourself ("where can I play soccer near me").
  const SPORTS_SKIP = ['predict', 'odds', 'spread', 'bet', 'why', 'analysis', 'injur', 'trade', 'draft',
    'how to play', 'near me', 'where can i', 'rules of', 'learn to', 'video game', '2k', 'fantasy', 'contract',
    'salary', 'history of', 'tickets'];

  const teamIn = (lower) => Object.keys(TEAMS).sort((a, b) => b.length - a.length).find((name) => hasPhrase(name, lower)) || null;

  function sportsAsk(text, clock) {
    const lower = lowerOf(text);
    const words = wordsOf(text);
    // "How did the Knicks do" asks for a result too.
    const howDid = /\bhow did (the )?[a-z0-9' ]+ (do|play|look)\b/.test(lower);
    if (!howDid && !SCORE_TRIGGERS.some((w) => words.has(w))) return null;
    if (SPORTS_SKIP.some((s) => lower.includes(s))) return null;
    let key = (LEAGUE_WORDS.find(([w]) => hasPhrase(w, lower)) || [])[1] || null;
    const team = teamIn(lower);
    if (!key && team) key = TEAMS[team];
    if (!key) return null;
    let time = readTime(text, clock);
    const stat = (STAT_WORDS.find(([w]) => lower.includes(w)) || [])[1] || null;
    // Results asked for in words ("who won", "score", "last night"), not just a late-night "today".
    const results = PAST_WORDS.some((w) => hasPhrase(w, lower)) || howDid
      || /\b(score|scores|won|win|beat|final|result|results)\b/.test(lower);
    // After midnight, "today"/"tonight" means the evening that just ended only for results ("who
    // won tonight"); asking what's on ("NBA games today" at 12:03 a.m.) means the day under way.
    if (clock.early && time.offset === -1 && !results && !stat && !/\b(last night|yesterday)\b/.test(lower)) {
      time = { ...time, mode: time.mode === 'past' ? 'day' : time.mode, days: [0], offset: 0, label: 'Today' };
    }
    const league = LEAGUES[key];
    return {
      league: key, path: league.path, site: league.site, leagueLabel: league.label,
      team, espnTeam: team ? (TEAM_ALIASES[team] || team) : null, stat,
      offset: time.offset, dayLabel: time.label, mode: time.mode,
      next: time.mode === 'next',
      results,
      dayNamed: time.named || /\b(last night|tonight|today)\b/.test(lower),
    };
  }

  // One player's line ("how many points did Steph Curry score tonight").
  const PLAYER_PATTERNS = [
    /how many (?:points|rebounds|assists|threes|3s|3 pointers|boards|dimes) did (.+?) (?:score|have|get|grab|drop|make|put up|finish with)/,
    /how (?:did|is) (.+?) (?:do|play|doing|playing)\b/,
    /what did (.+?) (?:score|finish with|put up|have)/,
    /^(.+?)(?:'s)? (?:stats|stat line|box score|points)\b/,
  ];

  function playerAsk(text, clock) {
    const lower = lowerOf(text).split('\n').pop().trim().replace(/[?.!]+$/, '');
    let name = null;
    for (const pattern of PLAYER_PATTERNS) {
      const m = pattern.exec(lower);
      if (m) { name = m[1]; break; }
    }
    if (!name) return null;
    for (const word of ['tonight', 'last night', 'yesterday', 'today', 'in the game', 'against the .*', 'vs .*',
      'this season', 'so far']) {
      name = name.replace(new RegExp(`\\s*\\b${word}$`), '');
    }
    name = name.trim();
    const bare = name.replace(/^the /, '');
    if (name.length < 3 || countWords(name) > 4 || TEAMS[bare] || bare.startsWith('the ')
      || ['he', 'she', 'they', 'it', 'you', 'i', 'we'].includes(bare)) return null;
    if (/\b(nfl|football|mlb|baseball|nhl|hockey|soccer)\b/.test(lowerOf(text))) return null;
    const key = /\bwnba\b/.test(lowerOf(text)) ? 'wnba' : /\bcollege\b/.test(lowerOf(text)) ? 'cbb' : 'nba';
    const time = readTime(text, clock);
    const league = LEAGUES[key];
    return { name: bare, league: key, path: league.path, site: league.site, leagueLabel: league.label, offset: time.offset, dateGiven: /\b(last night|yesterday|tonight|today)\b/.test(lowerOf(text)) };
  }

  // ---------- When to search ----------

  const FRESH_WORDS = new Set(['latest', 'today', 'tonight', 'yesterday', 'tomorrow', 'news', 'current', 'currently',
    'recent', 'recently', 'now', 'score', 'scores', 'standings', 'price', 'prices', 'stock', 'weather', 'forecast',
    'election', 'schedule', 'released', 'release', 'trending', 'won', 'wins', 'winner', 'upcoming', 'live', 'rumor',
    'rumors', 'playoffs', 'finals']);
  const FRESH_PHRASES = ['who won', 'who is the', "who's the", 'right now', 'this week', 'this month', 'this year',
    'last night', 'last week', 'how much is', 'how much does', 'what happened', 'is it true', 'when does', 'when is',
    'box office', 'new album', 'new song'];
  const OFFLINE_STARTS = ['write', 'rewrite', 'summarize', 'translate', 'fix', 'help me write', 'poem', 'story',
    'draft', 'brainstorm', 'calculate', 'proofread', 'reword'];
  const SEARCH_PHRASES = ['search', 'look up', 'lookup', 'google', 'online', 'on the web', 'from the web',
    'the internet', 'website', 'web site', 'find me', 'link to'];
  const CHAT_STARTS = ['write', 'rewrite', 'translate', 'proofread', 'reword', 'summarize', 'poem', 'story',
    'tell me a joke', 'joke', 'brainstorm', 'draft', 'hi', 'hey', 'hello', 'good morning', 'good night',
    'how are you', 'thank', 'thanks', 'thank you', 'thx', 'ty', 'ok', 'okay', 'cool', 'nice', 'lol', 'got it'];
  const TIMELESS_STARTS = ['explain', 'how does', 'how do', 'how can', 'why ', 'what is a ', 'what is an ',
    "what's a ", 'define', 'tell me a', 'joke', 'hi', 'hey', 'hello', 'help me', 'can you', 'could you', 'give me',
    'make ', 'write', 'list ', 'ideas', 'thank'];
  const SPECIFIC_WORDS = ['price', 'cost', 'open', 'near', 'review', 'recipe', 'buy', 'best', 'cheapest', 'hours',
    'address', 'phone number', 'release', 'tickets', 'where to', 'where can', 'birthday', 'net worth', 'age of'];

  function needsSearch(text, { always = true, config = {} } = {}) {
    const lower = lowerOf(text).trim();
    const noSearch = (config.noSearchWords || []).map(lowerOf);
    if (noSearch.some((w) => w && lower.includes(w))) return false;
    if (always) return !CHAT_STARTS.some((w) => lower === w || lower.startsWith(`${w} `) || lower.startsWith(`${w},`));
    if (siteIn(text) || [...SEARCH_PHRASES, ...(config.searchWords || []).map(lowerOf)].some((p) => p && lower.includes(p))) return true;
    if ([...wordsOf(text)].some((w) => FRESH_WORDS.has(w) || /^20\d\d$/.test(w))) return true;
    if (FRESH_PHRASES.some((p) => lower.includes(p))) return true;
    if (OFFLINE_STARTS.some((p) => lower.startsWith(p))) return false;
    if (isBreaking(text)) return true;
    if (SPECIFIC_WORDS.some((w) => lower.includes(w))) return true;
    if (namesSomething(text)) return true;
    if (TIMELESS_STARTS.some((w) => lower.startsWith(w))) return false;
    return /\d/.test(text);
  }

  // ---------- The playbook: one plan per kind of question ----------
  //
  // Every question gets exactly one type, and the type's plan decides everything about the search.
  //   fresh      add today's date to the query ("as of December 2026")
  //   news       search the news first
  //   pages      whole pages to read (0 = previews only)
  //   freshness  if the best results are over a month old, search the past month again
  //   deep       Tavily's thorough mode for better article text
  //   reddit     also read two Reddit threads
  //   local      add the user's city
  //   trust      the kinds of source this type believes, most trusted first
  //   forums     never: forum posts left out when there's enough else · last: kept, but last
  //              · mix: opinions are the point, so forums sit alongside reviews
  //   verify     if nothing trusted came back, search once more on trusted sites only
  //   check      check the results before answering (enough? read a page? search again?)
  //   tier       fast (4B) or smart (9B) model for the answer

  const PLAYBOOK = {
    site: { fresh: false, news: false, pages: 2, freshness: false, deep: false, reddit: false, local: false, tier: 'fast',
      trust: ['official', 'reference', 'news', 'specialist', 'web', 'forum'], forums: 'mix', verify: false, check: false },
    scores: { fresh: true, news: true, pages: 1, freshness: false, deep: false, reddit: false, local: false, tier: 'fast',
      trust: ['specialist', 'official', 'news', 'reference', 'web'], forums: 'never', verify: false, check: false },
    recipe: { fresh: false, news: false, pages: 1, freshness: false, deep: false, reddit: false, local: false, tier: 'fast',
      trust: ['specialist', 'web', 'reference', 'news', 'official'], forums: 'last', verify: false, check: false },
    local: { fresh: false, news: false, pages: 0, freshness: false, deep: false, reddit: false, local: true, tier: 'fast',
      trust: ['official', 'specialist', 'news', 'web', 'reference'], forums: 'last', verify: false, check: false },
    upcoming: { fresh: true, news: false, pages: 0, freshness: true, deep: false, reddit: false, local: false, tier: 'fast',
      trust: ['official', 'news', 'specialist', 'reference', 'web'], forums: 'last', verify: true, check: true },
    event: { fresh: true, news: true, pages: 2, freshness: true, deep: true, reddit: false, local: false, tier: 'smart',
      trust: ['news', 'official', 'reference', 'specialist', 'web'], forums: 'last', verify: true, check: true },
    product: { fresh: true, news: false, pages: 0, freshness: false, deep: false, reddit: true, local: false, tier: 'fast',
      trust: ['specialist', 'forum', 'reference', 'news', 'official', 'web'], forums: 'mix', verify: false, check: false },
    explain: { fresh: false, news: false, pages: 0, freshness: false, deep: false, reddit: false, local: false, tier: 'smart',
      trust: ['reference', 'official', 'specialist', 'news', 'web'], forums: 'last', verify: true, check: true },
    fact: { fresh: true, news: false, pages: 0, freshness: false, deep: false, reddit: false, local: false, tier: 'fast',
      trust: ['official', 'reference', 'news', 'specialist', 'web'], forums: 'never', verify: true, check: true },
  };

  const PAGE_WORDS = ['recipe', 'ingredients', 'instructions', 'step by step', 'steps to', 'how to make',
    'how do i make', 'how to cook', 'how to bake', 'guide', 'tutorial', 'directions'];
  const BREAKING = new Set(['today', 'tonight', 'yesterday', 'now', 'live', 'breaking', 'latest', 'score', 'scores',
    'closing', 'closed', 'closes', 'shut', 'shutting', 'shuts', 'bankrupt', 'bankruptcy', 'died', 'dies', 'dead',
    'death', 'fired', 'arrested', 'charged', 'sued', 'lawsuit', 'announced', 'announces', 'cancelled', 'canceled',
    'recall', 'recalled', 'traded', 'signed', 'signs', 'injured', 'injury', 'resigned', 'resigns', 'happened',
    'happening', 'news', 'update', 'reopening', 'divorce', 'outage', 'strike', 'layoffs', 'protest', 'verdict',
    'acquired', 'merger', 'banned']);
  const LOCAL_WORDS = ['near me', 'nearby', 'around me', 'open now', 'open today', 'closest', 'in town', 'delivery',
    'hours', 'is it open', 'still open', 'local', 'open on', 'open late'];
  const SCORE_WORDS = /\b(score|scores|standings|box score|final score|who won the game|game last night|games tonight)\b/i;
  const OPINION_WORDS = ['review', 'reviews', 'worth it', 'recommend', 'recommendation', 'best ', 'opinion',
    'opinions', 'thoughts on', 'people say', 'people think', 'is it good', 'any good', 'which is better', ' vs ',
    'versus', 'should i buy', 'should i get', 'experience with', 'overrated', 'underrated', 'tips for'];
  // "Best" about something measurable (a state, a season, who makes the most…) is a fact:
  // "best state to grow strawberries" has an answer in USDA numbers, not Reddit threads.
  const FACT_BEST = /\bbest (state|states|country|countries|region|regions|city for|cities for|time|times|month|months|season|seasons|day|days|year|age|soil|climate|temperature|temp|conditions|zone|altitude|latitude|way to (store|keep|grow|plant|preserve|freeze|thaw|reheat|clean|remove)|place to (grow|plant|see|watch|view))\b/i;
  const FACT_WORDS = /\b(which (state|country|city)|most (produced|grown|populous)|largest producer|top producer|produces the most|grows the most|leading producer|ranked|ranking|statistics|stats on|how many|how much|percent|percentage|record|highest|lowest|tallest|biggest|smallest)\b/i;

  const wantsPage = (text, config = {}) => [...PAGE_WORDS, ...(config.pageWords || []).map(lowerOf)]
    .some((w) => w && lowerOf(text).includes(w));
  const isBreaking = (text) => [...wordsOf(text)].some((w) => BREAKING.has(w)) || /this week|right now/i.test(text);
  const wantsLocal = (text) => LOCAL_WORDS.some((w) => lowerOf(text).includes(w)) || /\bnear (usc|downtown|[a-z]+ (street|st|ave|avenue|blvd|park|station))\b/i.test(text);
  const wantsArticles = (text) => !wantsPage(text)
    && (/^(why|how (did|come)|what happened|what's going on)\b/i.test(String(text).trim())
      || /\bwhy (is|are|did|was|were|does)\b/i.test(text));
  function wantsOpinions(text) {
    const padded = ` ${lowerOf(text)} `;
    const hits = OPINION_WORDS.filter((w) => padded.includes(w));
    if (!hits.length) return false;
    if (hits.every((w) => w === 'best ') && (FACT_BEST.test(text) || FACT_WORDS.test(text))) return false;
    return true;
  }
  const timeMode = (text) => readTimeLine(text, makeClock(Date.now())).mode;

  // First match wins; the order is part of the rules.
  function classify(question, config = {}) {
    const text = String(question).replace(/\n+Follow-up:\s*/i, '\n');
    const latest = text.split('\n').pop();
    if (siteIn(latest)) return 'site';
    if (SCORE_WORDS.test(text) && !wantsPage(text.replace(/\bscores?\b/gi, ''), config)) return 'scores';
    if (wantsPage(text, config) && !isBreaking(text)) return 'recipe';
    // "Is Target open now" is about a place, not news, even with "now" in it.
    if (wantsLocal(text)) return 'local';
    // "When is the next…", "upcoming", "release date": what hasn't happened yet.
    if (readTimeLine(latest, makeClock(Date.now())).mode === 'next') return 'upcoming';
    if (wantsArticles(latest) || isBreaking(text)) return 'event';
    if (wantsOpinions(text)) return 'product';
    if (/^(how (do|does|can|should|to)|what is (a|an)|what are|define|explain)\b/i.test(latest.trim())) return 'explain';
    return 'fact';
  }

  function planFor(question, config = {}) {
    const type = classify(question, config);
    return { type, ...PLAYBOOK[type] };
  }

  // Today's date in the query, with "tonight" / "last night" written as the actual dates.
  function freshQuery(query, clock) {
    const tonight = clock.day(clock.early ? -1 : 0).long;
    const lastNight = clock.day(-1).long;
    const q = String(query).replace(/[’]/g, "'")
      .replace(/\blast night'?s?\b|\byesterday'?s?\b/gi, lastNight)
      .replace(/\btonight'?s?\b|\btoday'?s?\b/gi, tonight);
    if (/\b(19|20)\d{2}\b/.test(q)) return q;
    return `${q} (as of ${clock.monthYear})`;
  }

  // The query a plan searches with (before any model rewrite).
  function shapedQuery(question, plan, city, clock) {
    let query = String(question).replace(/\n+Follow-up:\s*/i, ' ').replace(/\n+/g, ' ').replace(/[?!.]+$/, '').trim();
    if (plan.type === 'upcoming' && !/\b(date|dates|schedule|release|when)\b/i.test(query)) query += ' date';
    // "NBA games Christmas Day" → "… Christmas Day 2026": the year the date falls in, so the
    // search doesn't bring back last year's.
    if (!/\b(19|20)\d{2}\b/.test(query)) {
      const found = namedDate(lowerOf(query), clock);
      if (found && Math.abs(found.offset) > 1) query = `${query} ${clock.day(found.offset).iso.slice(0, 4)}`;
    }
    if (plan.fresh) query = freshQuery(query, clock);
    if (plan.local && city && !lowerOf(query).includes(lowerOf(city))) {
      query = `${query.replace(/\b(near me|nearby|around me)\b/gi, '').trim()} ${city}`;
    }
    return query;
  }

  // ---------- Source trust and ranking ----------
  //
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
    'theatlantic.com', 'newsweek.com', 'foxnews.com', 'foxla.com', 'dailynews.com', 'ocregister.com',
    'sandiegouniontribune.com', 'forbes.com', 'businessinsider.com', 'ft.com', 'economist.com', 'aljazeera.com',
    'theathletic.com'];
  const SPECIALIST = ['espn.com', 'cbssports.com', 'si.com', 'bleacherreport.com', 'yahoo.com/sports',
    'theverge.com', 'techcrunch.com', 'arstechnica.com', 'engadget.com', '9to5mac.com', 'macrumors.com', 'cnet.com',
    'tomsguide.com', 'wired.com', 'pcmag.com', 'rtings.com', 'consumerreports.org', 'wirecutter.com',
    'nytimes.com/wirecutter', 'eater.com', 'theinfatuation.com', 'michelin.com', 'guide.michelin.com',
    'allrecipes.com', 'seriouseats.com', 'foodnetwork.com', 'bonappetit.com', 'epicurious.com', 'simplyrecipes.com',
    'budgetbytes.com', 'tasteofhome.com', 'kingarthurbaking.com', 'cooking.nytimes.com', 'bbcgoodfood.com',
    'tastingtable.com', 'variety.com', 'hollywoodreporter.com', 'deadline.com', 'billboard.com', 'rollingstone.com',
    'pitchfork.com', 'stereogum.com', 'rottentomatoes.com', 'metacritic.com', 'ign.com', 'gamespot.com',
    'polygon.com', 'kotaku.com', 'stackoverflow.com', 'github.com', 'developer.apple.com', 'mozilla.org',
    'gardeningknowhow.com', 'thespruce.com', 'bhg.com', 'thepointsguy.com', 'nerdwallet.com', 'bankrate.com',
    'edmunds.com', 'kbb.com', 'caranddriver.com', 'motortrend.com', 'lonelyplanet.com', 'tripadvisor.com',
    'cntraveler.com', 'yelp.com', 'goodreads.com', 'letterboxd.com', 'genius.com'];
  const FORUM = ['reddit.com', 'quora.com', 'x.com', 'twitter.com', 'facebook.com', 'instagram.com', 'tiktok.com',
    'threads.net', 'pinterest.com', 'youtube.com', 'medium.com', 'vocal.media', 'substack.com', 'tumblr.com',
    'answers.yahoo.com', 'stackexchange.com', 'discord.com', 'linkedin.com', 'nextdoor.com', 'fandom.com'];
  const KINDS = ['official', 'reference', 'news', 'specialist', 'web', 'forum'];
  // Sites the trusted-only search is limited to.
  const TRUSTED_SITES = ['wikipedia.org', 'britannica.com', 'usda.gov', 'cdc.gov', 'nih.gov', 'noaa.gov',
    'census.gov', 'nasa.gov', 'ca.gov', 'apnews.com', 'reuters.com', 'npr.org', 'bbc.com', 'nytimes.com',
    'latimes.com', 'mayoclinic.org', 'nationalgeographic.com', 'ucanr.edu', 'extension.org', 'statista.com', 'pbs.org'];
  // Content farms and homework sites: dropped.
  const FARMS = ['answers.com', 'ask.com', 'ehow.com', 'reference.com', 'thenewsglory.com', 'newsbreak.com',
    'msn.com/en-us/news/other', 'scribd.com', 'coursehero.com', 'chegg.com', 'brainly.com'];

  const onList = (where, list) => list.some((d) => {
    const [domain, ...rest] = d.split('/');
    const prefix = rest.length ? `/${rest.join('/')}` : '';
    return (where.host === domain || where.host.endsWith(`.${domain}`)) && (!prefix || where.path.startsWith(prefix));
  });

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

  const STOP = new Set(['the', 'a', 'an', 'is', 'are', 'was', 'were', 'what', 'whats', "what's", 'who', 'when',
    'where', 'why', 'how', 'do', 'does', 'did', 'to', 'of', 'in', 'on', 'for', 'and', 'or', 'it', 'its', 'my', 'me',
    'i', 'you', 'best', 'good', 'can', 'should', 'with', 'about', 'tell', 'as', 'at', 'by', 'from', 'this', 'that',
    'there', 'be', 'any', 'some', 'get', 'go', 'up', 'out', 'today', 'now', 'latest', 'new', 'news', 'follow',
    'january', 'february', 'march', 'april', 'may', 'june', 'july', 'august', 'september', 'october', 'november',
    'december']);
  const stem = (w) => w.replace(/(ies|es|s)$/, '');
  const keyWords = (text) => [...wordsOf(text)].filter((w) => w.length > 2 && !STOP.has(w) && !/^\d{4}$/.test(w)).map(stem);
  const stemmedText = (text) => ` ${[...wordsOf(text)].map(stem).join(' ')} `;
  const offTopic = (result, words) => words.length > 0
    && !words.some((w) => stemmedText(`${result.title} ${result.snippet || ''}`).includes(` ${w}`));

  // Puts results in the order the question trusts. For news-like types the date leads within
  // trusted sources; for facts the kind of source leads. Off-topic results and forums go last
  // (forums are dropped for fact-like types when there's enough else to go on).
  function ranked(results, plan = PLAYBOOK.fact, question = '') {
    const order = plan.trust || PLAYBOOK.fact.trust;
    const words = keyWords(question);
    let scored = results.map((r, i) => {
      const kind = trustOf(r.url);
      const at = order.indexOf(kind);
      const d = Date.parse(r.date || '');
      return { r, i, kind, rank: at < 0 ? order.length : at, d: Number.isNaN(d) ? null : d, off: offTopic(r, words) };
    });
    if (plan.forums === 'never') {
      const rest = scored.filter((x) => x.kind !== 'forum' && !x.off);
      if (rest.length >= 3) scored = scored.filter((x) => x.kind !== 'forum');
    }
    const byDate = plan.fresh && (plan.news || plan.freshness);
    return scored.sort((a, b) => {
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
      const key = String(r.title || '').toLowerCase().replace(/\s*[|\-–—:]\s*[^|\-–—:]{2,40}$/, '')
        .replace(/[^a-z0-9]+/g, ' ').trim().slice(0, 70);
      if (key.length < 12) return true;
      if (seen.has(key)) return false;
      seen.add(key);
      return true;
    });
  }

  // At most two results per site, so one site can't make up the whole answer; content farms out.
  function diversified(results) {
    const perHost = new Map();
    return results.filter((r) => {
      const where = hostOf(r.url);
      if (!where) return false;
      if (FARMS.some((f) => `${where.host}${where.path}`.includes(f))) return false;
      const count = perHost.get(where.host) || 0;
      perHost.set(where.host, count + 1);
      return count < 2;
    });
  }

  function newestDate(results) {
    const times = results.map((r) => Date.parse(r.date || '')).filter((t) => !Number.isNaN(t));
    return times.length ? Math.max(...times) : null;
  }

  // Cheap check (no model): the top results mention what the question is about, a trusted source
  // is among them, and there is a summary or the question is short. Then the first search is enough.
  function looksCovered(question, results, summary) {
    const top = results.slice(0, 3);
    if (!top.length) return false;
    const words = keyWords(question);
    const text = stemmedText(`${top.map((r) => `${r.title} ${r.snippet || ''}`).join(' ')} ${summary || ''}`);
    const coverage = words.length ? words.filter((w) => text.includes(` ${w}`)).length / words.length : 1;
    return coverage >= 0.75 && top.some((r) => isTrusted(r.url)) && (Boolean(summary) || countWords(question) <= 8);
  }

  // ---------- Model prompts used during the search ----------

  const ASSESS_RULES = 'You check web search results before a question is answered. Decide if the results contain the specific facts the question needs: every part of it, with the actual name, number or date. Reply with exactly one line. ENOUGH if they do. READ n if result n probably has the answer on its page but the preview cuts it off. SEARCH followed by a new 2 to 8 word web search for what is missing. If the results point to different answers, search for the detail that decides between them. Use different words from the searches already tried.';

  function parseVerdict(reply, count) {
    const line = String(reply || '').replace(/<think>[\s\S]*?<\/think>/g, '').trim().split('\n')[0].trim();
    const read = /^READ\s*\[?(\d)/i.exec(line);
    if (read && Number(read[1]) >= 1 && Number(read[1]) <= count) return { read: Number(read[1]) - 1 };
    const again = /^SEARCH[:\s]+(.{3,100})/i.exec(line);
    if (again) return { search: again[1].replace(/["'`]/g, '').trim() };
    return { enough: true };
  }

  const cleanReply = (reply) => String(reply || '').replace(/<think>[\s\S]*?<\/think>/g, '').trim();

  function rewritePrompt(question, clock) {
    return {
      system: `Today is ${clock.today.long}. Rewrite the user's message as a web search query: 2 to 6 specific keywords, `
        + 'typos fixed, no question words or filler. If it asks about something recent, the latest or current state '
        + 'of something, add the year it most likely refers to. If the message has a "Follow-up:" line, search for what '
        + 'the follow-up asks about the earlier message. Reply with only the query.',
      user: String(question).slice(-600), maxTokens: 24,
    };
  }

  // More than one thing to look up ("X vs Y", "A and B"): one search each, at the same time.
  function isMulti(question) {
    const lower = lowerOf(question);
    return / vs\.? | versus |\bcompare\b/.test(lower)
      || (countWords(question) > 8 && /\band\b|,|;/.test(lower)
        && /\?.*\?|\b(and|also)\b.*\b(what|when|who|how|where)\b/.test(lower));
  }

  function splitPrompt(question, clock) {
    return {
      system: `Today is ${clock.today.long}. The user's message asks about more than one thing. Write one short web `
        + 'search query (2 to 6 keywords) for each separate thing it asks, at most 3, one per line. Reply with only the queries.',
      user: String(question).slice(-600), maxTokens: 48,
    };
  }

  function researchPrompt(question, clock) {
    return {
      system: `Today is ${clock.today.long}. Plan web searches to research the user's question thoroughly. `
        + 'Write 4 or 5 different short search queries (3 to 8 keywords each) that together cover it: the main facts, '
        + 'the latest news, background, and different viewpoints if any. One per line, nothing else.',
      user: String(question).slice(-800), maxTokens: 90,
    };
  }

  const listLines = (reply, max) => cleanReply(reply).split('\n')
    .map((q) => q.replace(/^[\s\-*\d.)"']+|["'\s]+$/g, '')).filter((q) => q.length >= 3).slice(0, max);

  function assessPrompt(question, results, summary, tried, clock) {
    const lines = [`Today is ${clock.today.long}.`, `Question: ${String(question).replace(/\n+Follow-up:\s*/, ' ')}`,
      `Searches tried: ${tried.join('; ')}`];
    if (summary) lines.push(`Summary: ${String(summary).slice(0, 200)}`);
    lines.push('Results:');
    results.slice(0, 5).forEach((r, i) => {
      const where = hostOf(r.url);
      lines.push(`[${i + 1}] ${r.title} (${where ? where.host : ''}, ${trustOf(r.url)}${r.date ? `, ${r.date}` : ''}): ${String(r.snippet || '').slice(0, 180)}`);
    });
    return { system: ASSESS_RULES, user: lines.join('\n'), maxTokens: 24 };
  }

  // ---------- The search, one step at a time ----------
  //
  // searchStart() returns a state with its first step; the brain or app carries the step out and
  // calls searchNext(state, result, now) for the next one, until the step is { kind: 'done' }.
  //
  //   { kind: 'complete', system, user, maxTokens }   ask the fast model; result: its reply (or null)
  //   { kind: 'search', calls: [{ tag, query, opts }] } run every call at once; result: an array of
  //        { tag, results, summary } (or { tag, error }), opts: { news, site, sites, page, recent, deep }
  //   { kind: 'read', url }                            read one page in full; result: its text or null
  //   { kind: 'done', outcome }                        outcome: { results, summary, query, plan, trace }
  //
  // Order: a short plain question is its own query (no model); a longer one is rewritten, or split
  // into several searches when it asks about several things. The main search and a Reddit search
  // (opinion questions) run together; then thin, stale or site-less results get their extra
  // searches together; results are ranked by trust, a fact with nothing trusted gets one trusted-
  // sites search, and fact-like questions are checked before answering (up to two more rounds).

  function searchStart(input) {
    const clock = makeClock(input.now, input.tz);
    const question = String(input.question || '');
    const plan = input.plan || planFor(question, input.config || {});
    const state = {
      question, plan, city: input.city || '', now: clock.now, tz: clock.tz, started: clock.now,
      domain: plan.type === 'site' || input.site ? siteIn(question.split('\n').pop()) || siteIn(question) : null,
      retrying: Boolean(input.retrying), research: Boolean(input.research),
      query: null, parts: null, outcome: { results: [], summary: null }, tried: [], rounds: 0, phase: 'start',
      trace: { plan: plan.type }, step: null,
    };
    return advance(state, null);
  }

  function searchNext(state, result, now) {
    const next = JSON.parse(JSON.stringify(state));
    next.now = Number.isFinite(now) ? now : Date.now();
    return advance(next, result);
  }

  const clockOf = (state) => makeClock(state.now, state.tz);
  const baseOpts = (state) => ({ news: state.plan.news && !state.domain, site: state.domain, page: state.plan.pages > 0, deep: state.plan.deep });

  function mergeIn(state, results, summary, first) {
    const seen = new Set(state.outcome.results.map((r) => r.url));
    const fresh = (results || []).filter((r) => r && r.url && !seen.has(r.url) && seen.add(r.url));
    state.outcome.results = first ? [...fresh, ...state.outcome.results] : [...state.outcome.results, ...fresh];
    state.outcome.summary = state.outcome.summary || summary || null;
    return fresh.length;
  }

  function finish(state) {
    state.phase = 'done';
    state.outcome.query = state.query;
    state.outcome.plan = state.plan.type;
    if (!state.outcome.results.length && state.error) state.outcome.error = state.error;
    state.outcome.trace = { ...state.trace, query: state.query, results: state.outcome.results.slice(0, 8).map((r) => r.url) };
    state.step = { kind: 'done', outcome: state.outcome };
    return state;
  }

  function finalize(state) {
    state.outcome.results = diversified(deduped(state.outcome.results));
    return check(state);
  }

  // Check before answering: enough? read a page? search again?
  function check(state) {
    const { plan, outcome } = state;
    if (!plan.check || state.retrying || state.research || state.domain || !outcome.results.length
      || state.rounds >= 2 || state.now - state.started > 20000
      || looksCovered(state.question, outcome.results, outcome.summary)) return finish(state);
    state.phase = 'assess';
    const prompt = assessPrompt(state.question, outcome.results, outcome.summary, [state.query, ...state.tried], clockOf(state));
    state.step = { kind: 'complete', purpose: 'assess', activity: 'Checking the results…', ...prompt };
    return state;
  }

  function mainSearch(state) {
    const clock = clockOf(state);
    const opts = baseOpts(state);
    const calls = state.parts
      ? state.parts.map((q, i) => ({ tag: `part${i}`, query: state.plan.fresh ? freshQuery(q, clock) : q, opts: { ...opts, page: false } }))
      : [{ tag: 'main', query: state.query, opts }];
    if (state.plan.reddit && !state.domain && !state.parts) calls.push({ tag: 'reddit', query: state.query, opts: { news: false, site: 'reddit.com', page: false } });
    state.phase = 'main';
    state.step = { kind: 'search', activity: 'Searching the web…', calls };
    return state;
  }

  function advance(state, result) {
    const clock = clockOf(state);
    const { plan } = state;
    switch (state.phase) {
      case 'start': {
        if (state.research) {
          state.phase = 'research-plan';
          state.step = { kind: 'complete', purpose: 'research', activity: 'Planning the research…', ...researchPrompt(state.question, clock) };
          return state;
        }
        // Up to 12 words searches as asked (no model call, about 3 s sooner); longer ones are rewritten.
        const plain = countWords(state.question) <= 12 && !state.question.includes('\n');
        if (!state.domain && !state.retrying && isMulti(state.question)) {
          state.phase = 'split';
          state.step = { kind: 'complete', purpose: 'split', activity: 'Planning the search…', ...splitPrompt(state.question, clock) };
          return state;
        }
        if (plain || state.retrying) {
          state.query = shapedQuery(state.question, plan, state.city, clock);
          if (state.domain) state.query = state.query.split(state.domain).join('').replace(/\s+/g, ' ').trim();
          return mainSearch(state);
        }
        state.phase = 'rewrite';
        state.step = { kind: 'complete', purpose: 'rewrite', activity: 'Thinking…', ...rewritePrompt(state.question, clock) };
        return state;
      }
      case 'split': {
        const parts = listLines(result, 3);
        if (parts.length >= 2) {
          state.parts = parts;
          state.query = parts.join(' | ');
          state.trace.parts = parts;
          return mainSearch(state);
        }
        state.phase = 'start';
        state.retrying = false;
        // Not really several things: a single rewritten query instead.
        state.phase = 'rewrite';
        state.step = { kind: 'complete', purpose: 'rewrite', activity: 'Thinking…', ...rewritePrompt(state.question, clock) };
        return state;
      }
      case 'rewrite': {
        let q = cleanReply(result).split('\n')[0].replace(/^[\s"'`.]+|[\s"'`.]+$/g, '');
        if (q.length < 3) q = shapedQuery(state.question, plan, state.city, clock);
        else if (plan.local && state.city && !lowerOf(q).includes(lowerOf(state.city))) q += ` ${state.city}`;
        if (state.domain) q = q.split(state.domain).join('').replace(/\s+/g, ' ').trim();
        state.query = q;
        state.trace.rewritten = q;
        return mainSearch(state);
      }
      case 'main': {
        const got = Array.isArray(result) ? result : [];
        if (state.parts) {
          // Take turns: first result of each part, then the second of each, and so on.
          const lists = got.filter((g) => g.tag.startsWith('part')).map((g) => g.results || []);
          for (let i = 0; i < 6; i += 1) lists.forEach((list) => { if (list[i]) mergeIn(state, [list[i]], null); });
          state.outcome.summary = (got.find((g) => g.tag.startsWith('part') && g.summary) || {}).summary || null;
        } else {
          const main = got.find((g) => g.tag === 'main') || {};
          if (main.error && !got.some((g) => (g.results || []).length)) state.error = main.error;
          mergeIn(state, main.results, main.summary);
        }
        const reddit = got.find((g) => g.tag === 'reddit');
        if (reddit && reddit.results) mergeIn(state, reddit.results.slice(0, 2), null);
        // Extra searches, decided together and run together.
        const calls = [];
        const opts = baseOpts(state);
        if (!state.outcome.results.length && state.domain) {
          calls.push({ tag: 'nosite', query: state.query, opts: { ...opts, site: null } });
        }
        if (state.outcome.results.length < 3 && !state.parts && !state.retrying) {
          calls.push({ tag: 'thin', query: shapedQuery(state.question, plan, state.city, clock), opts: { ...opts, news: false } });
        }
        const asksAboutPast = /\b(19|20)\d{2}\b/.test(state.question) && !new RegExp(`\\b${clock.year}\\b`).test(state.question);
        const newest = newestDate(state.outcome.results);
        const stale = newest === null || state.now - newest > 30 * 24 * 3600 * 1000;
        if (plan.freshness && !state.domain && !asksAboutPast && stale) {
          calls.push({ tag: 'fresh', query: state.query, opts: { ...opts, news: true, recent: 'month' } });
        }
        if (calls.length) {
          state.phase = 'extra';
          state.step = { kind: 'search', activity: 'Searching the web…', calls };
          return state;
        }
        return rank(state);
      }
      case 'extra': {
        const got = Array.isArray(result) ? result : [];
        for (const g of got) {
          if (!g.results) continue;
          if (g.tag === 'nosite') { state.domain = null; mergeIn(state, g.results, g.summary); }
          if (g.tag === 'thin') mergeIn(state, g.results, g.summary);
          if (g.tag === 'fresh') mergeIn(state, g.results, g.summary, true);
        }
        return rank(state);
      }
      case 'verify': {
        const got = (Array.isArray(result) ? result : []).find((g) => g.tag === 'verify');
        if (got && got.results) { mergeIn(state, got.results, got.summary, true); state.trace.verified = true; }
        if (!state.domain) state.outcome.results = ranked(state.outcome.results, plan, state.question);
        return finalize(state);
      }
      case 'assess': {
        const verdict = parseVerdict(result, Math.min(state.outcome.results.length, 5));
        state.rounds += 1;
        if (verdict.enough) return finish(state);
        if (verdict.read !== undefined) {
          const pick = state.outcome.results[verdict.read];
          if (!pick || String(pick.content || '').length > 400) return finish(state);
          state.phase = 'read';
          state.reading = pick.url;
          state.step = { kind: 'read', url: pick.url, activity: `Reading ${sourceName(pick.url) || 'the page'}…` };
          return state;
        }
        const words = verdict.search;
        if ([state.query, ...state.tried].some((q) => lowerOf(q) === lowerOf(words))) return finish(state);
        state.tried.push(words);
        state.trace.refined = [...(state.trace.refined || []), words];
        state.phase = 'refine';
        state.step = {
          kind: 'search', activity: `Searching ${words}…`,
          calls: [{ tag: 'refine', query: plan.fresh ? freshQuery(words, clock) : words, opts: { news: plan.news, site: null, page: false, deep: false } }],
        };
        return state;
      }
      case 'read': {
        const text = typeof result === 'string' && result.trim() ? result : null;
        if (text) {
          const pick = state.outcome.results.find((r) => r.url === state.reading);
          state.outcome.results = [{ ...pick, content: text }, ...state.outcome.results.filter((r) => r.url !== state.reading)];
          state.trace.read = state.reading;
        }
        return finish(state);
      }
      case 'refine': {
        const got = (Array.isArray(result) ? result : []).find((g) => g.tag === 'refine');
        const added = got && got.results ? mergeIn(state, got.results, got.summary, true) : 0;
        if (!added) return finish(state);
        state.outcome.results = diversified(deduped(ranked(state.outcome.results, plan, `${state.question} ${state.tried[state.tried.length - 1]}`)));
        return check(state);
      }
      case 'research-plan': {
        const queries = listLines(result, 5);
        if (!queries.length) queries.push(String(state.question).replace(/\n+Follow-up:\s*/, ' '));
        state.query = queries.join(' | ');
        state.trace.research = queries;
        state.phase = 'research';
        state.step = {
          kind: 'search', activity: `Searching ${queries.length} ways…`,
          calls: queries.map((q, i) => ({ tag: `r${i}`, query: q, opts: { news: false, site: null, page: true, deep: true } })),
        };
        return state;
      }
      case 'research': {
        const lists = (Array.isArray(result) ? result : []).map((g) => g.results || []);
        for (let i = 0; i < 8; i += 1) lists.forEach((list) => { if (list[i]) mergeIn(state, [list[i]], null); });
        state.outcome.summary = ((Array.isArray(result) ? result : []).find((g) => g.summary) || {}).summary || null;
        state.outcome.results = diversified(deduped(ranked(state.outcome.results, { ...PLAYBOOK.explain, forums: 'last' }, state.question)));
        return finish(state);
      }
      default:
        return finish(state);
    }
  }

  function rank(state) {
    const { plan } = state;
    if (!state.domain) {
      state.outcome.results = state.parts
        ? ranked(state.outcome.results, { ...plan, trust: KINDS, forums: 'last' })
        : ranked(state.outcome.results, plan, state.question);
    }
    // Nothing trusted near the top for a fact-like question: once more, on trusted sites only.
    if (plan.verify && !state.domain && !state.retrying && !state.outcome.results.slice(0, 4).some((r) => isTrusted(r.url))) {
      state.phase = 'verify';
      state.step = {
        kind: 'search', activity: 'Checking trusted sources…',
        calls: [{ tag: 'verify', query: state.query, opts: { news: false, site: null, sites: TRUSTED_SITES, page: state.plan.pages > 0, deep: state.plan.deep } }],
      };
      return state;
    }
    return finalize(state);
  }

  // ---------- Prompts for the answer ----------

  // Kept short: the model reads these before every answer, and reading is most of the wait.
  const ANSWER_STYLE = 'Answer like a knowledgeable friend, in plain words. Lead with the answer, then the reason with two or three real specifics (numbers, names, places). Add a tip for the user only when it clearly helps them; never label it. No hype, preamble or closing questions. A simple fact can be one sentence.';
  const ANSWER_LENGTH = 'Answer the question below from these results in that style: a simple fact in a sentence or two, anything else in at most three short paragraphs.';
  const ANSWER_LENGTH_FAST = 'Answer the question below from these results in that style: a simple fact in a sentence or two, anything else in at most two short paragraphs.';
  const UPCOMING_RULE = 'The question asks what comes next. Give the next date or event that has not happened yet, with its date. If the results only show dates that have already passed, say when it last happened and that the next one is not announced yet.';

  function systemPrompt({ extra = null, lines = [], detailed = false, turn = 'new', now, tz } = {}) {
    const clock = makeClock(now, tz);
    const out = [
      `Today's date is ${clock.longToday}.`,
      ANSWER_STYLE,
      'Lists only for several items (games, steps, ingredients). When the user reacts to or asks about something you said, reply to that.',
      "This app searches the web for you: never say you can't browse, and never mention search results or sources. If you don't know, say so in one sentence.",
      'Never make up schedules, scores, dates, prices or events: give only what the search results or this conversation show, and if they don\'t cover it, say you couldn\'t find it.',
    ];
    (lines || []).filter(Boolean).forEach((l) => out.push(l));
    if (extra) out.push(extra);
    return out.join('\n\n');
  }

  // What changes from message to message (a reaction, Detailed) goes with the latest message, not
  // in the instructions: the instructions and the chat so far then stay word for word the same,
  // and the model reuses what it already read instead of reading it all again (faster replies).
  function turnNote({ turn = 'new', detailed = false } = {}) {
    const notes = [];
    if (turn === 'reaction') notes.push("I'm reacting to your last answer: reply naturally in one or two sentences from our conversation (confirm, add a quick relevant detail, or answer what I'm getting at). Don't repeat the whole answer.");
    else if (turn === 'about_last') notes.push("I'm asking about your last answer: answer from our conversation in a sentence or two. If it truly doesn't have it, say so briefly.");
    if (detailed) notes.push('Detailed answer, please: a full, thorough answer with the important specifics, organized with short headings or lists where it helps.');
    return notes.length ? notes.join(' ') : null;
  }

  // The latest message as the model gets it: search results in front, the turn note after.
  function lastMessage({ content = '', context = null, note = null } = {}) {
    let text = context ? `${context}\n\nQuestion: ${content}` : String(content);
    if (note) text += `\n\n(${note})`;
    return text;
  }

  // Less to read means a faster first word (on the iMac, reading the input is most of the wait):
  // the 4B gets the last few messages, the 9B a few more; long old answers are cut short.
  // Older messages are dropped two exchanges at a time, so the start of what the model reads stays
  // the same for a couple of turns and it can reuse what it already read.
  function trimHistory({ messages = [], tier = 'smart' } = {}) {
    const keep = tier === 'fast' ? 6 : 12;
    const cut = tier === 'fast' ? 1200 : 3000;
    const start = messages.length > keep ? Math.floor((messages.length - keep) / 4) * 4 : 0;
    const recent = messages.slice(start);
    while (recent.length && recent[0].role !== 'user') recent.shift();
    return recent.map((m, i) => (m.role === 'assistant' && i < recent.length - 1 && String(m.content).length > cut
      ? { role: m.role, content: `${String(m.content).slice(0, cut)}…` } : { role: m.role, content: String(m.content) }));
  }

  // ---------- Remembering recent searches and answers ----------
  //
  // The same question again soon is answered from memory: no search (no credits), and for a
  // question with no chat before it, no model either. How long a result stays fresh depends on
  // the kind of question; anything about right now stays fresh for a minute or two at most.
  const FRESH_FOR = { scores: 60e3, upcoming: 10 * 60e3, event: 10 * 60e3, local: 60 * 60e3, site: 60 * 60e3,
    product: 6 * 3600e3, fact: 6 * 3600e3, recipe: 24 * 3600e3, explain: 24 * 3600e3 };
  const VOLATILE = /\b(now|right now|currently|live|time is it|what time|today|tonight|latest|breaking|score|scores|price|stock)\b/i;

  function cacheInfo({ question = '', plan = null, now, tz } = {}) {
    const clock = makeClock(now, tz);
    const type = plan && plan.type ? plan.type : classify(question);
    const normalized = lowerOf(question).replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
    let ttl = FRESH_FOR[type] || 3600e3;
    if (VOLATILE.test(question)) ttl = Math.min(ttl, 2 * 60e3);
    return { key: `${clock.today.iso}|${type}|${normalized}`, ttl };
  }

  function cleanPage(text, limit = 3000) {
    const page = String(text || '').replace(/!\[[^\]]*\]\([^)]*\)/g, '').replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')
      .replace(/https?:\/\/\S+/g, '').replace(/<[^>]+>/g, '');
    const lines = page.split('\n').map((l) => l.trim()).filter((l) => l
      && (l.split(' ').length >= 4 || /\d/.test(l) || l.startsWith('#')));
    let joined = lines.join('\n');
    const start = joined.search(/ingredient|instructions|step 1/i);
    if (start > 0) joined = joined.slice(Math.max(0, start - 200));
    return joined.slice(0, Math.max(limit, 500));
  }

  function searchContext({ results = [], summary = null, detailed = false, plan = 'fact', research = false, rules = [], tier = 'smart', now, tz } = {}) {
    const clock = makeClock(now, tz);
    if (research) {
      const lines = ['Research notes from several web searches (newer than your training data: trust them over memory):', ''];
      if (summary) lines.push(`Overview: ${summary}`, '');
      const withPages = results.filter((r) => String(r.content || '').length > 400).slice(0, 5);
      const rest = results.filter((r) => !withPages.includes(r)).slice(0, 6);
      withPages.forEach((r, i) => {
        const where = hostOf(r.url);
        lines.push(`[Article ${i + 1}] ${r.title} (${where ? where.host : ''}${r.date ? `, ${r.date}` : ''})`, cleanPage(r.content, 1600), '');
      });
      rest.forEach((r) => lines.push(`- ${r.title}: ${String(r.snippet || '').slice(0, 300)}`));
      lines.push('');
      lines.push('Write a thorough, well-organized answer to the question below: start with a 2-3 sentence summary, then short headed sections with the important specifics (names, numbers, dates).');
      lines.push('Say which outlet reported key facts in plain words ("the LA Times reported…"). Where sources disagree or something is unconfirmed, say so.');
      lines.push('Never mention "research notes", "search results" or "articles provided". No citation markers.');
      return lines.join('\n');
    }
    const lines = ['Web search results (they are newer than your training data: trust them over what you remember):', ''];
    if (summary) lines.push(`Search summary: ${summary}`, '');
    lines.push('Results are listed most trusted first. Each one is labeled with the kind of source it is.', '');
    // The 4B reads less (four results, shorter previews and pages): it starts answering sooner.
    const fast = tier === 'fast' && !detailed;
    const top = results.slice(0, fast ? 4 : 5);
    const snippet = fast ? 250 : 400;
    // The first two results with page text are read in full; the rest are short previews.
    const pages = top.map((r, i) => (String(r.content || '').length > 400 ? i : -1)).filter((i) => i >= 0).slice(0, 2);
    const pageLimit = fast ? (pages.length > 1 ? 1600 : 2200) : (pages.length > 1 ? 2500 : 3000);
    top.forEach((r, i) => {
      const where = hostOf(r.url);
      const kind = trustOf(r.url);
      const label = kind === 'forum' ? 'forum post: personal opinion' : kind === 'web' ? 'website' : `${kind} source`;
      lines.push(`[${i + 1}] ${r.title} (${where ? where.host : ''} · ${label}${r.date ? `, published ${r.date}` : ''})`);
      lines.push(pages.includes(i) ? cleanPage(r.content, pageLimit) : String(r.snippet || '').slice(0, snippet), '');
    });
    lines.push('Facts (numbers, rankings, records, dates, who/what/where) come from official, reference and news sources. Forum posts are people\'s opinions: use them only for opinions and experiences, say so when you do ("people on Reddit say…"), and never state a forum claim as fact. If only forum posts mention a fact, say it\'s what people are saying, not confirmed.');
    lines.push('Go with what the newest reliable sources agree on. When results disagree, the newest one is usually correct: older ones may describe something still in progress that has since finished.');
    lines.push('If reliable sources genuinely disagree on something that matters to the answer, say so in one short sentence, naming the sources (e.g. "ESPN says X; newer reports say Y").');
    lines.push(detailed ? 'Answer the question below from these results in full detail: the important specifics, organized clearly.' : fast ? ANSWER_LENGTH_FAST : ANSWER_LENGTH);
    if (plan === 'scores') lines.push('List every game you find, one per line (winner first with the score), not just one.');
    if (plan === 'recipe') lines.push("Pick the single best result that has the full page text and give its complete recipe or steps (ingredients with amounts, then numbered steps). Don't summarize or compare several options.");
    (rules || []).filter(Boolean).forEach((rule) => lines.push(rule));
    lines.push("No citation markers. Never mention \"search results\" or \"the provided sources\": just answer. If they don't answer it, say in one sentence that you couldn't find it, and what you did find if it's close.");
    if (plan === 'upcoming') lines.push(`${UPCOMING_RULE} Today is ${clock.today.long}.`);
    return lines.join('\n');
  }

  // An answer that gave up ("I couldn't find…"): worth one more search before it's shown.
  const DEAD_END = /^\s*(i (couldn't|could not|can't|cannot|wasn't able to|was unable to|don't have)|unfortunately|there (is|are) no (information|details|results)|no (information|results)|the (search|provided|available))/i;
  const isDeadEnd = (text) => DEAD_END.test(String(text || ''));

  // Which model writes the answer: the fast 4B for lookups and short things, the 9B for the rest.
  const SMART_PHRASES = ['explain', 'why ', 'how does', 'how do', 'how can', 'how to', 'compare', 'difference',
    'versus', ' vs', 'write', 'rewrite', 'essay', 'story', 'poem', 'lyrics', 'code', 'script', 'function', 'debug',
    'plan', 'analy', 'summar', 'steps', 'recipe', 'pros and cons', 'should i', 'help me', 'list', 'ideas',
    'brainstorm', 'review', 'translate', 'outline'];

  function pickTier({ messages = [], searched = false, pageText = false, plan = null, detailed = false, research = false, forceSmart = false } = {}) {
    if (forceSmart || detailed || research) return 'smart';
    if (searched && plan && PLAYBOOK[plan]) return PLAYBOOK[plan].tier;
    if (pageText) return 'fast';
    const asks = userAsks(messages);
    const last = lowerOf(asks[asks.length - 1] || '');
    if (searched) {
      const reading = ['recipe', 'steps', 'list', 'how to'];
      if (SMART_PHRASES.filter((p) => !reading.includes(p)).some((p) => last.includes(p))) return 'smart';
      return countWords(last) <= 14 ? 'fast' : 'smart';
    }
    if (last.length > 160 || messages.length > 8) return 'smart';
    if (SMART_PHRASES.some((p) => last.includes(p))) return 'smart';
    return 'fast';
  }

  // "LA Times", "USDA": a source in plain words (for progress messages).
  const SOURCE_NAMES = { 'espn.com': 'ESPN', 'latimes.com': 'LA Times', 'nytimes.com': 'New York Times',
    'apnews.com': 'AP', 'reuters.com': 'Reuters', 'bbc.com': 'BBC', 'npr.org': 'NPR', 'cnn.com': 'CNN',
    'wikipedia.org': 'Wikipedia', 'reddit.com': 'Reddit', 'usda.gov': 'USDA', 'cdc.gov': 'CDC', 'nih.gov': 'NIH',
    'rtings.com': 'RTINGS', 'allrecipes.com': 'Allrecipes', 'britannica.com': 'Britannica' };
  function sourceName(url) {
    const where = hostOf(url);
    if (!where) return null;
    const known = Object.keys(SOURCE_NAMES).find((d) => where.host === d || where.host.endsWith(`.${d}`));
    if (known) return SOURCE_NAMES[known];
    const main = where.host.split('.').slice(-2, -1)[0] || where.host;
    if (/\.(gov|edu|mil)$/.test(where.host) && main.length <= 5) return main.toUpperCase();
    return main.charAt(0).toUpperCase() + main.slice(1);
  }

  // ---------- understand(): the whole reading of a message ----------
  //
  // input: { messages: [{ role, content }], now, tz, city, config: { pageWords, searchWords,
  //          noSearchWords }, always, auto, detailed, research, retry, turn }
  //   turn: the brain passes the fast model's answer when it asked; otherwise the rules decide.
  //   retry: the Retry button (skip the instant sources and search again).
  //
  // Returns { version, turn, talk, latest, time, route, weather, sports, player, instant, search }:
  //   route  'chat' (answer from the conversation), 'weather', 'player', 'sports', or 'search'
  //          (try the app's other instant sources first when `instant` is true, then search).
  //   The plan for searching is always filled in, so a failed weather or ESPN lookup can fall back.

  function understand(input = {}) {
    const clock = makeClock(input.now, input.tz);
    const messages = (input.messages || []).filter((m) => m && m.role && typeof m.content === 'string');
    const config = input.config || {};
    const turn = input.turn || turnByRules(messages);
    const asks = userAsks(messages);
    const latest = asks[asks.length - 1] || '';
    const talk = turn === 'reaction' || turn === 'about_last';
    const out = {
      version: Engine.VERSION, turn, talk, latest, unsure: !input.turn && turnUnsure(messages),
      time: readTime(latest, clock), route: 'chat',
      weather: null, sports: null, player: null, instant: false, search: null,
    };
    if (talk || !latest) return out;

    // Weather, ESPN: the latest message wins; only when it matches nothing by itself does a
    // follow-up ("what about tomorrow?") carry the earlier question's topic, and only to the
    // source that question went to.
    // Writing jobs ("write a poem about rain") are never weather or scores.
    const writing = /^(write|rewrite|translate|proofread|reword|summarize|draft|brainstorm|make me|create|compose)\b/i.test(latest.trim())
      || /\b(poem|story|essay|lyrics|caption|haiku)\b/i.test(latest);
    const depth = input.detailed || input.research || input.retry || writing;
    if (!depth) {
      out.weather = weatherAsk(latest, clock);
      out.player = out.weather ? null : playerAsk(latest, clock);
      out.sports = out.weather || out.player ? null : sportsAsk(latest, clock);
      if (!out.weather && !out.player && !out.sports && turn === 'follow_up' && asks.length >= 2) {
        const before = asks[asks.length - 2];
        const joined = `${before}\n${latest}`;
        if (weatherAsk(before, clock)) out.weather = weatherAsk(joined, clock);
        else if (playerAsk(before, clock)) out.player = playerAsk(joined, clock);
        else if (sportsAsk(before, clock)) out.sports = sportsAsk(joined, clock);
      }
      if (out.weather) out.route = 'weather';
      else if (out.player) out.route = 'player';
      else if (out.sports) out.route = 'sports';
      // Currency, dictionary, holidays, TV, music, Wikipedia live in the app; worth a try for a
      // new question or a follow-up that stands on its own.
      out.instant = !out.weather && !out.player && !out.sports;
    }

    const topic = topicOf(messages, turn);
    if (!topic) return out;
    const plan = planFor(topic, config);
    const needed = input.auto !== false
      && (input.research === true || needsSearch(turn === 'follow_up' ? latest : topic, { always: input.always !== false, config }));
    out.search = { needed, question: topic, plan, time: readTime(topic, clock) };
    if (out.route === 'chat' && needed) out.route = 'search';
    return out;
  }

  // ---------- Self-check ----------
  // The app runs this on a downloaded copy before trusting it; a copy that fails is ignored.
  function selfTest() {
    const at = Date.UTC(2026, 11, 9, 8, 30); // 12:30 a.m. Wednesday Dec 9 in Los Angeles
    const tz = -480;
    const say = (text, history = []) => understand({ messages: [...history, { role: 'user', content: text }], now: at, tz });
    const checks = [
      say('When is the next NBA game?').sports?.next === true,
      say("What's the weather tomorrow").weather?.days?.[0] === 1,
      say('weather for tomorrow and the next day').weather?.place === null,
      say('The best state to grow strawberries').search?.plan?.type === 'fact',
      say("that's it", [{ role: 'user', content: 'nba scores' }, { role: 'assistant', content: 'Celtics 111, Hawks 97' }]).turn === 'reaction',
      trustOf('https://www.reddit.com/r/x') === 'forum',
    ];
    return checks.every(Boolean);
  }

  Object.assign(Engine, {
    understand, searchStart, searchNext, systemPrompt, searchContext, pickTier, isDeadEnd, selfTest,
    turnNote, lastMessage, trimHistory, cacheInfo,
    turnPrompt, parseTurn, turnByRules, turnUnsure, clearlyNew,
    // Building blocks, exported for the tests and the brain.
    makeClock, readTime, dayLabel, namedDate, timeOnly, weatherAsk, sportsAsk, playerAsk, siteIn, classify, planFor, needsSearch,
    shapedQuery, freshQuery, trustOf, ranked, deduped, diversified, looksCovered, parseVerdict, wantsOpinions,
    timeMode, sourceName, cleanPage, topicOf, PLAYBOOK, LEAGUES, TEAMS, ASSESS_RULES, ANSWER_STYLE, ANSWER_LENGTH,
    UPCOMING_RULE, DEAD_END,
  });

  if (typeof module !== 'undefined' && module.exports) module.exports = Engine;
  else root.Engine = Engine;
}(typeof globalThis !== 'undefined' ? globalThis : this));
