// Qwen control helper: lets the Qwen app start, stop and restart the llama server.
// Runs as the com.hotwheelz3000.qwen-control LaunchAgent on port 8081. Node standard library only.
// Every request needs the same key as the server (~/models/key.txt). It can only run the
// launchctl commands below, nothing else.
'use strict';
const http = require('http');
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const { execFile } = require('child_process');

const PORT = Number(process.env.QWEN_CONTROL_PORT || 8081);
const LABEL = 'com.hotwheelz3000.qwen-server';
const DOMAIN = `gui/${process.getuid()}`;
const SERVICE = `${DOMAIN}/${LABEL}`;
const PLIST = path.join(os.homedir(), 'Library', 'LaunchAgents', `${LABEL}.plist`);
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

async function status() {
  const result = await launchctl(['print', SERVICE]);
  if (!result.ok) return { loaded: false, running: false, pid: null };
  const state = /^\s*state = (\S+)/m.exec(result.output);
  const pid = /^\s*pid = (\d+)/m.exec(result.output);
  return {
    loaded: true,
    running: Boolean(state && state[1] === 'running'),
    pid: pid ? Number(pid[1]) : null,
  };
}

async function start() {
  const current = await status();
  if (!current.loaded) {
    const boot = await launchctl(['bootstrap', DOMAIN, PLIST]);
    if (!boot.ok) return boot;
  }
  if (current.running) return { ok: true, output: 'already running' };
  return launchctl(['kickstart', SERVICE]);
}

async function stop() {
  const current = await status();
  if (!current.running) return { ok: true, output: 'not running' };
  return launchctl(['kill', '15', SERVICE]);
}

async function restart() {
  const current = await status();
  if (!current.loaded || !current.running) return start();
  return launchctl(['kickstart', '-k', SERVICE]);
}

const actions = { '/start': start, '/stop': stop, '/restart': restart };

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
