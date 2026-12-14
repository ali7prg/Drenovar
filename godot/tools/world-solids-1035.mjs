// Build 1035, solids (task #12, the owner 2026-12-13: «войско сквозь стены, сквозь камни, сквозь горы не проходили…»):
// the solid things of the world map, one table for the device and the server, so a world march is planned round the
// same solids it is drawn among.
//  · trees: a trunk's disc (march_lanes.gd TRUNK 0.24 x the model's scale);
//  · rocks, the mountain models (massifs, spires, ridges, peaks, cliff edges), fallen logs and stumps, fences, ruins,
//    cottages, lookouts, quarries and deposits: the model's footprint (assets/environment/scenery-footprints.json)
//    as a box turned and scaled as drawn; a town's hall and houses (game.json sites) at 80 % (their walls, not eaves);
//    ferns, grass, flowers, bushes, reeds, pebbles, ground patches, hills, water models, the bridges and the
//    animals are walked through or over (no solid);
//  · cliffs: a 1 m cell where the land itself (world-field56.js height without the rivers' and the coast's carving)
//    rises more than CLIFF_SLOPE (40 degrees) over 5 m, the sea (below SEA m); rivers and lakes are forded as in v92 (the
//    server's route pays for the water);
//  · the cliffs', the sea's and the fords' cells as runs of 1 m cells (the server's route goes round cliffs and the
//    sea, over a cliff only where a town has no other way out, and pays for a ford), the ground's height every 2.5 m;
//    the server makes its lattice from the same table (world-route.mjs).
// Output: one table, written for the device (godot/project/data/world_march/world_solids.json) and the server
// (drenovar-server v6/world-solids.json).
//   node godot/tools/world-solids-1035.mjs <drenovar-server root>
// Node 22+. Read-only use of the server's height function; nothing is sent anywhere.
import fs from 'node:fs';
import {pathToFileURL} from 'node:url';
const server = process.argv[2];
const repo = new URL('../../', import.meta.url).pathname;
const field = await import(pathToFileURL(`${server}/DRENOVAR-Server-v92/dist/environment/world-field56.js`).href);
const game = JSON.parse(fs.readFileSync(`${repo}godot/project/assets/game.json`, 'utf8'));
const footprints = JSON.parse(fs.readFileSync(`${repo}godot/project/assets/environment/scenery-footprints.json`, 'utf8'));
// the slope over 5 m (SLOPE_SPAN both ways): the ground's 2.4 m ripple (world-field56.js fbm) is walked over
const X0 = -145, Z0 = -115, NX = 291, NZ = 231, GRID = 1, TRUNK = 0.24, CLIFF_SLOPE = Math.tan(40 * Math.PI / 180), SLOPE_SPAN = 2.5, SEA = -1;
const SOLID = new Set(['mossy_rocks', 'stone_pile', 'broken_rock', 'cluster_boulders', 'large_boulder', 'single_stone', 'tree_stump',
  'fallen_log', 'exposed_roots', 'wooden_fence', 'rock_massif', 'rock_spire', 'jagged_spires', 'rock_ridge', 'snow_peak', 'cliff_edge',
  'rock_cave', 'stone_ruins', 'ancient_columns', 'broken_wagon', 'abandoned_lookout', 'abandoned_cottage', 'timber_forest',
  'small_timber_patch', 'iron_deposit', 'stone_quarry', 'gold_deposit', 'dead_tree_large']);
// Build 1035, beasts visible in fights (task #13): a glade round every creature site of the world map (world62.mjs
// worldCreatureSites: its spot and both ends of its patrol), WORLD_GLADE_R metres round the patrol line: no tree, solid
// thing (the SOLID set) or bush there — the device leaves the same items out of the scenery it draws (landscape.gd
// build_world_scenery hook, src/beasts/beast_glades.gd world_covers), so the fight is in the open and no patrol leg
// walks through a trunk or a rock.
const {worldCreatureSites} = await import(pathToFileURL(`${server}/DRENOVAR-Server-v92/gameplay37/server/world62.mjs`).href);
const WORLD_GLADE_R = 8;
const GLADE_KINDS = [...SOLID, 'round_bush', 'berry_bush', 'dry_shrub'];
const glades = worldCreatureSites.map(s => {
  const [a, b] = Array.isArray(s.patrol) && s.patrol.length >= 2 ? s.patrol : [s.position, s.position];
  return [Math.round(a.x * 100) / 100, Math.round(a.z * 100) / 100, Math.round(b.x * 100) / 100, Math.round(b.z * 100) / 100, WORLD_GLADE_R];
});
const segGap = (x, z, g) => {
  const dx = g[2] - g[0], dz = g[3] - g[1], l = dx * dx + dz * dz, t = l > 0 ? Math.max(0, Math.min(1, ((x - g[0]) * dx + (z - g[1]) * dz) / l)) : 0;
  return Math.hypot(x - g[0] - dx * t, z - g[1] - dz * t);
};
const inGlade = (x, z) => glades.some(g => segGap(x, z, g) < g[4]);
const gladeKind = (id, spec) => !!spec.tree || GLADE_KINDS.includes(id);
let gladed = 0;
const r2 = v => Math.round(v * 100) / 100;
const discs = [], boxes = [];
const box = (x, z, rotation, scale, f, k = 1) => {
  // Godot Basis(UP, r): local x -> (cos r, -sin r), local z -> (sin r, cos r) on the ground
  const c = Math.cos(rotation), s = Math.sin(rotation);
  const cx = x + scale * (c * f[0] + s * f[1]), cz = z + scale * (-s * f[0] + c * f[1]);
  boxes.push([r2(cx), r2(cz), r2(f[2] * scale * k), r2(f[3] * scale * k), +c.toFixed(4), +(-s).toFixed(4)]);
};
for (const item of game.environment) {
  const id = String(item.id), spec = game.environmentModels[id] ?? {}, scale = Number(item.scale);
  if (gladeKind(id, spec) && inGlade(Number(item.x), Number(item.z))) { gladed++; continue; }
  if (spec.tree) { discs.push([r2(item.x), r2(item.z), r2(TRUNK * scale)]); continue; }
  if (!SOLID.has(id) || !footprints[id]) continue;
  box(Number(item.x), Number(item.z), Number(item.rotation), scale, footprints[id]);
}
for (const site of game.sites) for (const part of site.parts) {
  const f = footprints['site:' + part.key];
  if (f) box(Number(part.x), Number(part.z), Number(part.rotation), Number(part.scale), f, 0.8);
}
// the land without the rivers', the lake's and the coast's carving (world-field56.js height)
const land = (x, z) => {
  const n = field.fbm(x + 200, z + 200); let y = 3.7 + n * 7;
  const north = Math.exp(-Math.pow((z + 91 + Math.sin(x * .039) * 9) / 15, 2)), south = Math.exp(-Math.pow((z - 104 + Math.sin(x * .033) * 9) / 11, 2));
  y += (north * 24 + south * 18) * (0.3 + n * 1.05);
  y += Math.exp(-((x - 101) ** 2 / 270 + (z - 32) ** 2 / 2400)) * 15 * (.5 + n);
  return y;
};
// 1 m cells as runs [x from, x to, z] of each kind: cliffs (a mountain's side), the sea, fords (rivers and lakes)
const kinds = {cliffs: [], sea: [], water: []};
let cliffCells = 0;
for (let iz = 0; iz < NZ; iz++) {
  const runs = {};
  for (let ix = 0; ix <= NX; ix++) {
    let kind = null;
    if (ix < NX) {
      const x = X0 + ix * GRID, z = Z0 + iz * GRID, y = field.height(x, z);
      const slope = Math.hypot(land(x + SLOPE_SPAN, z) - land(x - SLOPE_SPAN, z), land(x, z + SLOPE_SPAN) - land(x, z - SLOPE_SPAN)) / (2 * SLOPE_SPAN);
      kind = y < SEA ? 'sea' : y < 2 ? 'water' : slope > CLIFF_SLOPE ? 'cliffs' : null;
      if (kind === 'cliffs') cliffCells++;
    }
    for (const k of Object.keys(kinds)) {
      if (kind === k) { if (!runs[k]) runs[k] = [ix, ix]; else runs[k][1] = ix; }
      else if (runs[k]) { kinds[k].push([X0 + runs[k][0] * GRID, X0 + runs[k][1] * GRID, Z0 + iz * GRID]); runs[k] = null; }
    }
  }
}
// the ground's height every HEIGHT_GRID m, in decimetres (the server's climb cost, as v92's: 0.4 a metre climbed)
const HEIGHT_GRID = 2.5, HX = Math.round((NX - 1) * GRID / HEIGHT_GRID) + 1, HZ = Math.round((NZ - 1) * GRID / HEIGHT_GRID) + 1;
const heights = Buffer.alloc(HX * HZ * 2);
for (let iz = 0; iz < HZ; iz++) for (let ix = 0; ix < HX; ix++) heights.writeInt16LE(Math.round(field.height(X0 + ix * HEIGHT_GRID, Z0 + iz * HEIGHT_GRID) * 10), (iz * HX + ix) * 2);
const note = 'godot/tools/world-solids-1035.mjs (build 1035 solids): the world map\'s solids, shared by the device and the server';
const table = JSON.stringify({version: 1, source: note, x0: X0, z0: Z0, nx: NX, nz: NZ, cliff_grid: GRID, discs, boxes, ...kinds,
  glades, glade_kinds: GLADE_KINDS,
  height_grid: HEIGHT_GRID, hx: HX, hz: HZ, heights: heights.toString('base64')});
fs.writeFileSync(`${repo}godot/project/data/world_march/world_solids.json`, table);
fs.writeFileSync(`${server}/v6/world-solids.json`, table);
console.log(JSON.stringify({glades: glades.length, gladed, discs: discs.length, boxes: boxes.length, cliff_runs: kinds.cliffs.length, cliff_cells: cliffCells, sea_runs: kinds.sea.length, water_runs: kinds.water.length}));
