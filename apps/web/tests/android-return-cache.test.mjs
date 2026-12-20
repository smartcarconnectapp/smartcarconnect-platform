import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';

const onlineReturn='/b09/android-return';
const origin='https://scc.example.test';
test('Android callback bypasses the PWA cache without changing regular shell or API handling', () => {
 const dir=mkdtempSync(join(tmpdir(),'scc-callback-'));
 try {
  mkdirSync(join(dir,'dist','b09'),{recursive:true});
  writeFileSync(join(dir,'dist','index.html'),'shell');
  writeFileSync(join(dir,'dist','b09','android-return'),'asset collision fixture');
  const build=spawnSync(process.execPath,[fileURLToPath(new URL('../scripts/pwa-build.mjs',import.meta.url))],{cwd:dir,encoding:'utf8'});
  assert.equal(build.status,0,build.stderr);
  const listeners={};
  runInNewContext(readFileSync(join(dir,'dist','sw.js'),'utf8'),{
   self:{location:{origin},addEventListener:(type,listener)=>{listeners[type]=listener;}},
   URL,caches:{open:async()=>({match:async()=>new Response('shell')})},Response,fetch:async()=>new Response('online shell')
  });
  const intercepted=(path,method,mode)=>{
   let intercepted=false;
   listeners.fetch({request:{url:origin+path,method,mode},respondWith:()=>{intercepted=true;}});
   return intercepted;
  };
  assert.equal(intercepted(onlineReturn,'GET','navigate'),false);
 assert.equal(intercepted(onlineReturn,'GET','cors'),false);
  assert.equal(intercepted('/','GET','navigate'),true);
  assert.equal(intercepted('/api/b09/durable-device/issue','POST','cors'),false);
  const { headers,rewrites }=JSON.parse(readFileSync(new URL('../vercel.json',import.meta.url),'utf8'));
  assert.equal(rewrites.find(r=>r.source===onlineReturn)?.destination,'/index.html');
  const routeHeaders=headers.find(r=>r.source===onlineReturn)?.headers;
  assert.equal(routeHeaders?.find(h=>h.key==='Cache-Control')?.value,'no-store');
  assert.equal(routeHeaders?.find(h=>h.key==='Referrer-Policy')?.value,'no-referrer');
 } finally {
  rmSync(dir,{recursive:true,force:true});
 }
});
