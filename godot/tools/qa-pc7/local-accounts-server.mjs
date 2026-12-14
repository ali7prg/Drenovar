// Local stand-in for the test Worker drenovar-game-test: the release Worker of a drenovar-server
// checkout (DRENOVAR_SERVER_ROOT) over SQLite, with guest accounts, email codes into the QA mailbox
// (/api/qa/mail) and the adventure on. QA only; never touches a hosted database.
//   DRENOVAR_SERVER_ROOT=/home/user/drenovar-server PORT=8419 DB=/tmp/x.sqlite node local-accounts-server.mjs
import {createServer} from 'node:http';
import {DatabaseSync} from 'node:sqlite';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';

const source = process.env.DRENOVAR_SERVER_ROOT;
const at = file => import(pathToFileURL(resolve(source, file)));
const {sqliteD1} = await at('v6/sqlite-d1.mjs');
const {snapshotStore} = await at('v6/snapshot-store.mjs');
const {releaseWorker} = await at('v6/worker-release.mjs');
const {VERSION} = await at('v6/economy.mjs');
const REALM = 'drenovar-game-v92';
const sql = new DatabaseSync(process.env.DB ?? ':memory:');
sql.exec('CREATE TABLE IF NOT EXISTS game_realm37(id TEXT PRIMARY KEY,revision INTEGER NOT NULL,data TEXT NOT NULL)');
const db = sqliteD1(sql);
const store = snapshotStore(db);
if (!(await store.load(REALM))) {
  await store.init(REALM);
  const row = await store.load(REALM), s = JSON.parse(row.data);
  s.v6Migration = {version: 'test', schema: 6, economy: VERSION};
  await store.commit(REALM, row.revision, JSON.stringify(s));
}
let offset = 0;   // POST /__qa/advance?ms=<n>: the server clock moves forward (code limits, expiry)
const worker = releaseWorker({log: () => {}, clock: () => Date.now() + offset});
const env = {DB: db, DRENOVAR_V6_RELEASE_ENABLED: 'true', DRENOVAR_V6_OWNER_LOGIN: 'false', DRENOVAR_V6_NEW_SETTLEMENTS: 'true',
  DRENOVAR_V6_ADVENTURE: 'true', DRENOVAR_V6_GUEST_ACCOUNTS: 'true', DRENOVAR_LINK_KEY: 'q'.repeat(40),
  DRENOVAR_QA_TEST_REALM: 'true', DRENOVAR_QA_MAILBOX: 'true'};
const log = [];
const server = createServer(async (req, res) => {
  const chunks = [];
  for await (const b of req) chunks.push(b);
  const url = 'http://' + req.headers.host + req.url;
  if (req.url.startsWith('/__qa/advance')) {
    offset += Number(new URL(url).searchParams.get('ms') ?? 0);
    res.writeHead(200, {'content-type': 'application/json'}); res.end(JSON.stringify({offset})); return;
  }
  const headers = new Headers();
  for (const [k, v] of Object.entries(req.headers)) if (typeof v === 'string' && k !== 'host') headers.set(k, v);
  const started = Date.now();
  try {
    const answer = await worker.fetch(new Request(url, {method: req.method, headers, ...(['GET', 'HEAD'].includes(req.method) ? {} : {body: Buffer.concat(chunks)})}), env, {waitUntil() {}});
    const body = Buffer.from(await answer.arrayBuffer());
    res.writeHead(answer.status, Object.fromEntries(answer.headers));
    res.end(body);
    log.push({at: started, ms: Date.now() - started, method: req.method, path: req.url.split('?')[0], status: answer.status});
    if (process.env.VERBOSE) console.log(req.method, req.url.split('?')[0], answer.status, Date.now() - started, 'ms');
  } catch (e) {
    res.writeHead(500); res.end(String(e));
    console.log('ERROR', req.url, e);
  }
});
server.listen(Number(process.env.PORT ?? 8419), '127.0.0.1', () => console.log('local accounts server http://127.0.0.1:' + server.address().port));
