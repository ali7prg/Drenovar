// Two /api/state answers of one synthetic settlement of 25 buildings (V6 plots v1-0..v1-24, every type
// B01..B25 once, the market B05 at level I), before and after the market reaches level II.
// Server code of a drenovar-server checkout (DRENOVAR_SERVER_ROOT), in memory; QA fixture only.
import {writeFileSync} from 'node:fs';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
const source = process.env.DRENOVAR_SERVER_ROOT;
const {V6ForestRealm} = await import(pathToFileURL(resolve(source, 'v6/tests/helpers/v6-forest-realm.mjs')));
const realm = await new V6ForestRealm().start();
const client = realm.client();
const made = await client.session();
if (made.status !== 201) throw Error('session ' + made.status);
const levels = {B01: 5, B02: 3, B03: 3, B04: 2, B05: 1, B06: 3, B07: 2, B08: 2, B09: 3, B10: 2, B11: 3, B12: 2, B13: 2, B14: 2,
  B15: 2, B16: 2, B17: 1, B18: 2, B19: 2, B20: 2, B21: 1, B22: 1, B23: 1, B25: 1};
const types = Object.keys(levels);
await realm.edit(client.player, p => {
  const template = p.v6.buildings[0];
  p.v6.buildings = types.map((type, i) => ({...template, id: 'building-v1-' + i, type, level: levels[type] ?? 1, plot: 'v1-' + i,
    legacy_appearance: type === 'B01' ? 'ECO-05' : template.legacy_appearance, paid_ledger: []}));
  for (const b of p.v6.buildings) if (b.type !== 'B01') delete b.legacy_appearance;
});
const before = await client.state();
await realm.edit(client.player, p => { p.v6.buildings.find(b => b.type === 'B05').level = 2; });
const after = await client.state();
// Every other building one level up, each on its own (from the state before the market's upgrade).
await realm.edit(client.player, p => { p.v6.buildings.find(b => b.type === 'B05').level = 1; });
const sweep = [];
// Buildings go up to level V in the game (VI and higher are still in development): only upgrades within I–V.
for (const type of types.filter(t => levels[t] < 5)) {
  let ok = true;
  await realm.edit(client.player, p => { p.v6.buildings.find(b => b.type === type).level += 1; });
  try { sweep.push({type, state: await client.state()}); } catch (e) { ok = false; console.log('skip', type, String(e).slice(0, 80)); }
  await realm.edit(client.player, p => { p.v6.buildings.find(b => b.type === type).level -= 1; });
}
const out = process.argv[2];
writeFileSync(out, JSON.stringify({before, after, sweep}));
console.log('sweep', sweep.length);
console.log('buildings', before.city.buildings.length, before.city.buildings.map(b => b.conceptType + ':' + b.type + '@' + b.plotId + ':' + b.level).join(' '));
console.log('market after', after.city.buildings.find(b => b.conceptType === 'B05'));
