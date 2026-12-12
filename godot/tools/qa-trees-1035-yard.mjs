// Build 1035: the client's forest-yard rule (godot/project/src/trees/yard_rule.gd) against the server's own
// functions. qa_trees_1035.gd writes, for every QA layout, the city and the ids the client takes out of the
// game (report.rule.dump); this script computes the same set with the server code (forest-yard-v1 formula:
// meadow ids, and from Town Hall III lairSight(yardPlan(city), t).outside < M or insideDistrict(city, t, M2))
// and fails on any difference.
//   DRENOVAR_SERVER_ROOT=<drenovar-server checkout> node godot/tools/qa-trees-1035-yard.mjs <qa_trees report.json>
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import path from 'node:path';

const root = process.env.DRENOVAR_SERVER_ROOT;
if (!root) { console.error('DRENOVAR_SERVER_ROOT is not set'); process.exit(2); }
const v92 = path.join(root, 'DRENOVAR-Server-v92');
const {TREE_POOL, forestLayout} = await import(pathToFileURL(path.join(v92, 'dist/city/woodland.js')).href);
const {insideDistrict} = await import(pathToFileURL(path.join(v92, 'dist/city/garrison-layout.js')).href);
const {yardPlan, lairSight, wallLevel} = await import(pathToFileURL(path.join(v92, 'gameplay37/server/navigation.mjs')).href);

const report = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const here = path.dirname(new URL(import.meta.url).pathname);
const meadow = new Set(JSON.parse(readFileSync(path.join(here, '../project/data/trees/owner_meadow_ids.json'), 'utf8')));
const M = report.rule.M, M2 = report.rule.M2;
// the client knows the trees of assets/game.json woods (the TREE_POOL trees on plantable ground); the others
// are never shown and are compared apart
// (build 1035, the wide river: and only those still on plantable ground — the client drops the trees the
// wider water took, src/river/river.gd prepare_data)
const plantable = new Set(forestLayout([], true).map(t => t.id));
const woods = new Set(JSON.parse(readFileSync(path.join(here, '../project/assets/game.json'), 'utf8')).woods.map(t => t.id).filter(id => plantable.has(id)));
let failures = 0;
for (const entry of report.rule.dump) {
  const city = entry.city, felled = new Set(city?.progress?.felled ?? []);
  const yard = (city?.buildings ?? []).length && wallLevel(city) >= 3 ? yardPlan(city) : null;
  const all = TREE_POOL.filter(t => !felled.has(t.id) && (meadow.has(t.id) || yard && (lairSight(yard, t).outside < M || M2 > 0 && insideDistrict(city, t, M2)))).map(t => t.id);
  const server = all.filter(id => woods.has(id)).sort();
  const unknown = all.length - server.length;
  const client = entry.gone.filter(id => !felled.has(id)).sort();
  const s = new Set(server), c = new Set(client);
  const onlyServer = server.filter(id => !c.has(id)), onlyClient = client.filter(id => !s.has(id));
  const ok = !onlyServer.length && !onlyClient.length;
  if (!ok) failures++;
  console.log(`${ok ? 'SAME' : 'DIFF'} ${entry.label}: server ${server.length}, client ${client.length} (+${unknown} gone pool trees the client never shows)` +
    (ok ? '' : `; only server ${onlyServer.slice(0, 8).join(',')}; only client ${onlyClient.slice(0, 8).join(',')}`));
}
console.log(`QA_TREES_YARD layouts ${report.rule.dump.length}, M ${M}, M2 ${M2}, meadow ${meadow.size}, differences ${failures}`);
process.exit(failures ? 1 : 0);
