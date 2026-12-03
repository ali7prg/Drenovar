// Capture realm for the gameplay trailer: the V6 server code of a local drenovar-server checkout
// (DRENOVAR_SERVER_ROOT) over an in-memory SQLite realm. Synthetic only: it never opens a hosted
// database, and the settlement it creates exists for one recording.
//
// The clock is the capture's frame clock (VCLOCK_FILE, see vclock.c): server time moves only when
// the game draws a frame, so build timers, training and marches run at film speed however long a
// frame takes to render.
//
//   DRENOVAR_SERVER_ROOT=/path/to/drenovar-server VCLOCK_FILE=/path/clock.bin \
//     node --experimental-sqlite qa/trailer/server.mjs
//
// POST /cap/player {ops:[…]}   edits the settlement (see `apply` below); answers {ok, player?}
// GET  /cap/peek               the raw player record (for writing scenes)
import {createServer} from 'node:http';
import {DatabaseSync} from 'node:sqlite';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {openSync, readSync} from 'node:fs';

const source = process.env.DRENOVAR_SERVER_ROOT;
if (!source) throw Error('DRENOVAR_SERVER_ROOT must name a local server checkout');
const moduleAt = file => import(pathToFileURL(resolve(source, file)));
const {sqliteD1} = await moduleAt('v6/sqlite-d1.mjs');
const {handleV6Request, TEST_REALM} = await moduleAt('v6/http.mjs');
const {snapshotStore} = await moduleAt('v6/snapshot-store.mjs');
const {project} = await moduleAt('v6/game.mjs');
const sql = new DatabaseSync(':memory:');
sql.exec('CREATE TABLE game_realm37(id TEXT PRIMARY KEY,revision INTEGER NOT NULL,data TEXT NOT NULL)');
const db = sqliteD1(sql), store = snapshotStore(db);
const port = Number(process.env.CAP_PORT ?? 8811);
const adventure = process.env.CAP_ADVENTURE === '1';
const DEVICE = 'device.' + 'c'.repeat(64);

// Film clock: a fixed start plus the virtual nanoseconds of the capture.
const T0 = Number(process.env.CAP_T0 ?? Date.UTC(2026, 11, 3, 9, 0, 0));
const clockFile = process.env.VCLOCK_FILE ? openSync(process.env.VCLOCK_FILE, 'r') : null;
const cell = Buffer.alloc(8);
let manual = 0;
const clock = () => {
 if (clockFile === null) return T0 + manual;
 readSync(clockFile, cell, 0, 8, 8);
 return T0 + Math.floor(Number(cell.readBigInt64LE(0)) / 1e6) + manual;
};

async function mutatePlayer(change) {
 const row = await store.load(TEST_REALM);
 if (!row) return null;
 const realm = JSON.parse(row.data);
 let out = null;
 for (const entry of realm.repository?.players ?? []) {
  const player = JSON.parse(entry[1].state);
  change(player, realm);
  out = project(player);
  entry[1].state = JSON.stringify(out);
 }
 await store.commit(TEST_REALM, row.revision, JSON.stringify(realm));
 return out;
}

// One edit of the settlement record. Kept to what the scenes need.
function apply(p, op) {
 const v6 = p.v6;
 switch (op.op) {
  case 'stock': Object.assign(v6.stock, op.values); break;                      // {wood, food, stone, iron, coins}
  case 'army': v6.healthy = {...op.units}; break;                               // {'ENG-01': 20}
  case 'level': v6.buildings.find(b => b.type === op.type).level = op.level; break;
  case 'set': {                                                                  // {path:'v6.x.y', value}
   const keys = op.path.split('.'); let at = p;
   for (const k of keys.slice(0, -1)) at = at[k] ??= {};
   at[keys.at(-1)] = op.value; break;
  }
  case 'delete': {
   const keys = op.path.split('.'); let at = p;
   for (const k of keys.slice(0, -1)) at = at?.[k];
   if (at) delete at[keys.at(-1)]; break;
  }
  default: throw Error('unknown op ' + op.op);
 }
}

const json = (res, code, value) => res.writeHead(code, {'content-type': 'application/json'}).end(JSON.stringify(value));

createServer(async (req, res) => {
 try {
  const url = new URL(req.url, `http://127.0.0.1:${port}`);
  const chunks = []; for await (const b of req) chunks.push(b);
  const body = Buffer.concat(chunks);
  if (url.pathname === '/cap/now') return json(res, 200, {now: clock()});
  if (url.pathname === '/cap/advance') {                                         // jump cuts: skip a long timer
   manual += Number(url.searchParams.get('ms') ?? 0);
   return json(res, 200, {now: clock()});
  }
  if (url.pathname === '/cap/peek') {
   const row = await store.load(TEST_REALM);
   const realm = row ? JSON.parse(row.data) : {};
   const players = (realm.repository?.players ?? []).map(e => JSON.parse(e[1].state));
   const full = url.searchParams.get('realm') === '1';
   return json(res, 200, full ? {...realm, repository: {...realm.repository, players}} : (players[0] ?? {}));
  }
  if (url.pathname === '/cap/player') {
   const input = JSON.parse(body);
   const out = await mutatePlayer(p => { for (const op of input.ops ?? []) apply(p, op); });
   return json(res, out ? 200 : 404, {ok: !!out});
  }
  if (!url.pathname.startsWith('/api/')) { res.writeHead(404).end(); return; }
  const headers = {...req.headers};
  if (!headers['x-drenovar-session']) headers['x-drenovar-session'] = DEVICE;
  const response = await handleV6Request(new Request(url, {
   method: req.method, headers, ...(!['GET', 'HEAD'].includes(req.method) ? {body} : {})
  }), db, {clock, adventure});
  const data = Buffer.from(await response.arrayBuffer());
  if (process.env.CAP_VERBOSE) {
   let kind = '';
   try { if (body.length) { const c = JSON.parse(body); kind = [c.kind, c.action].filter(Boolean).join('/'); } } catch {}
   console.log(clock() - T0, req.method, url.pathname, kind, response.status, data.length);
  }
  const out = Object.fromEntries(response.headers);
  if (response.status === 304) { res.writeHead(304, out); res.end(); return; }
  res.writeHead(response.status, out).end(data);
 } catch (e) { console.error(e.stack); if (!res.headersSent) res.writeHead(500).end(JSON.stringify({error: e.message})); }
}).listen(port, '127.0.0.1', () => console.log(`CAPTURE_REALM http://127.0.0.1:${port} adventure=${adventure} source=${source}`));
