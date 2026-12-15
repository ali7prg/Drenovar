// Reproduce the independent profile references. Each argument is a local,
// trusted drenovar-server checkout. No requests and no player data.
// node qa_map_profile.mjs /path/to/730719ec /path/to/f0318256
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';

const read = file => JSON.parse(readFileSync(file, 'utf8'));
const digest = rows => createHash('sha256').update(rows.sort().join('\n')).digest('hex');
const fixed = value => Math.round(value * 10000);
const position = (id, x, z) => [id, fixed(Math.fround(x)), fixed(Math.fround(z))].join(' ');
const test = readFileSync(new URL('qa_map_profile.gd', import.meta.url), 'utf8');
assert.equal(process.argv.length, 4, 'expected legacy and current server roots');
for (const [i, directory] of process.argv.slice(2).entries()) {
  const build = String(1035 + i);
  const city = name => import(pathToFileURL(resolve(directory, 'DRENOVAR-Server-v92/dist/city', name)).href);
  const land = await city('landform.js');
  const trees = (await city('woodland.js')).forestLayout([], true);
  const remap = i ? read(resolve(directory, 'v6/field-forest.json')).remap : {};
  const {samples} = read(resolve(directory, 'v6/forest/server/data/world-atlas.v2.json')).river;
  const fixture = read(new URL(i ? '../project/tests/river_1035/server_river.json' : 'map-1035-compat.json', import.meta.url));
  assert.equal(land.WATER_LEVEL, fixture.waterLevel ?? fixture.level);
  assert.equal(samples.length, 113);
  assert.equal(fixture.ground.length, 2079);
  for (const [x, z, expected] of fixture.ground) {
    const y = land.surfaceHeight(x, z);
    assert.ok(Math.abs(y - expected) <= 0.00001, build + ' ground ' + x + ',' + z);
    assert.equal(y < land.WATER_LEVEL, expected < land.WATER_LEVEL);
  }
  const hashes = {
    plantable: digest(fixture.ground.map(([x,z], k) => land.plantable(x, z) ? String(k) : '-')),
    atlas: digest(samples.map(t => [t.z, t.center, t.width, t.wetWest, t.wetEast].map(fixed).join(' '))),
    raw: digest(trees.map(t => position(t.id, t.x, t.z))),
    drawn: digest(trees.map(t => position(t.id, ...(remap[t.id] ?? [t.x, t.z])))),
  };
  console.log(build, {points: fixture.ground.length, trees: trees.length, ...hashes});
  const entries = test.split('"' + build + '": {')[1].split('}')[0];
  for (const [key, value] of Object.entries(hashes)) {
    assert.ok(entries.includes('"' + key + '": "' + value + '"'), build + ' ' + key);
  }
}
