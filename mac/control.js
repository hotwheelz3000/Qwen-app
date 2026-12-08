// Qwen control helper: lets the Qwen app start, stop and restart the llama server.
// Runs as the com.hotwheelz3000.qwen-control LaunchAgent on port 8081. Node standard library only.
// Every request needs the same key as the server (~/models/key.txt). It can only run the
// launchctl commands below and the updater (update.sh), nothing else.
'use strict';
const http = require('http');
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const { execFile } = require('child_process');

const PORT = Number(process.env.QWEN_CONTROL_PORT || 8081);
// The smart model's agent decides "running"; Start / Stop / Restart act on both models.
const LABELS = ['com.hotwheelz3000.qwen-fast', 'com.hotwheelz3000.qwen-server'];
const DOMAIN = `gui/${process.getuid()}`;
const MAIN = `${DOMAIN}/com.hotwheelz3000.qwen-server`;
const plistFor = (label) => path.join(os.homedir(), 'Library', 'LaunchAgents', `${label}.plist`);
const KEY_FILE = path.join(os.homedir(), 'models', 'key.txt');

function readKey() {
  try {
    return fs.readFileSync(KEY_FILE, 'utf8').trim();
  } catch {
    return '';
  }
}

function authorized(req) {
  const key = readKey();
  const header = req.headers.authorization || '';
  const given = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
  if (!key || given.length !== key.length) return false;
  return crypto.timingSafeEqual(Buffer.from(given), Buffer.from(key));
}

function launchctl(args) {
  return new Promise((resolve) => {
    execFile('/bin/launchctl', args, (error, stdout, stderr) => {
      resolve({ ok: !error, output: `${stdout}${stderr}`.trim() });
    });
  });
}

async function statusOf(service) {
  const result = await launchctl(['print', service]);
  if (!result.ok) return { loaded: false, running: false, pid: null };
  const state = /^\s*state = (\S+)/m.exec(result.output);
  const pid = /^\s*pid = (\d+)/m.exec(result.output);
  return {
    loaded: true,
    running: Boolean(state && state[1] === 'running'),
    pid: pid ? Number(pid[1]) : null,
  };
}

async function status() {
  return statusOf(MAIN);
}

async function forEachAgent(step) {
  const outputs = [];
  let ok = true;
  for (const label of LABELS) {
    const plist = plistFor(label);
    if (!fs.existsSync(plist)) continue;
    const result = await step(`${DOMAIN}/${label}`, plist);
    ok = ok && result.ok;
    outputs.push(result.output);
  }
  return { ok, output: outputs.filter(Boolean).join('; ') };
}

async function start() {
  return forEachAgent(async (service, plist) => {
    const current = await statusOf(service);
    if (!current.loaded) {
      const boot = await launchctl(['bootstrap', DOMAIN, plist]);
      if (!boot.ok) return boot;
    }
    if (current.running) return { ok: true, output: '' };
    return launchctl(['kickstart', service]);
  });
}

async function stop() {
  return forEachAgent(async (service) => {
    const current = await statusOf(service);
    if (!current.running) return { ok: true, output: '' };
    return launchctl(['kill', '15', service]);
  });
}

async function restart() {
  return forEachAgent(async (service, plist) => {
    const current = await statusOf(service);
    if (!current.loaded) {
      const boot = await launchctl(['bootstrap', DOMAIN, plist]);
      if (!boot.ok) return boot;
      return { ok: true, output: '' };
    }
    return launchctl(['kickstart', '-k', service]);
  });
}

const actions = { '/start': start, '/stop': stop, '/restart': restart };

// "Update Mac now" in the app: run the updater (the same one that runs every 6 hours) and report
// which files changed and the brain's version afterwards.
let updating = false;

function runUpdate() {
  const script = path.join(os.homedir(), '.qwen-app', 'update.sh');
  const env = {
    ...process.env,
    QWEN_FROM_CONTROL: '1',
    PATH: `${path.dirname(process.execPath)}:/usr/bin:/bin:/usr/sbin:/sbin`,
  };
  return new Promise((resolve) => {
    execFile('/bin/sh', [script], { env, timeout: 120000 }, (error, stdout, stderr) => {
      const output = `${stdout}${stderr}`;
      const updated = [...output.matchAll(/^updated (\S+)/gm)].map((m) => m[1]);
      const skipped = [...output.matchAll(/^(couldn't download \S+|skipping \S+.*)$/gm)].map((m) => m[1]);
      resolve({ ok: !error, updated, skipped });
    });
  });
}

async function brainVersion() {
  // The brain restarts after an update: give it a few tries.
  for (let attempt = 0; attempt < 6; attempt += 1) {
    try {
      const res = await fetch('http://127.0.0.1:8083/health', {
        headers: { Authorization: `Bearer ${readKey()}` }, signal: AbortSignal.timeout(2000),
      });
      if (res.ok) return (await res.json()).version || null;
    } catch { /* not up yet */ }
    await new Promise((r) => setTimeout(r, 1000));
  }
  return null;
}

function send(res, code, body) {
  res.writeHead(code, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(body));
}

const server = http.createServer(async (req, res) => {
  const url = req.url.split('?')[0];
  if (!authorized(req)) return send(res, 401, { error: 'wrong key' });
  try {
    if (req.method === 'GET' && url === '/status') {
      return send(res, 200, await status());
    }
    if (req.method === 'POST' && url === '/update') {
      // One update at a time (two taps, or the 6-hourly run starting at the same moment).
      if (updating) return send(res, 409, { error: 'An update is already running.' });
      updating = true;
      let result;
      try { result = await runUpdate(); } finally { updating = false; }
      const version = await brainVersion();
      console.log(new Date().toISOString(), '/update', result.updated.join(', ') || 'up to date');
      return send(res, 200, { ...result, brainVersion: version });
    }
    if (req.method === 'POST' && actions[url]) {
      const result = await actions[url]();
      await new Promise((r) => setTimeout(r, 700));
      const after = await status();
      console.log(new Date().toISOString(), url, result.ok ? 'ok' : `failed: ${result.output}`);
      return send(res, result.ok ? 200 : 500, { ...after, ok: result.ok, message: result.output });
    }
    return send(res, 404, { error: 'not found' });
  } catch (error) {
    return send(res, 500, { error: String(error) });
  }
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(new Date().toISOString(), `Qwen control helper listening on ${PORT}`);
});
