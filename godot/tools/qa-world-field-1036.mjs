// DRENOVAR_SERVER_ROOT=<server> node godot/tools/qa-world-field-1036.mjs <qa_world_field_1036 report.json>
import {readFileSync} from 'node:fs';
import path from 'node:path';
import {pathToFileURL} from 'node:url';

const root = process.env.DRENOVAR_SERVER_ROOT;
if (!root) throw Error('DRENOVAR_SERVER_ROOT is not set');
const {spotProblem} = await import(pathToFileURL(path.join(root, 'v6/field.mjs')));
const {height} = await import(pathToFileURL(path.join(root, 'DRENOVAR-Server-v92/dist/environment/world-field56.js')));
const {units, samples} = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const game = {worldEnabled: true}, player = {worldSlot62: 0};
let failures = 0, maxHeightError = 0;
for (const [x, z, y, reason] of samples) {
  const server = spotProblem(game, player, 'world', {x, z}, null, units)?.message ?? '';
  const delta = Math.abs(y - height(x, z));
  maxHeightError = Math.max(maxHeightError, delta);
  if (server !== reason || delta > 1e-6) {
    if (++failures <= 10) console.log({x, z, reason, server, delta});
  }
}
console.log('WORLD_FIELD_PARITY', {points: samples.length, maxHeightError, failures});
if (failures || !samples.length) process.exitCode = 1;
