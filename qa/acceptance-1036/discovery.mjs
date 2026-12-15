// Verify the endpoint already configured for the client's staging tests.
// This cannot sign in, create a player, or submit a game command.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const {server}=JSON.parse(readFileSync('qa/windows-1033/pc8.json','utf8'));
assert.equal(server,'https://drenovar-game-test.ali069587.workers.dev');
async function request(path,build) {
 const headers={'x-drenovar-economy':'DRENOVAR-V6-C1.0','x-drenovar-client':'godot',
   'cache-control':'no-cache'};
 if(build)headers['x-drenovar-client-build']=build;
 const start=performance.now();
 const r=await fetch(server+path,{method:'GET',headers,credentials:'omit',redirect:'error',signal:AbortSignal.timeout(15000)});
 const bytes=await r.arrayBuffer();
 console.log('STAGING_RESPONSE',JSON.stringify({utc:new Date().toISOString(),path,build,status:r.status,
   bytes:bytes.byteLength,elapsed_ms:Math.round(performance.now()-start)}));
 let data;
 try{data=JSON.parse(new TextDecoder().decode(bytes))}catch{data=null}
 return {data,status:r.status,required:r.headers.get('x-drenovar-required-map-build'),bytes:bytes.byteLength};
}
const h=await request('/__health');
assert.equal(h.status,200);
assert.ok(h.data?.service==='drenovar' && h.data.requiredMapBuild==='1036' && h.data.fieldRecallOnly===true);
assert.ok(/^[a-f0-9]{40}$/.test(h.data.deployCommit));
console.log('STAGING_SOURCE',h.data.deployCommit);
for(const path of ['/api/auth/info','/api/v6/version']){
 const r=await request(path);
 assert.equal(r.status,200);
 assert.equal(r.required,'1036');
 assert.ok(r.data?.open===true && r.data.owner_login===false && r.data.accounts?.guest===true);
}
for(const build of [null,'1034','1035','1036.2','1036']){
 const r=await request('/api/native/game/state',build);
 if(build!=='1036'){
  assert.equal(r.status,426);
  assert.ok(r.data?.code==='CLIENT_UPDATE_REQUIRED' && r.data.required_map_build==='1036');
 }else{
  assert.equal(r.status,401);
  assert.ok(!r.data?.playerId && !r.data?.city);
 }
}
console.log('STAGING_API_OK count=8');
// The root has no web client. Only fetch it when investigating that response.
if(process.argv.includes('--web-root')){
 const web=await request('/');
console.log('WEB_ONLY',JSON.stringify({status:web.status,bytes:web.bytes,
 webClientAbsent:web.status===503 && /Веб-клиент/.test(web.data?.error ?? '')}));
}
