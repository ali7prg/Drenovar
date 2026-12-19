// Regenerate the offline fixture with Node 24 and the local v6 server checkout.
// node godot/tools/settlement-route.mjs <drenovar-server> >godot/tools/fixtures/settlement-route.json
// Only the graph and projection functions run. No server, network or player data.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
const server = process.argv[2];
assert(server, 'pass the path to drenovar-server');
const src = file => pathToFileURL(`${server}/v6/forest/server/src/${file}.mjs`).href;
const {buildNavGraph, planPath} = await import(src('navgraph'));
const {buildMove, projectMove, projectHorseMove, squadSpeed} = await import(src('movement'));
const fixture = new URL('../project/data/forest_rescue/game/fixtures/boss_unlocked.json', import.meta.url);
const {adventure} = JSON.parse(readFileSync(fixture, 'utf8'));
const graph = buildNavGraph();
const home = adventure.squad.node, site = 'lf_site_10';
const speed = squadSpeed(adventure.squad.units);
const moves = {};
let now = adventure.serverTime, serial = 0;
assert.equal(planPath(graph, 'SUP-03', site), null, 'Gate became navigable. Exercise its real route.');
for (const [fromRef, targetId] of [[home, site], [site, home]]) {
  const move = buildMove(graph, {serial: ++serial, kind: 'walk', fromRef, targetId, now, speed});
  const squad = projectMove(graph, move);
  const {path, ...horse} = projectHorseMove(graph, move, squad);
  assert.deepEqual(path, squad.path);
  moves[targetId] = {squad, horse};
  now = move.arriveAt + 4000;
}
// Each glade way is a straight spoke. Keep every authored leg, including
// both plate approaches and each intermediate symbol on a trail-cache path.
moves.glades = {};
for (const way of graph.ways.values()) {
  if (way.kind !== 'glade') continue;
  moves.glades[way.id] = [way.points.at(0), way.points.at(-1)].map(({x,z}) => [x,z]);
}
console.log(JSON.stringify(moves));
