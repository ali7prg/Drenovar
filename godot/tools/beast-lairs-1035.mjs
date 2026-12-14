// Build 1035, beasts visible in fights (task #13): the fixtures of qa_beasts_visible_1035.gd.
//  · tests/beasts_1035/lairs.json: each test town's city beasts (tests/solids_1035/city_routes.json) where the server
//    puts them for a new player (drenovar-server v6 gate-lairs.mjs: gateLairSpots, gatePatrol; v92 citySpawns /
//    cityPatrol for a level with no place off the gates): {town: [{id, species, level, home, patrol}]};
//  · tests/beasts_1035/world_sites.json: the world map's creature sites as the server publishes them (world62.mjs
//    worldCreatureSites): [{id, species, level, position, patrol}];
//  · tests/beasts_1035/lair_fog.json: round 10, the fog cells the server counts as known land round each town's
//    lairs (v6 lair-room.mjs markLairFog, base64 of the 392 fog bytes): {town: base64}; the device must clear the
//    same ones (beast_glades.gd fog_bits_of, checked by qa_beasts_visible_1035.gd --sweep);
//  · tests/beasts_1035/extra_towns.json: round 11, the server's own 26-building town (v6/tests/fixtures/
//    navigation-1012.json, its third city, Town Hall V as saved) in the shape of tests/solids_1035/city_routes.json
//    (the dense town's state round it): {name: 'fixture26', state, units}; its lairs and fog cells as above;
//  · checks that tests/beasts_1035/far_ground.json (the device's ground beyond the city map) is the server's
//    v6/lair-far-ground.json byte for byte.
//   node godot/tools/beast-lairs-1035.mjs <drenovar-server root>
// Node 22+. Read-only use of the server sources; nothing is sent anywhere.
import fs from 'node:fs';
import {pathToFileURL} from 'node:url';
const server = process.argv[2];
const repo = new URL('../../', import.meta.url).pathname;
const at = rel => pathToFileURL(`${server}/${rel}`).href;
const {gateZones, gateLairSpots, gatePatrol} = await import(at('v6/gate-lairs.mjs'));
const {citySpawns, cityPatrol} = await import(at('DRENOVAR-Server-v92/gameplay37/server/navigation.mjs'));
const {worldCreatureSites} = await import(at('DRENOVAR-Server-v92/gameplay37/server/world62.mjs'));
const {markLairFog} = await import(at('v6/lair-room.mjs'));
const towns = JSON.parse(fs.readFileSync(`${repo}godot/project/tests/solids_1035/city_routes.json`, 'utf8'));
const fixture = JSON.parse(fs.readFileSync(`${server}/v6/tests/fixtures/navigation-1012.json`, 'utf8'));
const dense = towns.find(t => t.name === 'hall5_dense');
const extra = [{name: 'fixture26', units: dense.units, state: {...structuredClone(dense.state), city: (({v6, ...c}) => c)(structuredClone(fixture.cities[2]))}}];
towns.push(...extra);
const lairs = {};
for (const t of towns) {
  const p = {city: t.state.city, v6: {}};
  const zones = gateZones(p), spots = gateLairSpots(p.city, zones, []), v92 = citySpawns(p.city);
  lairs[t.name] = t.state.encounters.filter(e => (e.map ?? 'city') === 'city').map(e => {
    const level = e.level ?? 1, spot = spots[level - 1];
    const home = spot ? {x: spot.x, z: spot.z} : {x: v92[level - 1].x, z: v92[level - 1].z};
    return {id: e.id, species: e.species, level, home, patrol: spot ? gatePatrol(home, p.city, zones, spot.wall ?? null, !!spot.far) : cityPatrol(home, p.city)};
  });
}
fs.mkdirSync(`${repo}godot/project/tests/beasts_1035`, {recursive: true});
fs.writeFileSync(`${repo}godot/project/tests/beasts_1035/lairs.json`, JSON.stringify(lairs));
fs.writeFileSync(`${repo}godot/project/tests/beasts_1035/extra_towns.json`, JSON.stringify(extra));
const fog = Object.fromEntries(Object.entries(lairs).map(([town, list]) =>
  [town, Buffer.from(markLairFog(new Uint8Array(392), list.map(e => [e.home, ...e.patrol]))).toString('base64')]));
fs.writeFileSync(`${repo}godot/project/tests/beasts_1035/lair_fog.json`, JSON.stringify(fog));
// round 11: the far ground table is one file in both repositories (exported by qa_beasts_visible_1035.gd
// --export-far-ground; the server's lair-room.mjs judges lairs beyond the city map on it)
const farClient = fs.readFileSync(`${repo}godot/project/tests/beasts_1035/far_ground.json`, 'utf8');
const farServer = fs.readFileSync(`${server}/v6/lair-far-ground.json`, 'utf8');
if (farClient !== farServer) throw new Error('tests/beasts_1035/far_ground.json differs from the server\'s v6/lair-far-ground.json');
const sites = worldCreatureSites.map(s => ({id: s.id, species: s.spec.id, level: s.level, position: s.position, patrol: s.patrol}));
fs.writeFileSync(`${repo}godot/project/tests/beasts_1035/world_sites.json`, JSON.stringify(sites));
console.log(JSON.stringify({towns: Object.keys(lairs).length, beasts: Object.values(lairs).flat().length, world_sites: sites.length}));
