// Build 1035, solids (task #12): the server's city routes for the solids checks (qa_solids_1035.gd): for every
// town of godot/tools/dump_cities_1035.gd and each target, v92's hunt route (marchRoute, set off 2 m inside the
// gate it takes) and drenovar-server v6 city-route.mjs cityMarchRoute (the same, walked round the solids).
//   node godot/tools/solids-routes-1035.mjs /tmp/cities.json godot/project/tests/solids_1035/city_routes.json <drenovar-server>
// Node 24. Read-only use of the server sources; nothing is sent anywhere.
import fs from 'node:fs';
import {pathToFileURL} from 'node:url';
const [input, output, server] = process.argv.slice(2);
const at = rel => pathToFileURL(`${server}/${rel}`).href;
const {marchRoute, home, routeUsesFerry, distance, parseWall} = await import(at('DRENOVAR-Server-v92/gameplay37/server/navigation.mjs'));
const {trimInside} = await import(at('v6/wall-route.mjs'));
const {cityMarchRoute} = await import(at('v6/city-route.mjs'));
const units = {'ENG-01': 6, 'ENG-02': 6, 'ENG-03': 4, 'ENG-04': 4, 'ENG-06': 4};
const towns = JSON.parse(fs.readFileSync(input, 'utf8'));
const out = [];
for (const town of towns) {
  const wall = Object.keys(town.wall).length ? town.wall : null, plan = parseWall(wall), routes = [];
  for (const t of town.targets) {
    const to = {x: t.x, z: t.z};
    try {
      let old = marchRoute(home, to, town.state.city, wall);
      if (plan) old = trimInside(old, plan, 'start', 2);
      const started = performance.now();
      const info = {};
      const path = cityMarchRoute(town.state.city, home, to, wall, units, plan ? 2 : null, {info});
      const ms = performance.now() - started;
      routes.push({target: t.id, to, old, path, ferry: routeUsesFerry(path), old_m: distance(old), new_m: distance(path), ms, kept: info.kept ?? 0});
    } catch (e) { routes.push({target: t.id, to, error: String(e.message ?? e)}); }
  }
  out.push({name: town.name, hall: town.hall, wall: town.wall, state: town.state, units, routes});
  console.log(town.name, routes.map(r => r.error ? `${r.target}: ${r.error}` : `${r.target.slice(0, 8)} ${r.old_m.toFixed(0)}->${r.new_m.toFixed(0)}m ${r.ms.toFixed(1)}ms${r.kept ? ' KEPT' + r.kept : ''}`).join(' | '));
}
fs.mkdirSync(output.replace(/[^/]+$/, ''), {recursive: true});
fs.writeFileSync(output, JSON.stringify(out));
