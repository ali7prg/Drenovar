// Linux, Node 24, Godot 4.6.3. Run after project import.
// DRENOVAR_SERVER_ROOT=/path/to/drenovar-server GODOT=godot node godot/tools/qa_mobile_pair.mjs
// Optional DRENOVAR_IOS_PCK points at DRENOVAR.pck extracted from the signed or unsigned IPA.
// Add DRENOVAR_PAIR_ESTABLISHED=1 for a linked device and 16 level-5 buildings.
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
// In addition to the fresh account case, reproduce a device that was connected
// by another device. Only the SQLite fixture is seeded. No real player data.
const established = process.env.DRENOVAR_PAIR_ESTABLISHED === '1';

async function seedTown(realm, id) {
  const load = name => import(pathToFileURL(resolve(process.env.DRENOVAR_SERVER_ROOT, 'v6', name)));
  const {WORLD} = await load('terrain.mjs');
  const {CATALOG, P} = await load('economy.mjs');
  const types = P.buildings.slice(0, 16).map(({id}) => id);
  const candidates = types.map(type => {
    const row = CATALOG.find(b => b.building_id === type && b.level === 5);
    const plots = Object.keys(WORLD.plots).filter(p => WORLD.plots[p].includes(row.environment));
    return {type, plots};
  }).sort((a,b) => a.plots.length - b.plots.length);
  const used = new Set();
  const buildings = candidates.map(({type,plots}) => {
    const plot = plots.find(p => !used.has(p));
    check(plot, 'town_layout');
    used.add(plot);
    return {id:'fixture-' + type, type, level:5, plot, paid_ledger:[]};
  });
  check(buildings.length === 16, 'town_size');
  await realm.edit(id, p => { p.v6.buildings = buildings; });
}

const realm = await new V6ForestRealm({newSettlements: false}).start();
realm.env.DRENOVAR_V6_GUEST_ACCOUNTS = 'true';
realm.now = Date.now();
const first = realm.client(), original = realm.client();
const key = 'device.' + original.secret;
let home = mkdtempSync(resolve(tmpdir(), 'drenovar-pair-'));
const allowed = new Set(['auth/info','auth/me','native/game/state','native/game/session/new',
  'native/game/command','native/game/account','pair/accept']);
let a, b, alias, revoked, valid, expired, origin, phase, failures = 0;
let wrongSelection = 0, rediscovered = 0;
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
  if (phase === 'fresh_stale' && route === 'native/game/state' && req.headers['x-drenovar-player'] === b) {
    check(result.status === 409 && data.profileChanged === true && session === alias, 'stale_profile_rejected');
    wrongSelection++;
  } else if (phase === 'fresh_stale' && route === 'native/game/state' && !req.headers['x-drenovar-player']) {
    check(wrongSelection === 1 && result.status === 200 && data.playerId === a && session === alias &&
      !req.headers['if-none-match'], 'restore_without_stale_hint');
    rediscovered++;
  } else if (route === 'pair/accept' && body.code === expired) {
    check(result.status === 409 && !data.paired, 'superseded_code');
    rejected++;
  } else check(result.status === 200 || result.status === 304, 'http_' + result.status);
  if (route === 'pair/accept' && data.paired) {
    check(data.playerId === a, 'target');
    if (!phase.startsWith('fresh') && ++accepted === 1) return fail(); // Server committed the link, but the app lost the response.
  }
  if (!phase.startsWith('fresh') && session && session === alias && route === 'native/game/state' && !stateFailure) {
    stateFailure = true;
    return fail();
  }
  if (!phase.startsWith('fresh') && session && session === alias && route === 'auth/me' && !meFailure) {
    meFailure = true;
    return fail();
  }
  if (data.playerId && route !== 'pair/accept') check(data.playerId === (session === key ? b : a), 'wrong_owner');
  res.writeHead(result.status, Object.fromEntries(result.headers));
  res.end(text);
}

const server = createServer((req, res) => forward(req, res).catch(error => {
  console.error('Failed local request', String(error.message).startsWith('mobile_pair_') ? error.message : 'backend_error');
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
  if (established) args.push('--established');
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
  const source = established ? realm.client() : first;
  if (established) {
    await seedTown(realm, a);
    const skip = await first.send(first.intro('skip_intro'));
    check(skip.status === 200 && skip.body.adventure.intro.status === 'acknowledged', 'completed_intro_' + skip.status);
    const initial = await post(first, 'pair/create');
    check((await post(source, 'pair/accept', {code:initial.code})).playerId === a, 'old_device');
  }
  const buildings = established ? JSON.stringify((await realm.player(a)).v6.buildings) : null;
  if (established) {
    // Fresh 1036.2 installation, separate from both the old and the upgraded device.
    valid = (await post(source, 'pair/create')).code;
    await launch('fresh');
    check(alias && (await source.state()).playerId === a, 'fresh_source_intact');
    await realm.restart();
    await launch('fresh_restart');
    await realm.restart();
    await launch('fresh_stale');
    check(wrongSelection === 1 && rediscovered === 1, 'restore_after_external_selection');
    check((await realm.client({secret:alias.slice(7)}).state()).playerId === a, 'fresh_target_intact');
    rmSync(home, {recursive:true, force:true});
    home = mkdtempSync(resolve(tmpdir(), 'drenovar-pair-'));
    alias = undefined;
  }
  expired = (await post(source, 'pair/create')).code;
  valid = (await post(source, 'pair/create')).code;
  await launch('transfer');
  check(accepted === 2 && rejected === 1 && stateFailure && meFailure, 'fault_coverage');
  const before = await realm.revision();
  await realm.restart();
  check(await realm.revision() === before, 'persisted');
  await launch('restart');
  revoked = alias;
  await post(realm.client({secret: revoked.slice(7)}), 'pair/revoke');
  alias = undefined;
  valid = (await post(source, 'pair/create')).code;
  await launch('recover');
  await post(realm.client(), 'pair/accept', {code:valid}, 409);
  const snapshot = await realm.snapshot();
  check(accepted === 3 && alias && alias !== revoked && Object.keys(snapshot.v6Aliases).length === (established ? 3 : 1), 'repaired');
  check(Object.keys(snapshot.accounts).length === 2 && snapshot.repository.players.length === 2, 'no_extra_accounts');
  check((await first.state()).playerId === a && (await original.state()).playerId === b, 'owners_intact');
  if (established) {
    check((await source.state()).playerId === a, 'old_device_still_connected');
    check(JSON.stringify((await realm.player(a)).v6.buildings) === buildings, 'buildings_unchanged');
    console.log('PASS connected source device and 16 level-5 buildings preserved');
  }
  console.log('PASS mobile pairing, lost reply, failure recovery, relaunch and revoked key');
} finally {
  server.closeAllConnections();
  server.close();
  await realm.destroy();
  rmSync(home, {recursive:true, force:true});
}
