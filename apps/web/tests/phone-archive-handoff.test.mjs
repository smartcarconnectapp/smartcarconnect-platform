import {test} from 'node:test';
import assert from 'node:assert/strict';
import {chromium} from 'playwright';
import {build} from 'esbuild';
import {randomUUID} from 'node:crypto';
test('Android archive handoff stays recoverable without minting a second ticket',async()=>{
 const ui=(await build({stdin:{contents:`
 import React from 'react';import {createRoot} from 'react-dom/client';
 import {PhoneStatusEntry} from './src/phone-status-entry';
 import {EdgeRoundHistory} from './src/edge-round-history';
 const root=createRoot(document.querySelector('#app'));
 window.update=(scope,history)=>root.render(history?<EdgeRoundHistory token="fixture" scope={scope} onFallback={()=>{}}/>:<PhoneStatusEntry token="fixture" scope={scope}/>);
 `,resolveDir:process.cwd(),loader:'tsx'},jsx:'automatic',loader:{'.png':'dataurl','.css':'empty'},bundle:true,write:false,define:{'import.meta.env':'{}','process.env.NODE_ENV':'"production"'}})).outputFiles[0].text;
 const browser=await chromium.launch({headless:true});
 try{
  const page=await browser.newPage({viewport:{width:390,height:844},isMobile:true,userAgent:'Mozilla/5.0 (Linux; Android 10) Chrome/126.0 Mobile'});
  page.setDefaultTimeout(4000);
  const s={kind:'PERSONAL',vehicleId:randomUUID(),periodId:randomUUID(),scopeId:randomUUID()},requestId=randomUUID();
  let attempts=0,invalid=false,denied=false;
  await page.route('**/*',async route=>{
   const request=route.request(),path=new URL(request.url()).pathname;
   if(path==='/')return route.fulfill({contentType:'text/html',body:'<meta name="viewport" content="width=device-width"><main id="app"></main>'});
   if(path==='/api/vehicles/owner-position-history-edge-page')return route.fulfill({json:{status:'ready',scope:s,roundKey:null,snapshotAt:new Date().toISOString(),rounds:[],points:[],nextAfter:null,hasMore:false}});
   if(path!=='/api/vehicles/owner-edge-archive-issue')return route.abort();
   attempts++;
   if(denied)return route.fulfill({status:403,json:{status:'denied'}});
   assert.equal(request.method(),'POST');
   assert.deepEqual(request.postDataJSON(),{...s,deviceId:null});
   return route.fulfill({json:{status:'ready',requestId:invalid?requestId+';end':requestId}});
  });
  await page.goto('https://fixture.invalid/');
  await page.clock.install();
  await page.addScriptTag({content:ui});
  await page.evaluate(()=>Object.defineProperty(navigator,'userActivation',{configurable:true,value:{isActive:false}}));
  for(const history of [true,false]){
   const old=attempts;
   await page.evaluate(([v,h])=>window.update(v,h),[s,history]);
   const trigger=page.getByRole('button',{name:history?'ประวัติบนโทรศัพท์':'ตรวจสถานะบนโทรศัพท์',exact:true});
   await trigger.click();
   const link=page.getByRole('link',{name:'เปิดประวัติในแอป SmartCarConnect'});
   await link.waitFor();
   assert.equal(await link.getAttribute('href'),'intent://smartcarconnect.vercel.app/gps/phone.html?historyRequest='+requestId+'#Intent;scheme=https;package=app.smartcarconnect.releasebridge;end');
   await link.evaluate(a=>a.addEventListener('click',e=>e.preventDefault(),{once:true}));
   await link.click();
   assert.equal(attempts,old+1);
   assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
   if(history)await page.clock.fastForward(51000);
   else await page.evaluate(()=>window.dispatchEvent(new Event('pagehide')));
   await trigger.waitFor();
   assert.equal(await link.count(),0);
  }
  invalid=true;await page.getByRole('button',{name:'ตรวจสถานะบนโทรศัพท์'}).click();
  await page.getByText('ยังเปิดประวัติไม่ได้',{exact:false}).waitFor();
  assert.equal(await page.locator('a[href^="intent:"]').count(),0);
  denied=true;
  await page.getByRole('button',{name:'ตรวจสถานะบนโทรศัพท์'}).click();
  await page.getByText('ยืนยันสิทธิ์ไม่สำเร็จ',{exact:false}).waitFor();
  assert.equal(await page.locator('a[href^="intent:"]').count(),0);
 }finally{await browser.close()}
});
