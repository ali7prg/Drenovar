// Build 1035 «широкая река»: the server's own river numbers for the client checks (qa_river_1035.gd).
// Read-only use of the private server sources: landform.js (river, ground, plantable), woodland.js
// (TREE_POOL) and navigation.mjs (creature lairs, march routes with rafts). Nothing is sent anywhere and
// no server code is copied: the output holds numbers only.
//   DRENOVAR_SERVER_ROOT=<drenovar-server checkout> node godot/tools/river-1035-server-samples.mjs \
//     godot/project/tests/river_1035/server_river.json
// The QA cities are built exactly like qa_river_1035.gd city_for(): hall I and III with the three starter
// buildings, hall V with a building on every dry plot (FILL_TYPES in plot order).
import {readFileSync, writeFileSync, mkdirSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {createHash} from 'node:crypto';
import path from 'node:path';

const root = process.env.DRENOVAR_SERVER_ROOT;
if (!root) { console.error('DRENOVAR_SERVER_ROOT is not set'); process.exit(2); }
const out = process.argv[2];
if (!out) { console.error('usage: river-1035-server-samples.mjs <output.json>'); process.exit(2); }
const v92 = path.join(root, 'DRENOVAR-Server-v92');
const url = rel => pathToFileURL(path.join(v92, rel)).href;
const L = await import(url('dist/city/landform.js'));
const {TREE_POOL, forestLayout} = await import(url('dist/city/woodland.js'));
const {VILLAGE_PLOTS} = await import(url('dist/city/village-layout29.js'));
const N = await import(url('gameplay37/server/navigation.mjs'));

const FILL_TYPES = ['RES-01', 'RES-04', 'MIL-01', 'ECO-04', 'ECO-01', 'MIL-02', 'MIL-03', 'RES-02', 'RES-03',
  'RES-05', 'ECO-03', 'SUP-01', 'SUP-02', 'SUP-04', 'SUP-05', 'MIL-04', 'MIL-05'];
const r6 = v => Math.round(v * 1e6) / 1e6;
const dry = p => [-6, 0, 6].every(x => [-6, 0, 6].every(z => L.plantable(p.x + x, p.z + z)));

function cityFor(hall, layout) {
  const buildings = [{id: 'building-v1-0', type: 'ECO-05', plotId: 'v1-0', level: hall}];
  if (layout === 'fixture') {
    for (const [plot, type] of [['v1-1', 'RES-01'], ['v1-2', 'RES-04'], ['v1-3', 'MIL-01']])
      buildings.push({id: 'building-' + plot, type, plotId: plot, level: 1});
  } else {
    let n = 0;
    for (const plot of VILLAGE_PLOTS) {
      if (plot.id === 'v1-0' || !dry(plot)) continue;
      const type = plot.id === 'v1-15' ? 'SUP-03' : FILL_TYPES[n % FILL_TYPES.length];
      n++;
      buildings.push({id: 'building-' + plot.id, type, plotId: plot.id, level: type === 'SUP-03' ? hall : Math.min(Math.max(1 + n % 3, 1), hall)});
    }
  }
  return {buildings, kingdom: {clearedPlots: buildings.map(b => b.plotId)}, progress: {felled: []}};
}

const samples = [];
for (let z = -112; z <= 112; z += 2) {
  samples.push({z, reach: r6(L.riverReach ? L.riverReach(z) : 0), center: r6(L.riverCenter(z)), width: r6(L.riverWidth(z)),
    wetWest: r6(L.riverWetEdge(z, -1)), wetEast: r6(L.riverWetEdge(z, 1))});
}
// ground and plantable on both banks of the river and across the new reach (x relative to the town bank)
const ground = [];
for (let z = -110; z <= 110; z += 3.5) {
  const town = L.riverCenter(z) - L.riverWidth(z);
  for (let dx = -14; dx <= 60; dx += 2.3) {
    const x = town + dx;
    ground.push([r6(x), z, r6(L.surfaceHeight(x, z)), L.plantable(x, z) ? 1 : 0]);
  }
}
const cities = {};
for (const [hall, layout] of [[1, 'fixture'], [3, 'fixture'], [5, 'all']]) {
  const city = cityFor(hall, layout);
  const spawns = N.citySpawns(city).map(p => ({x: p.x, z: p.z, y: r6(p.y)}));
  const routes = spawns.map((p, i) => {
    try {
      const route = N.marchRoute(N.home, p, city, null);
      return {level: i + 1, to: {x: p.x, z: p.z}, ferry: N.routeUsesFerry(route), length: r6(N.distance(route)), path: route.map(q => ({x: r6(q.x), z: r6(q.z)}))};
    } catch (e) { return {level: i + 1, to: {x: p.x, z: p.z}, error: String(e.message ?? e)}; }
  });
  cities[`${hall}-${layout}`] = {buildings: city.buildings, spawns, routes};
}
const landform = readFileSync(path.join(v92, 'dist/city/landform.js'));
const result = {
  source: 'DRENOVAR-Server-v92 dist/city/landform.js, woodland.js, gameplay37/server/navigation.mjs (read-only), Node ' + process.versions.node,
  landformSha256: createHash('sha256').update(landform).digest('hex'),
  waterLevel: L.WATER_LEVEL,
  home: N.home,
  samples, ground,
  plantableTrees: forestLayout([], true).map(t => t.id).sort(),
  cities,
};
mkdirSync(path.dirname(out), {recursive: true});
writeFileSync(out, JSON.stringify(result));
console.log(`river samples ${samples.length}, ground ${ground.length}, plantable pool trees ${result.plantableTrees.length}`);
for (const [k, c] of Object.entries(cities))
  console.log(k, c.spawns.map(s => `(${s.x},${s.z})`).join(' '), c.routes.map(r => r.error ?? `${r.length.toFixed(1)} m${r.ferry ? ' raft' : ''}`).join(' | '));
