import {readdirSync,readFileSync,writeFileSync,mkdirSync} from 'node:fs';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
import {deflateSync} from 'node:zlib';
const dir='dist';
const revision=process.env.VERCEL_GIT_COMMIT_SHA;
if(revision&&/^[0-9a-f]{40}$/.test(revision)){
 const index=join(dir,'index.html');
 writeFileSync(index,readFileSync(index,'utf8').replace('</head>',`<meta name="scc-web-revision" content="${revision}"></head>`));
}
mkdirSync(join(dir,'icons'),{recursive:true});
function crc(b){let c=0xffffffff;for(const v of b){c^=v;for(let i=0;i<8;i++)c=(c>>>1)^((c&1)?0xedb88320:0);}return(c^0xffffffff)>>>0;}
function chunk(t,b){const name=Buffer.from(t),n=Buffer.alloc(4),c=Buffer.alloc(4);n.writeUInt32BE(b.length);c.writeUInt32BE(crc(Buffer.concat([name,b])));return Buffer.concat([n,name,b,c]);}
function icon(size,file){const h=Buffer.alloc(13);h.writeUInt32BE(size);h.writeUInt32BE(size,4);h[8]=8;h[9]=2;const rows=Buffer.alloc(size*(size*3+1));for(let y=0;y<size;y++)for(let x=0;x<size;x++){const a=x/size,b=y/size;const roof=b>.30&&b<.44&&a>.31+(0.44-b)*.3&&a<.69-(0.44-b)*.3;const body=a>.24&&a<.76&&b>=.44&&b<.65;const wheel=((a>.28&&a<.36)||(a>.64&&a<.72))&&b>=.65&&b<.72;const window=a>.35&&a<.65&&b>.35&&b<.43;const fg=(roof||body||wheel)&&!window;const i=y*(size*3+1)+1+x*3;rows[i]=fg?15:25;rows[i+1]=fg?23:195;rows[i+2]=fg?42:154;}writeFileSync(join(dir,'icons',file),Buffer.concat([Buffer.from([137,80,78,71,13,10,26,10]),chunk('IHDR',h),chunk('IDAT',deflateSync(rows)),chunk('IEND',Buffer.alloc(0))]));}
icon(192,'icon-192.png');icon(512,'icon-512.png');icon(512,'maskable-512.png');
function walk(path,prefix=''){return readdirSync(path,{withFileTypes:true}).flatMap(e=>e.isDirectory()?walk(join(path,e.name),prefix+e.name+'/'):[prefix+e.name]);}
// Only current build shell assets are cached; private captures use authenticated no-store API.
const files=walk(dir).filter(p=>p!=='sw.js'&&!p.startsWith('route-watch-push/')&&!p.startsWith('renewal-push/')&&!p.startsWith('ocr/')).sort();const hash=createHash('sha256');hash.update('scc-shell-v5-online-navigation');for(const p of files){hash.update(p);hash.update(readFileSync(join(dir,p)));}const cache='scc-shell-'+hash.digest('hex').slice(0,16);
const urls=files.map(p=>'/'+p);
writeFileSync(join(dir,'sw.js'),`const CACHE=${JSON.stringify(cache)}, ASSETS=${JSON.stringify(urls)};
self.addEventListener('install',e=>e.waitUntil(caches.open(CACHE).then(c=>c.addAll(ASSETS.map(url=>new Request(new URL(url,self.location.origin),{cache:'reload'})))).then(()=>self.skipWaiting())));
self.addEventListener('message',e=>{if(e.data?.type==='ACTIVATE_UPDATE')self.skipWaiting();});
// No incoming payload is trusted or displayed. /admin rechecks identity.
self.addEventListener('push',e=>e.waitUntil(self.registration.showNotification('SmartCarConnect',{body:'มีงานรอตรวจสอบ เปิดระบบเพื่อดูรายละเอียด',tag:'scc-commerce',icon:'/icons/icon-192.png'})));
self.addEventListener('notificationclick',e=>{e.notification.close();e.waitUntil((async()=>{const target=new URL('/admin',self.location.origin).href;const windows=await self.clients.matchAll({type:'window',includeUncontrolled:true});const existing=windows.find(c=>c.url===target);if(existing)return existing.focus();return self.clients.openWindow(target);})());});
self.addEventListener('activate',e=>e.waitUntil((async()=>{
 // Keep one previous version for lazy chunks in already-open tabs. Do not touch other storage.
 const previous=(await caches.keys()).filter(k=>k.startsWith('scc-shell-')&&k!==CACHE);
 await Promise.all(previous.slice(0,-1).map(k=>caches.delete(k)));
 await self.clients.claim();
})()));
// Fetch a fresh public shell when online; only use the matching precached shell offline.
// Never cache runtime responses, OAuth callbacks, or private API data.
self.addEventListener('fetch',e=>{
 const u=new URL(e.request.url);
 // POST share target: no shared payload sent to backend, stored in cache, or placed in a query string.
 if(e.request.method==='POST'&&u.origin===self.location.origin&&u.pathname==='/share-product'&&e.request.mode==='navigate'){
  e.respondWith((async()=>{
   const dest=new URL('/',self.location.origin);
   try{
    const form=await e.request.formData();
    const values=['url','text','title'].map(k=>form.get(k)).filter(v=>typeof v==='string'&&v.length<=8000);
    const allowed=new Set(['shopee.co.th','www.shopee.co.th','s.shopee.co.th','th.shp.ee','lazada.co.th','www.lazada.co.th','s.lazada.co.th']);
    const candidates=new Set();
    for(const v of values){
     for(const raw of v.split(/\\s+/)){
      if(!raw.startsWith('https://')||raw.length>2000||raw.includes(String.fromCharCode(92)))continue;
      try{const link=new URL(raw);if(link.protocol==='https:'&&allowed.has(link.host)&&!link.username&&!link.password&&link.pathname!=='/')candidates.add(raw);}catch{}
     }
    }
    dest.hash=candidates.size===1?'scc-share='+encodeURIComponent([...candidates][0]):'scc-share-error=1';
   }catch{dest.hash='scc-share-error=1';}
   return Response.redirect(dest.href,303);
  })());return;
 }
 if(e.request.method!=='GET'||u.origin!==self.location.origin||u.pathname.startsWith('/api/'))return;
 // Legacy Android return goes directly to the current online shell, even if an asset shares its name.
 if(u.pathname==='/b09/android-return')return;
 if(e.request.mode==='navigate'){
  if(!['/','/index.html','/admin','/admin/'].includes(u.pathname))return;
  // Let the browser complete the provider exchange without a service worker fallback.
  if(['code','state','error','error_code','error_description'].some(key=>u.searchParams.has(key)))return;
  e.respondWith(fetch(e.request,{cache:'no-store'}).catch(async()=>{
   const cached=await (await caches.open(CACHE)).match(new URL('/index.html',self.location.origin).href);
   return cached||Response.error();
  }));
  return;
 }
 // HTML is never served cache-first. Only versioned chunks can use the previous cache.
 const key=u.pathname;
 if(key==='/index.html')return;
 const versioned=/^\\/assets\\/[^/]+-[A-Za-z0-9_-]{8,}\\.(?:js|css)$/.test(key);
 if(!ASSETS.includes(key)&&!versioned)return;
 e.respondWith((async()=>{
  const url=new URL(key,self.location.origin).href;
  if(ASSETS.includes(key)){
   const current=await (await caches.open(CACHE)).match(url);
   if(current)return current;
  }
  if(versioned){
   const previous=(await caches.keys()).filter(k=>k.startsWith('scc-shell-')&&k!==CACHE).at(-1);
   const prior=previous&&await (await caches.open(previous)).match(url);
   if(prior)return prior;
  }
  return fetch(e.request);
 })());
});
`);
