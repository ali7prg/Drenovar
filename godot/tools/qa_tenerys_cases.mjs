// Offline authoritative combat fixtures. No account, network or persistent game DB.
import {DatabaseSync} from 'node:sqlite';
import {readFileSync,writeFileSync} from 'node:fs';
// Node 24. Use a temporary working directory and run once per map,
// passing 1035 or 1036, followed by the matching server checkout.
import {pathToFileURL} from 'node:url';
import {resolve} from 'node:path';
import {existsSync} from 'node:fs';
if (!['1035', '1036'].includes(process.argv[2]) || !process.argv[3]) throw new Error('Supply map version and server root');
const root = resolve(process.argv[3]);
const base = pathToFileURL(root).href;
if(existsSync(root+'/v6/gate-lairs.mjs') !== (process.argv[2] === '1036')) throw new Error('Server revision does not match requested map');
const {V6GameServer,project}=await import(base+'/v6/game.mjs');
const {P}=await import(base+'/v6/economy.mjs');
const {WORLD}=await import(base+'/v6/terrain.mjs');
const cities=JSON.parse(readFileSync(root+'/v6/tests/fixtures/navigation-1012.json')).cities;
const rows=[];
const group=(size,id=1)=>({['ENG-'+String(id).padStart(2,'0')]:size});
const mix=Object.assign({},...[1,2,3,4,6].map(i=>group(4,i)));
function replay(layout,hall,level,units,idx){
 const sql=new DatabaseSync(':memory:');let now=1794800000000;
 try{
 const g=new V6GameServer(sql,{clock:()=>now,worldEnabled:true,v6World:WORLD});
 const id=g.newSession().playerId,p=g.getPlayer(id);
 p.v6.buildings=cities[layout].buildings.map(b=>({...p.v6.buildings[0],id:b.id,type:P.buildings.find(m=>m.real_id===b.type.replace('ALT-07','ALT-10'))?.id,level:b.type==='ECO-05'?hall:b.level,plot:b.plotId,legacy_appearance:b.type.replace('ALT-07','ALT-10')}));
 p.v6.healthy={...units};g.putPlayer(project(p));
 const state=g.state(id),target=state.encounters.find(e=>e.level===level);
 g.command(id,'combat-fixture-01',{kind:'deploy',encounterId:target.id,units});
 const raw=()=>g.getPlayer(id).armies.at(-1);
 const seeded=g.getPlayer(id);seeded.armies.at(-1).seed=123456;g.putPlayer(seeded);
 g.state(id);
 now=raw().arrivesAt;const initial=g.state(id),a=raw(),events=structuredClone(a.battle.events);
 const e=initial.encounters.find(e=>e.level===level)
 const army=initial.armies.at(-1);
 army.presentation.events=events;
 const name='h'+hall+'b'+state.city.buildings.length+'l'+level+'u'+idx;
 rows.push({name,level,army,enc:e,city:state.city,targets:state.encounters});
 console.log(name,'home',target.home,'battle',e.position,'boat',army.usesFerry,'pounce',events.filter(e=>e.kind==='pounce').length,'events',events.length);
 }catch(e){console.log('FAILED',layout,hall,level,units,e.message)}finally{sql.close()}
}
for(const [layout,hall] of [[0,3],[2,5],[1,5]]){
 for(const [idx,units] of [['4',group(4)],['20',group(20)],['mix',mix]])replay(layout,hall,2,units,idx);
 if(hall===5&&layout===2)for(const level of [1,3])replay(layout,hall,level,mix,'mix');
}
if(rows.length!==11)throw new Error('Incomplete case set');
writeFileSync('river-'+process.argv[2]+'.json',JSON.stringify(rows))
