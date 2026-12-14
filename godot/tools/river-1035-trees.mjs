// Build 1035 «широкая река»: the targeted tree pass. The owner's approved groves are NOT re-planned; only the
// trees and understory that the wider river puts in the water or on its bank strip are touched:
//  * owner_forest_plan.json resourceRemap / innerRemap: an entry whose drawn spot is now wet and whose server
//    tree still stands (the server's plantable woods) moves — an inner tree to its own server spot, an outer
//    tree to its spare slot when that is dry, else to the nearest free dry spot (clear of the bank strip,
//    trails, glades, landmarks and other trees); the entry of a tree the river took away (the server's woods
//    no longer hold it: not plantable) is removed, wherever its drawn spot was;
//  * forest_layout_v2.json understory / innerUnderstory / trailDressing: items in the water or on the bank
//    strip are removed;
//  * owner_meadow_ids.json is not touched (a meadow tree now in the water stays in the list, harmlessly).
// The files are edited as text: every other byte stays the same. Running it again changes nothing.
//   DRENOVAR_SERVER_ROOT=<drenovar-server checkout> node godot/tools/river-1035-trees.mjs [--dry]
// Read-only use of the private server's landform.js and woodland.js (no server code is copied).
import {readFileSync, writeFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import path from 'node:path';

const root = process.env.DRENOVAR_SERVER_ROOT;
if (!root) { console.error('DRENOVAR_SERVER_ROOT is not set'); process.exit(2); }
const dry = process.argv.includes('--dry');
const v92 = path.join(root, 'DRENOVAR-Server-v92');
const L = await import(pathToFileURL(path.join(v92, 'dist/city/landform.js')).href);
const {forestLayout, findTree} = await import(pathToFileURL(path.join(v92, 'dist/city/woodland.js')).href);
if (!L.riverReach) { console.error('the server landform has no river-1035 (riverReach)'); process.exit(2); }
const here = path.dirname(new URL(import.meta.url).pathname);
const project = path.join(here, '../project');
const PLAN = path.join(project, 'data/trees/owner_forest_plan.json');
const LAYOUT = path.join(project, 'data/forest_rescue/world/forest_layout_v2.json');
const ATLAS = path.join(project, 'data/forest_rescue/world/world-atlas.json');

const TREE_BANK = 3.0;        // m (x) beyond the bank line: a trunk closer than this is in the water or on the strip
const PROP_BANK = 1.5;        // understory
const NEW_SLOT_BANK = 6.0;    // a moved tree stands at least this far from the bank line
const alive = new Set(forestLayout([], true).map(t => t.id));
// only the far side of the widened reach changed (the town side and the rest of the river are v92)
const widened = (x, z) => L.riverReach(z) > 0 && x > L.riverCenter(z) - L.riverReach(z) / 2;
const wet = (x, z, margin) => widened(x, z) && L.riverDistance(x, z) < margin;

const atlas = JSON.parse(readFileSync(ATLAS, 'utf8'));
const trailPoints = atlas.routes.flatMap(r => r.samples.map(s => [s.x, s.z]));
const clearings = [...atlas.sites.map(s => [s.center.x, s.center.z, (s.clearingRadius ?? 7) + 2.5]),
  ...atlas.landmarks.map(l => [l.center.x, l.center.z, (l.id === 'lf_boss_arena' ? 17 : (l.clearingRadius ?? 2)) + 2.5])];

let planText = readFileSync(PLAN, 'utf8');
let layoutText = readFileSync(LAYOUT, 'utf8');
const plan = JSON.parse(planText);
const layout = JSON.parse(layoutText);
const occupied = [...plan.trees.map(t => [t[0], t[1]]),
  ...Object.values(plan.resourceRemap).map(e => [e[0], e[1]]), ...Object.values(plan.innerRemap).map(e => [e[0], e[1]])];

function freeSpot(x, z) {
  // clear of both banks (the town bank too) and on ground well above the water
  if (L.riverDistance(x, z) < NEW_SLOT_BANK || !L.plantable(x, z) || L.surfaceHeight(x, z) < 0.3) return false;
  if (Math.max(Math.abs(x), Math.abs(z)) < 58 || Math.max(Math.abs(x), Math.abs(z)) > 132) return false;
  if (trailPoints.some(([px, pz]) => Math.abs(px - x) < 4.6 && Math.abs(pz - z) < 4.6 && Math.hypot(px - x, pz - z) < 4.6)) return false;
  if (clearings.some(([cx, cz, r]) => Math.hypot(cx - x, cz - z) < r)) return false;
  return occupied.every(([ox, oz]) => Math.hypot(ox - x, oz - z) >= 3.0);
}
function nearestFree(x, z) {
  for (let r = 1; r <= 30; r += 1) for (let k = 0; k < 32; k++) {
    const a = (k / 32) * 2 * Math.PI, qx = x + Math.cos(a) * r, qz = z + Math.sin(a) * r;
    if (freeSpot(qx, qz)) return [Math.round(qx * 100) / 100, Math.round(qz * 100) / 100];
  }
  return null;
}
const num = v => String(Math.round(v * 100) / 100);
function replaceEntry(text, section, id, values) {
  const start = text.indexOf(`"${section}":{`);
  const key = `"${id}":[`, at = text.indexOf(key, start);
  if (start < 0 || at < 0) throw Error(`${section} ${id} not found`);
  const end = text.indexOf(']', at);
  return text.slice(0, at + key.length) + values + text.slice(end);
}

const report = {inner: {wet: 0, moved: 0, gone: 0}, outer: {wet: 0, moved: 0, spare: 0, gone: 0}, understory: {}, moves: []};
for (const [id, e] of Object.entries(plan.innerRemap)) {
  if (!wet(e[0], e[1], TREE_BANK)) continue;
  report.inner.wet++;
  if (!alive.has(id)) { report.inner.gone++; continue; }
  const t = findTree(id);
  const values = [num(t.x), num(t.z), '3', ...e.slice(3).map(String)].join(',');
  planText = replaceEntry(planText, 'innerRemap', id, values);
  report.inner.moved++;
  report.moves.push({id, from: [e[0], e[1]], to: [t.x, t.z], how: 'server spot'});
}
for (const [id, e] of Object.entries(plan.resourceRemap)) {
  if (!wet(e[0], e[1], TREE_BANK)) continue;
  report.outer.wet++;
  if (!alive.has(id)) { report.outer.gone++; continue; }
  let to = null, how = '';
  if (e.length >= 8 && freeSpot(e[6], e[7])) { to = [e[6], e[7]]; how = 'spare slot'; report.outer.spare++; }
  else { to = nearestFree(e[0], e[1]); how = 'nearest free spot'; }
  if (!to) throw Error('no free spot for ' + id);
  occupied.push(to);
  const values = [num(to[0]), num(to[1]), ...e.slice(2, 6).map(String)].join(',');
  planText = replaceEntry(planText, 'resourceRemap', id, values);
  report.outer.moved++;
  report.moves.push({id, from: [e[0], e[1]], to, how});
}
// the items of a top-level array section as text spans (Godot writes 211.0 or 211: match by value)
function spans(text, section) {
  const head = `"${section}":[`, start = text.indexOf(head);
  if (start < 0) return [];
  const out = [];
  let i = start + head.length;
  while (text[i] === '[') {
    const end = text.indexOf(']', i);
    out.push({start: i, end: end + 1, values: JSON.parse(text.slice(i, end + 1))});
    i = end + 1;
    if (text[i] === ',') i++;
  }
  return out;
}
for (const section of ['understory', 'innerUnderstory', 'trailDressing']) {
  const drop = spans(layoutText, section).filter(it => wet(it.values[0], it.values[1], PROP_BANK));
  report.understory[section] = drop.length;
  for (const it of drop.reverse()) {
    // the item and one comma next to it
    if (layoutText[it.end] === ',') layoutText = layoutText.slice(0, it.start) + layoutText.slice(it.end + 1);
    else if (layoutText[it.start - 1] === ',') layoutText = layoutText.slice(0, it.start - 1) + layoutText.slice(it.end);
    else layoutText = layoutText.slice(0, it.start) + layoutText.slice(it.end);
  }
}
// remap entries of trees the river took away (the server no longer has them: not plantable) are removed,
// so the plan's tables cover exactly the server's woods, as the client's data.woods does
function removeEntry(text, section, id) {
  const start = text.indexOf(`"${section}":{`);
  const key = `"${id}":[`, at = text.indexOf(key, start);
  if (start < 0 || at < 0) throw Error(`${section} ${id} not found`);
  const end = text.indexOf(']', at) + 1;
  if (text[end] === ',') return text.slice(0, at) + text.slice(end + 1);
  if (text[at - 1] === ',') return text.slice(0, at - 1) + text.slice(end);
  return text.slice(0, at) + text.slice(end);
}
report.removed = {resourceRemap: 0, innerRemap: 0};
for (const section of ['resourceRemap', 'innerRemap'])
  for (const id of Object.keys(plan[section])) {
    if (alive.has(id)) continue;
    planText = removeEntry(planText, section, id);
    report.removed[section]++;
  }
// the edited files still parse and hold exactly the expected changes
const plan2 = JSON.parse(planText), layout2 = JSON.parse(layoutText);
for (const section of ['understory', 'innerUnderstory', 'trailDressing'])
  if ((layout2[section] ?? []).length !== (layout[section] ?? []).length - report.understory[section]) throw Error('understory count ' + section);
if (Object.keys(plan2.resourceRemap).length !== Object.keys(plan.resourceRemap).length - report.removed.resourceRemap) throw Error('resourceRemap size');
if (Object.keys(plan2.innerRemap).length !== Object.keys(plan.innerRemap).length - report.removed.innerRemap) throw Error('innerRemap size');
if (!dry) { writeFileSync(PLAN, planText); writeFileSync(LAYOUT, layoutText); }
console.log(JSON.stringify(report, null, 1));
