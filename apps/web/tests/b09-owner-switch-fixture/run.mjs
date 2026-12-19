import assert from 'node:assert/strict';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {resolve,join} from 'node:path';
import {build} from 'vite';
import {chromium,devices} from 'playwright-core';
const root=process.cwd(), out=await mkdtemp(join(tmpdir(),'scc-switch-web-'));
const entry='tests/b09-owner-switch-fixture/index.html';
const id=(x)=>'fa000000-1000-4000-9000-'+String(x).padStart(12,'0');
const origin='https://smartcarconnect-platform.vercel.app', app='https://smartcarconnect-platform.onrender.com/b09/owner-open';
let browser;
try {
 await build({root,configFile:false,envFile:false,esbuild:{jsx:'automatic'},logLevel:'error',
   define:{'import.meta.env.VITE_SCC_B09_OWNER_TRIAL_ENABLED':'"true"','import.meta.env.VITE_SCC_B09_OWNER_INSTALL_ENABLED':'"false"'},
   build:{outDir:out,rollupOptions:{input:resolve(root,entry)}}});
 browser=await chromium.launch({executablePath:process.env.SCC_B09_BROWSER??'/usr/bin/chromium',args:['--no-sandbox','--disable-background-networking']});
 const context=await browser.newContext({...devices['Pixel 7'], serviceWorkers:'block'});
 const page=await context.newPage();page.setDefaultTimeout(8000);
 let sharingState='not_started',health='waiting',stopPending=false,queued=[],fail=false,requests=0,popups=[],linking=[],phoneLinked=false,pairingOnly=false,slowReturn=false,ownerVisible=true,viewCalls=0,statusCalls=0,driverDetailCalls=0,driverGranted=true;
 const visible=(x)=>x.waitFor({state:'visible',timeout:8500});
 page.on('popup',p=>popups.push(p));
 await context.route('**/*',async route=>{
  const u=new URL(route.request().url());
  if(u.origin+u.pathname===app)return route.fulfill({contentType:'text/html',body:'App Link destination fixture'});
  if(u.origin!==origin)return route.abort();
  if(!u.pathname.startsWith('/api/')){
   const asset=u.pathname==='/'?entry:u.pathname.slice(1);
   try{return route.fulfill({body:await readFile(join(out,asset)),contentType:asset.endsWith('.js')?'application/javascript':'text/html'});}
   catch{return route.fulfill({status:404});}
  }
  const driver=route.request().headers().authorization==='Bearer fixture-driver';
  assert.ok(driver||route.request().headers().authorization==='Bearer fixture-only');
  requests++;
  const body=route.request().postDataJSON();
  const send=(x,status=200)=>route.fulfill({status,json:{status:status===200?'ready':'denied',...x}});
  if(u.pathname.endsWith('/vehicles')){if(slowReturn)await new Promise(r=>setTimeout(r,1500));return send({vehicles:(driver?driverGranted:ownerVisible)?[{scopeKind:driver?'COMPANY':'PERSONAL',scopeId:id(1),...(driver?{organizationId:id(1),fleetUseId:null}:{}),viewerRole:driver?'DRIVER':'OWNER',canControl:true,periodId:id(2),vehicleId:id(3),trialId:id(4),vehicle:'Tritron ทดสอบ',endsAt:new Date(Date.now()+600000).toISOString()}]:[]});}
  if(u.pathname.endsWith('/authorize')){linking.push(body);return send({});}
  if(u.pathname.endsWith('/latest')||u.pathname.endsWith('/status')){
   const details=u.pathname.endsWith('/latest');
   if(details&&driver){driverDetailCalls++;return send({},403);}
   if(details)viewCalls++;else statusCalls++;
   return send({phoneLinked,pairingOnly,canControl:true,viewerRole:driver?'DRIVER':'OWNER',sharingState,switchOffPending:stopPending,deliveryHealth:{state:health,lastFreshAt:health==='stale'?null:new Date().toISOString()},
    ...(details?{latest:null}:{})});
  }
  if(u.pathname.endsWith('/switch')){
   queued.push(body);
   if(fail)return send({},403);
   return send({});
  }
  return route.abort();
 });
 await page.goto(origin);
 await visible(page.getByRole('button',{name:'เมนู GPS'}));
 await page.waitForFunction(()=>document.querySelector('[aria-label="เมนู GPS"]')?.getAttribute('aria-expanded')==='false');
 assert.equal(viewCalls,0,'closed vehicle menu never fetches location details');
 const hash=(attempt)=>'#b09-owner?trial='+id(4)+'&challenge='+'a'.repeat(64)+'&state='+'B'.repeat(43)+'&attempt='+attempt;
 await page.goto(origin+'/'+hash(id(9)));await page.reload();
 await visible(page.getByRole('button',{name:'เมนู GPS'}));
 assert.equal(linking.length,0,'unsolicited native callback cannot authorize');
 await page.getByRole('button',{name:'เมนู GPS'}).click();
 const connect=page.getByRole('link',{name:'เชื่อมโทรศัพท์เครื่องนี้'});
 await visible(connect);
 const attempt=new URLSearchParams(new URL(await connect.getAttribute('href')).hash.slice(1)).get('attempt');
 assert.ok(attempt);
 await connect.click();
 await page.waitForURL(app+'#**');
 const returnPage=await context.newPage(); // Android may choose a fresh browser tab.
 slowReturn=true;pairingOnly=true;
 await returnPage.goto(origin+'/'+hash(attempt));
 await visible(returnPage.getByText('กำลังเชื่อมโทรศัพท์…',{exact:true}));
 assert.equal(await returnPage.evaluate(()=>window.scrollY),0,'return starts at the top while rights are loading');
 await visible(returnPage.getByText('กำลังรอโทรศัพท์ยืนยัน…'));
 assert.ok(await returnPage.evaluate(()=>window.scrollY)>500,'scrolls to the verified car card');
 assert.equal(await returnPage.evaluate(()=>document.activeElement?.getAttribute('aria-label')),'ตำแหน่งจากมือถือ');
 await returnPage.getByText('กำลังเชื่อมโทรศัพท์…',{exact:true}).waitFor({state:'hidden'});
 slowReturn=false;
 assert.deepEqual(linking,[{trialId:id(4),deviceChallenge:'a'.repeat(64),confirmPhone:true,attemptId:attempt}]);
 assert.equal(queued.length,0,'one-tap setup never sends a switch command');
 assert.equal(await returnPage.getByRole('button',{name:'ยืนยันเชื่อมโทรศัพท์เครื่องนี้'}).count(),0);
 phoneLinked=true;
 await returnPage.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
 await visible(returnPage.getByText('เชื่อมโทรศัพท์แล้ว'));
 const lockedSwitch=returnPage.getByRole('switch',{name:'แชร์ตำแหน่ง'});
 assert.equal(await lockedSwitch.getAttribute('aria-checked'),'false');
 assert.equal(await lockedSwitch.isDisabled(),true);
 await returnPage.close();
 await page.bringToFront();
 pairingOnly=false;
 console.log('B09_ONE_TAP_WEB_PASS (fresh tab, immediate status, exact card focus and scroll, sharing locked OFF)');
 await page.goto(origin);await page.reload();
 await page.getByRole('textbox',{name:'ข้อมูลรถ'}).fill('ข้อมูลยังไม่บันทึก');
 const gpsButton=page.getByRole('button',{name:'เมนู GPS'});
 const beforeDetails=viewCalls;
 const toggle=page.getByRole('switch',{name:'แชร์ตำแหน่ง'});
 await visible(toggle);
 assert.ok(statusCalls>0,'reads only switch status without opening details');
 assert.equal(viewCalls,beforeDetails,'still no location details request');
 assert.equal(await gpsButton.getAttribute('aria-expanded'),'false','switch is visible with details closed');
 assert.equal(await toggle.evaluate(s=>s.parentElement?.querySelector('[aria-label="เมนู GPS"]')!==null),true,'switch and pin share the same toolbar group');
 assert.equal(await toggle.getAttribute('aria-checked'),'false');
 assert.match(await toggle.innerText(),/ปิด/);
 const onRequest=new URL(await toggle.getAttribute('href')).hash.match(/request=([^&]+)/)[1];
 await toggle.click();
 await visible(toggle.getByText('กำลังเปิด…',{exact:true}));
 assert.deepEqual(queued[0],{trialId:id(4),requestId:onRequest,enabled:true});
 assert.equal(await toggle.getAttribute('aria-checked'),'false','not on before handset ack');
 sharingState='sharing';health='receiving';
 await visible(toggle.getByText('เปิด',{exact:true}));
 assert.equal(await toggle.getAttribute('aria-checked'),'true');
 assert.equal(await gpsButton.getAttribute('aria-expanded'),'false');
 await gpsButton.click();
 await visible(page.getByText('กำลังได้รับตำแหน่ง'));
 assert.equal(await page.getByRole('switch',{name:'แชร์ตำแหน่ง'}).count(),1,'details do not duplicate the switch');
 await gpsButton.click();
 health='stale';
 // Arm a visibility event rather than waiting for the fixture's periodic poll.
 await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
 const alert=page.getByRole('alert');
 await visible(alert.getByText('ยังไม่ได้รับตำแหน่งจากโทรศัพท์'));
 assert.equal(await alert.getByText('ยังไม่ได้รับตำแหน่งจากโทรศัพท์').count(),1);
 assert.equal(await toggle.getAttribute('aria-checked'),'true','warning does not fake a user OFF');
 const offRequest=new URL(await toggle.getAttribute('href')).hash.match(/request=([^&]+)/)[1];
 await toggle.click();
 await visible(toggle.getByText('กำลังปิด…',{exact:true}));
 assert.equal(await toggle.getAttribute('aria-checked'),'true','still shows actual ON until handset acknowledgement');
 assert.deepEqual(queued[1],{trialId:id(4),requestId:offRequest,enabled:false});
 await alert.getByText('ยังไม่ได้รับตำแหน่งจากโทรศัพท์').waitFor({state:'hidden'});
 sharingState='stopped';health='off';stopPending=false;
 await visible(toggle.getByText('ปิด',{exact:true}));
 assert.equal(await toggle.getAttribute('aria-checked'),'false');
 assert.equal(await page.getByRole('textbox',{name:'ข้อมูลรถ'}).inputValue(),'ข้อมูลยังไม่บันทึก');
 fail=true;
 await toggle.click();
 await visible(page.getByText('ยังเปลี่ยนสถานะไม่ได้ กรุณาตรวจการเชื่อมต่อแล้วลองอีกครั้ง'));
 assert.equal(await toggle.getAttribute('aria-checked'),'false');
 ownerVisible=false;
 await page.reload();
 await visible(page.getByRole('button',{name:'เมนู GPS'}));
 await page.getByRole('button',{name:'เมนู GPS'}).click();
 await visible(page.getByText('รถคันนี้ยังไม่มีรอบแชร์ตำแหน่งที่เปิดให้บัญชีนี้'));
 assert.equal(await page.getByRole('switch',{name:'แชร์ตำแหน่ง'}).count(),0,'account without owner scope gets no control');
 console.log('B09_INLINE_SWITCH_WEB_PASS (one switch beside pin, closed-details ON/OFF, stale warning, owner scope)');
 fail=false;sharingState='not_started';health='off';
 const driverPage=await context.newPage();
 await driverPage.goto(origin+'/?driver=1');
 const driverSwitch=driverPage.getByRole('switch',{name:'แชร์ตำแหน่ง'});
 await visible(driverSwitch);
 assert.equal(await driverSwitch.getAttribute('aria-checked'),'false');
 assert.equal(await driverPage.getByRole('button',{name:'เมนู GPS'}).count(),0);
 assert.equal(await driverPage.getByText('ตำแหน่งล่าสุดจากมือถือ').count(),0);
 assert.equal(await driverPage.getByRole('button',{name:'คัดลอกพิกัด'}).count(),0);
 await driverSwitch.click();
 await visible(driverSwitch.getByText('กำลังเปิด…',{exact:true}));
 assert.equal(queued.at(-1).enabled,true);
 sharingState='sharing';health='stale';
 await visible(driverPage.getByText('ยังส่งตำแหน่งไม่ได้ ตรวจอินเทอร์เน็ตและให้แอปทำงานพื้นหลัง'));
 assert.equal(await driverSwitch.getAttribute('aria-checked'),'true');
 await driverSwitch.click();
 await visible(driverSwitch.getByText('กำลังปิด…',{exact:true}));
 assert.equal(queued.at(-1).enabled,false);
 sharingState='stopped';health='off';
 await visible(driverSwitch.getByText('ปิด',{exact:true}));
 assert.equal(driverDetailCalls,0,'driver never requests owner coordinates');
 driverGranted=false;
 await driverPage.reload();
 await visible(driverPage.getByText('การแชร์ตำแหน่งยังไม่เปิดสำหรับงานรถคันนี้'));
 assert.equal(await driverSwitch.count(),0);
 await driverPage.close();
 console.log('B09_DRIVER_WEB_PASS (only assigned car, explicit ON/OFF, warning and no map/position requests)');
}finally{if(browser)await browser.close();await rm(out,{recursive:true,force:true});}
