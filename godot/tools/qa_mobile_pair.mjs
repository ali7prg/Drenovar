// Linux, Node 24, Godot 4.6.3. Run after project import.
// DRENOVAR_SERVER_ROOT=/path/to/drenovar-server GODOT=godot node godot/tools/qa_mobile_pair.mjs
// Optional DRENOVAR_IOS_PCK points at DRENOVAR.pck extracted from the signed or unsigned IPA.
// All owners, verification codes, device keys, SQLite rows and user:// files are isolated.
import {spawn} from 'node:child_process';
import {createServer} from 'node:http';
import {createInterface} from 'node:readline';
import {mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';

const check = (pass, label) => { if (!pass) throw new Error('mobile_pair_' + label); };
check(process.platform === 'linux' && process.env.DRENOVAR_SERVER_ROOT, 'requires_linux_and_server_checkout');
const project = process.env.DRENOVAR_GODOT_PROJECT || resolve(import.meta.dirname, '../project');
const helper = resolve(process.env.DRENOVAR_SERVER_ROOT, 'v6/tests/helpers/v6-forest-realm.mjs');
const {V6ForestRealm} = await import(pathToFileURL(helper));
const realm = await new V6ForestRealm({newSettlements: false}).start();
realm.env.DRENOVAR_V6_GUEST_ACCOUNTS = 'true';
realm.now = Date.now();
const first = realm.client(), original = realm.client();
const key = 'device.' + original.secret;
const home = mkdtempSync(resolve(tmpdir(), 'drenovar-pair-'));
const allowed = new Set(['auth/info','auth/me','native/game/state','native/game/session/new',
  'native/game/command','native/game/account','pair/accept']);
let a, b, alias, revoked, valid, expired, origin, phase, failures = 0;
let accepted = 0, rejected = 0, stateFailure = false, meFailure = false;

async function post(client, route, body = {}, status = 200) {
  const result = await client.raw('POST', '/api/' + route, {body});
  check(result.status === status, route);
  return result.body;
}

async function forward(req, res) {
  const route = req.url.slice(5), session = req.headers['x-drenovar-session'];
  check(req.headers.host === origin.slice(7) && req.url.startsWith('/api/') && allowed.has(route), 'route');
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const body = chunks.length ? JSON.parse(Buffer.concat(chunks)) : undefined;
  if (route === 'native/game/command') check(['v6catalog','v6quote'].includes(body.kind), 'read_only');
  if (route === 'pair/accept') {
    check(!req.headers['x-drenovar-player'] && /^device\.[a-f0-9]{64}$/.test(session), 'fresh_device');
    check(session !== key && session !== revoked && session !== 'device.' + first.secret, 'old_key_reused');
    if (body.code === valid) {
      alias ??= session;
      check(alias === session, 'retry_same_device');
    } else check(body.code === expired, 'unexpected_code');
  } else if (session) check(session === key || session === alias, 'unexpected_device');
  const request = new Request(origin + req.url, {
    method: req.method, headers: req.headers, body: body ? JSON.stringify(body) : undefined
  });
  const result = await realm.worker.fetch(request, realm.env);
  const text = await result.text(), data = text ? JSON.parse(text) : {};
  const fail = () => res.writeHead(503, {'content-type':'application/json'}).end('{"error":"retry"}');
  if (route === 'pair/accept' && body.code === expired) {
    check(result.status === 409 && !data.paired, 'superseded_code');
    rejected++;
  } else check(result.status === 200 || result.status === 304, 'http_' + result.status);
  if (route === 'pair/accept' && data.paired) {
    check(data.playerId === a, 'target');
    if (++accepted === 1) return fail(); // Server committed the link, but the app lost the response.
  }
  if (session && session === alias && route === 'native/game/state' && !stateFailure) {
    stateFailure = true;
    return fail();
  }
  if (session && session === alias && route === 'auth/me' && !meFailure) {
    meFailure = true;
    return fail();
  }
  if (data.playerId && route !== 'pair/accept') check(data.playerId === (session === key ? b : a), 'wrong_owner');
  res.writeHead(result.status, Object.fromEntries(result.headers));
  res.end(text);
}

const server = createServer((req, res) => forward(req, res).catch(() => {
  failures++;
  res.writeHead(500).end();
}));

async function launch(name) {
  phase = name;
  const target = process.env.DRENOVAR_IOS_PCK
    ? ['--main-pack', resolve(process.env.DRENOVAR_IOS_PCK)] : ['--path', resolve(project)];
  const args = ['--verbose','--headless','--max-fps','30','--audio-driver','Dummy',...target,
    '-s',resolve(import.meta.dirname, 'qa_mobile_pair.gd'),'--','--hosted',
    '--server=' + origin,'--old-server=' + origin,'--phase=' + phase];
  const env = {HOME:home, TMPDIR:home, PATH:process.env.PATH, LANG:'C.UTF-8',
    XDG_DATA_HOME:home+'/data', XDG_CONFIG_HOME:home+'/config', XDG_CACHE_HOME:home+'/cache',
    DRENOVAR_PC:'0', DRENOVAR_MOBILE_ACCOUNTS:process.env.DRENOVAR_IOS_PCK ? '0' : '1', DRENOVAR_LANGUAGE:'ru'};
  const child = spawn(process.env.GODOT || 'godot', args, {env, cwd:home, timeout:240000});
  child.stdin.on('error', () => {});
  child.stdin.end(JSON.stringify({key, a, b, valid, expired}) + '\n');
  let passed = false, errors = 0, warnings = 0, checks = 0;
  for (const stream of [child.stdout, child.stderr]) {
    createInterface({input:stream}).on('line', line => {
      if (/^PAIR_QA (OK|FAIL) [a-z0-9_]+$/.test(line)) {
        console.log(phase, line);
        checks++;
        passed ||= line === 'PAIR_QA OK complete';
      }
      if (line.includes('ERROR:') || line.startsWith('PAIR_QA FAIL ')) errors++;
      if (line.includes('WARNING:')) warnings++;
      // Keep diagnostics useful without printing keys or codes.
      if (/ERROR:|WARNING:|Resource still in use:/.test(line)) {
        console.error(phase, line.slice(0, 180).replace(/(?:device\.)?[a-f\d]{16,}/ig, '[redacted]'));
      }
      if (/\.gd:\d+/.test(line) && errors) console.error(line.match(/[A-Za-z0-9_]+\.gd:\d+/)?.[0]);
    });
  }
  const code = await new Promise((ok, reject) => { child.once('close', ok); child.once('error', reject); });
  console.log(phase, {checks, errors, warnings, failures});
  check(code === 0 && passed && !errors && !failures, phase);
}

try {
  await new Promise(ok => server.listen(0, '127.0.0.1', ok));
  origin = 'http://127.0.0.1:' + server.address().port;
  a = (await post(first, 'auth/guest', {}, 201)).playerId;
  b = (await post(original, 'auth/guest', {}, 201)).playerId;
  check(a && b && a !== b, 'distinct_owners');
  expired = (await post(first, 'pair/create')).code;
  valid = (await post(first, 'pair/create')).code;
  await launch('transfer');
  check(accepted === 2 && rejected === 1 && stateFailure && meFailure, 'fault_coverage');
  const before = await realm.revision();
  await realm.restart();
  check(await realm.revision() === before, 'persisted');
  await launch('restart');
  revoked = alias;
  await post(realm.client({secret: revoked.slice(7)}), 'pair/revoke');
  alias = undefined;
  valid = (await post(first, 'pair/create')).code;
  await launch('recover');
  await post(realm.client(), 'pair/accept', {code:valid}, 409);
  const snapshot = await realm.snapshot();
  check(accepted === 3 && alias && alias !== revoked && Object.keys(snapshot.v6Aliases).length === 1, 'repaired');
  check(Object.keys(snapshot.accounts).length === 2 && snapshot.repository.players.length === 2, 'no_extra_accounts');
  check((await first.state()).playerId === a && (await original.state()).playerId === b, 'owners_intact');
  console.log('PASS mobile pairing, lost reply, failure recovery, relaunch and revoked key');
} finally {
  server.closeAllConnections();
  server.close();
  await realm.destroy();
  rmSync(home, {recursive:true, force:true});
}
