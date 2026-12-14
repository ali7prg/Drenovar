// Build 1021: the server's own city routes for the march-lane checks
// (godot/project/tests/march_lanes/owner_city_routes.json, used by qa_march_lanes.gd).
// Input: a city dumped by dump_owner_city.gd (state, the client's wall as a march sends
// it, the creature targets). Output: marchRoute() of the v92 server with the reviewed
// route-approach-v2 patch, from the home square to each creature and to ring targets.
//   cd godot/project && godot --headless --path . -s ../tools/dump_owner_city.gd -- /tmp/city.json
//   node godot/tools/march-lane-routes.mjs /tmp/city.json godot/project/tests/march_lanes/owner_city_routes.json \
//     <path to drenovar-server>/DRENOVAR-Server-v92/gameplay37/server/navigation.mjs [<path to drenovar-server>/v6/city-route.mjs]
// Build 1035, solids (task #12): with drenovar-server v6 city-route.mjs the routes are a hunt's as v6 sends them
// (cityMarchRoute: set off 2 m inside the gate it takes, round every solid with the column's width); v92's own
// route is kept as `v92`.
// Node 24. Read-only use of the private server sources; nothing is sent anywhere.
import fs from 'node:fs';
import {pathToFileURL} from 'node:url';
const [input, output, navigation, cityRoute] = process.argv.slice(2);
const {marchRoute, home, routeUsesFerry, distance} = await import(pathToFileURL(navigation).href);
const v6 = cityRoute ? await import(pathToFileURL(cityRoute).href) : null;
const units = {'ENG-01': 6, 'ENG-02': 6, 'ENG-03': 4, 'ENG-04': 4, 'ENG-06': 4};
const dump = JSON.parse(fs.readFileSync(input, 'utf8'));
const city = dump.state.city;
const routes = [];
// The creatures of the city, and a ring of other targets around the walls (east bank too).
const targets = [...dump.targets];
// (build 1035: [36, -54] is the far bank of the wide river, Tenerys II's lair, reached by raft)
for (const [x, z] of [[-44, -44], [44, -40], [40, 44], [-46, 30], [10, -50], [-50, 0], [52, 10], [36, -54]]) targets.push({id: `t${x}_${z}`, x, z});
for (const t of targets) {
  try {
    const v92 = marchRoute(home, {x: t.x, z: t.z}, city, dump.wall);
    const path = v6 ? v6.cityMarchRoute(city, home, {x: t.x, z: t.z}, dump.wall, units, 2) : v92;
    routes.push({target: t.id, to: {x: t.x, z: t.z}, path, ferry: routeUsesFerry(path), length: distance(path), ...(v6 ? {v92, v92_length: distance(v92)} : {})});
  } catch (e) { routes.push({target: t.id, to: {x: t.x, z: t.z}, error: String(e.message ?? e)}); }
}
const source = v6 ? 'drenovar-server v6 city-route.mjs cityMarchRoute (a hunt: 2 m inside the gate, round the solids; v92 marchRoute as v92), Node 24'
  : 'DRENOVAR-Server-v92 gameplay37/server/navigation.mjs marchRoute (route-approach-v2 applied), Node 24';
fs.writeFileSync(output, JSON.stringify({source, home, wall: dump.wall, state: dump.state, routes}));
console.log(routes.map(r => `${r.target}: ${r.error ?? (r.path.length + ' pts, ' + r.length.toFixed(1) + ' m, ferry=' + r.ferry)}`).join('\n'));
