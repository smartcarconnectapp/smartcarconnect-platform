import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createServer} from 'node:http';
import {readFileSync} from 'node:fs';
import {chromium} from '@playwright/test';
const config=JSON.parse(readFileSync(new URL('../vercel.json',import.meta.url),'utf8'));
const expected={'x-content-type-options':'nosniff','x-frame-options':'DENY','referrer-policy':'no-referrer'};
function headersFor(path){
 const result={};
 for(const rule of config.headers)if(rule.source==='/(.*)'||rule.source===path)
  for(const h of rule.headers)result[h.key.toLowerCase()]=h.value;
 return result;
}
test('global security and specialized route rules preserved',()=>{
 assert.equal(config.headers.filter(x=>x.source==='/(.*)').length,1);
 for(const path of ['/','/admin','/admin/','/index.html','/assets/test.js','/api/health/live','/sw.js','/manifest.webmanifest','/gps/phone.html','/b09/android-return','/route-watch-push/sw.js'])
  for(const [key,value] of Object.entries(expected))assert.equal(headersFor(path)[key],value,path+' '+key);
 for(const path of ['/','/admin','/admin/','/index.html','/gps/phone.html','/b09/android-return','/route-watch-push/sw.js'])assert.equal(headersFor(path)['cache-control'],'no-store');
 assert.equal(headersFor('/sw.js')['cache-control'],'no-cache, no-store, must-revalidate');
 assert.equal(headersFor('/sw.js')['service-worker-allowed'],'/');
 assert.equal(headersFor('/manifest.webmanifest')['cache-control'],'no-cache');
 assert.deepEqual(config.rewrites,[{source:'/b09/android-return',destination:'/index.html'},{source:'/api/:path*',destination:'https://smartcarconnect-platform.onrender.com/api/:path*'},{source:'/admin',destination:'/index.html'}]);
});
async function listen(handler){
 const server=createServer(handler);
 await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve);});
 return {server,url:'http://127.0.0.1:'+server.address().port};
}
test('browser enforces frame denial, nosniff and referrer rules in synthetic loopback response',async()=>{
 const refs=new Map();
 const b=await listen((req,res)=>{
  const path=new URL(req.url,'http://fixture').pathname;
  if(path==='/frame-test'){
   res.writeHead(200,{'Content-Type':'text/html'});
   return res.end('<iframe src="'+a.url+'/"></iframe>');
  }
  refs.set(path,req.headers.referer??'');
  res.writeHead(200,{'Content-Type':'image/gif'});
  res.end(Buffer.from('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==','base64'));
 });
 const a=await listen((req,res)=>{
  const path=new URL(req.url,'http://fixture').pathname;const headers=headersFor(path);
  if(path==='/wrong-mime.js'){
   res.writeHead(200,{...headers,'Content-Type':'text/plain'});return res.end('window.wrongMimeRan=true');
  }
  res.writeHead(200,{...headers,'Content-Type':'text/html; charset=utf-8'});
  res.end('<div id="app">SmartCarConnect fixture</div><script src="/wrong-mime.js"></script><img src="'+b.url+'/normal.gif"><img referrerpolicy="origin" src="'+b.url+'/map.gif">');
 });
 let browser;
 try{
  browser=await chromium.launch();
  const page=await browser.newPage();
  const response=await page.goto(a.url+'/?fixture=not-a-real-token');
  assert.equal(await page.locator('#app').textContent(),'SmartCarConnect fixture');
  for(const [key,value] of Object.entries(expected))assert.equal(response.headers()[key],value);
  assert.equal(await page.evaluate(()=>window.wrongMimeRan),undefined);
  assert.equal(refs.get('/normal.gif'),'');
  assert.equal(refs.get('/map.gif'),a.url+'/','Explicit per-image origin policy remains compatible');
  const blocked=page.waitForEvent('console',{predicate:m=>/X-Frame-Options|refused to display/i.test(m.text()),timeout:5000});
  await page.goto(b.url+'/frame-test');
  await blocked;
  assert.equal(await page.frameLocator('iframe').locator('#app').count(),0);
 }finally{
  await browser?.close();
  await Promise.all([a.server,b.server].map(server=>new Promise(resolve=>server.close(resolve))));
 }
});
