import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtempSync,mkdirSync,readFileSync,writeFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {runInNewContext} from 'node:vm';
import {test} from 'node:test';

const origin='https://smartcarconnect.example';
const oldShell='scc-shell-prior';
const oldChunk='/assets/Garage-oldBuild1.js';
const freshChunk='/assets/Garage-newBuild2.js';

test('online navigation uses the current release, without caching auth or discarding old open tabs',async()=>{
 const dir=mkdtempSync(join(tmpdir(),'scc-release-nav-'));
 try{
  mkdirSync(join(dir,'dist','assets'),{recursive:true});
  writeFileSync(join(dir,'dist','index.html'),'<html><head></head><body>fresh</body></html>');
  writeFileSync(join(dir,'dist',freshChunk),'fresh chunk');
  const revision='a'.repeat(40);
  execFileSync(process.execPath,[fileURLToPath(new URL('../scripts/pwa-build.mjs',import.meta.url))],{cwd:dir,env:{...process.env,VERCEL_GIT_COMMIT_SHA:revision}});
  const html=readFileSync(join(dir,'dist','index.html'),'utf8');
  assert.ok(html.includes('content="'+revision+'"'));
  const worker=readFileSync(join(dir,'dist','sw.js'),'utf8');
  const cache=worker.match(/const CACHE="([^"]+)"/)[1];
  const listeners={};const entries=new Map([
   ['other-app',new Map()],
   ['scc-shell-obsolete',new Map()],
   [oldShell,new Map([[origin+oldChunk,'old lazy chunk']])],
   [cache,new Map([[origin+'/index.html','offline shell'],[origin+freshChunk,'fresh cached chunk']])]
  ]);
  let ready=false,skip=0,claim=0,network=0,offline=false,serverStatus=200;
  runInNewContext(worker,{
   URL,Request,Response,
   self:{location:{origin},clients:{claim:async()=>{claim++;}},skipWaiting:async()=>{assert.ok(ready);skip++;},addEventListener:(name,cb)=>{listeners[name]=cb;}},
   caches:{open:async key=>({
    addAll:async requests=>{assert.ok(requests.every(r=>r.cache==='reload'));ready=true;},
    match:async url=>{const body=entries.get(key)?.get(url);return body&&new Response(body);}
   }),keys:async()=>Array.from(entries.keys()),delete:async key=>entries.delete(key)},
   fetch:async(req,options)=>{network++;if(req.mode==='navigate')assert.equal(options.cache,'no-store');if(offline)throw new Error('offline');return new Response('online shell',{status:serverStatus});}
  });
  function intercept(path,mode='navigate',method='GET'){
   let res;
   listeners.fetch({request:{url:new URL(path,origin).href,mode,method},respondWith:p=>{res=p;}});
   return res;
  }
  async function lifecycle(name){let pending;listeners[name]({waitUntil:p=>{pending=p;}});await pending;}
  await lifecycle('install');
  await lifecycle('activate');
  assert.equal(skip,1);assert.equal(claim,1);
  assert.deepEqual(Array.from(entries.keys()),['other-app',oldShell,cache]);
  for(const path of ['/','/admin','/index.html','/?ref=home'])assert.equal(await (await intercept(path)).text(),'online shell');
  for(const path of ['/?code=provider-return','/?error=denied','/api/identity/config','/b09/android-return'])assert.equal(intercept(path),undefined);
  assert.equal(intercept('https://other.example/'),undefined);
  assert.equal(intercept('/api/b01/android/ingest','cors','POST'),undefined);
  assert.equal(network,4);
  assert.equal(await (await intercept(freshChunk,'cors')).text(),'fresh cached chunk');
  assert.equal(await (await intercept(oldChunk,'cors')).text(),'old lazy chunk');
  serverStatus=503;assert.equal((await intercept('/')).status,503);
  offline=true;assert.equal(await (await intercept('/')).text(),'offline shell');
  assert.equal(intercept('/?code=offline-provider-return'),undefined);
 }finally{rmSync(dir,{recursive:true,force:true});}
});
