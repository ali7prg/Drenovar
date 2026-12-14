// Build 1035, solids (task #12): world marches for the solids checks (qa_solids_1035.gd --world): from towns to
// creatures and to other towns, v92's route (world62.mjs worldPath) and drenovar-server v6 world-route.mjs's (round
// the world map's solids and mountains; `climb`: a town with no way down but over a mountain's side). The pairs: every fourth town to its three nearest creatures and its two
// nearest towns, and the twelve marches whose v92 route crosses the most of a mountain's side or a mountain model.
//   node godot/tools/world-routes-1035.mjs godot/project/tests/solids_1035/world_routes.json <drenovar-server>
// Node 22+. Read-only use of the server sources; nothing is sent anywhere.
import fs from 'node:fs';
import {pathToFileURL} from 'node:url';
const [output, server] = process.argv.slice(2);
const at = rel => pathToFileURL(`${server}/${rel}`).href;
const {worldSites62} = await import(at('DRENOVAR-Server-v92/dist/environment/world-sites62.js'));
const {worldPath, worldCreatureSites} = await import(at('DRENOVAR-Server-v92/gameplay37/server/world62.mjs'));
const {distance} = await import(at('DRENOVAR-Server-v92/gameplay37/server/navigation.mjs'));
const {worldMarchRoute, worldPlan, worldNeed, onCliff} = await import(at('v6/world-route.mjs'));
const units = {'ENG-01': 10, 'ENG-02': 6, 'ENG-03': 4, 'ENG-06': 4};
const towns = worldSites62(), creatures = worldCreatureSites.map(c => ({id: c.id, ...c.position}));
const pairs = [];
const near = (p, list, n) => list.filter(q => q !== p).map(q => [Math.hypot(q.x - p.x, q.z - p.z), q]).sort((a, b) => a[0] - b[0]).slice(0, n).map(x => x[1]);
for (let i = 0; i < towns.length; i += 4) {
  for (const c of near(towns[i], creatures, 3)) pairs.push({kind: 'creature', from: i, to_id: c.id, to: {x: c.x, z: c.z}});
  for (const t of near(towns[i], towns, 2)) pairs.push({kind: 'pvp', from: i, to_id: 'slot-' + towns.indexOf(t), to: {x: t.x, z: t.z}});
}
// the v92 routes that cross mountains the most (cells of a cliff along the way, every 0.5 m)
const climbs = [];
for (const [i, a] of towns.entries()) for (const c of creatures) {
  const old = worldPath(a, c);
  let on = 0;
  for (let k = 1; k < old.length; k++) {
    const p = old[k - 1], q = old[k], n = Math.ceil(Math.hypot(q.x - p.x, q.z - p.z) / 0.5);
    for (let m = 0; m < n; m++) { const s = {x: p.x + (q.x - p.x) * m / n, z: p.z + (q.z - p.z) * m / n}; if (onCliff(s)) on++; }
  }
  if (on > 0) climbs.push([on, {kind: 'mountain', from: i, to_id: c.id, to: {x: c.x, z: c.z}}]);
}
climbs.sort((a, b) => b[0] - a[0]);
for (const [, p] of climbs.slice(0, 12)) if (!pairs.some(q => q.from === p.from && q.to_id === p.to_id)) pairs.push(p);
const out = [];
for (const p of pairs) {
  const from = towns[p.from], old = worldPath(from, p.to), started = performance.now(), path = worldMarchRoute(from, p.to, units);
  const ms = performance.now() - started, climb = !worldPlan(from, p.to, worldNeed(units));
  out.push({...p, from_at: {x: from.x, z: from.z}, old, path, old_m: distance(old), new_m: distance(path), ms, climb});
}
fs.mkdirSync(output.replace(/[^/]+$/, ''), {recursive: true});
fs.writeFileSync(output, JSON.stringify({units, pairs: out}));
// qa_march_lanes.gd's world marches (four starts to Velkor I), as the server routes them now
const lanes = output.replace(/solids_1035\/[^/]+$/, 'march_lanes/world_routes.json'), velkor = {x: -0.35, z: -60.13};
const starts = [[0, -26], [-34, -40], [30, -80], [-40.97, -29.41]].map(([x, z]) => ({x, z}));
fs.writeFileSync(lanes, JSON.stringify({source: 'drenovar-server v6 world-route.mjs worldMarchRoute (godot/tools/world-routes-1035.mjs)', units: {'ENG-01': 6, 'ENG-02': 6, 'ENG-03': 4, 'ENG-04': 4, 'ENG-06': 4},
  routes: starts.map(from => ({from, to: velkor, path: worldMarchRoute(from, velkor, {'ENG-01': 6, 'ENG-02': 6, 'ENG-03': 4, 'ENG-04': 4, 'ENG-06': 4})}))}));
const ms = out.map(r => r.ms).sort((a, b) => a - b);
console.log(JSON.stringify({pairs: out.length, mountain: out.filter(r => r.kind === 'mountain').length, climb: out.filter(r => r.climb).length, old_m: Math.round(out.reduce((s, r) => s + r.old_m, 0)), new_m: Math.round(out.reduce((s, r) => s + r.new_m, 0)), p95_ms: +ms[Math.floor(ms.length * 0.95)].toFixed(1)}));
