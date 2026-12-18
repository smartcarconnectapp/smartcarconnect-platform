import assert from 'node:assert/strict';
import {createServer} from 'vite';
import {chromium,devices,expect} from '@playwright/test';

const root=process.cwd();
const flags=['B07_ANSWER','B06_REVIEW','B05_COST','B04_ROUTES','B02_VISIBILITY'];
const baseEnv=Object.fromEntries(flags.map(f=>['VITE_SCC_'+f+'_ENABLED',process.env['VITE_SCC_'+f+'_ENABLED']]));
const id=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const org=id(1),carOne=id(2),carTwo=id(3),period=id(4),assignment=id(5),member=id(6),caseId=id(7);
const fixture='/tests/b09-fixture/index.html';
const chrome=process.env.SCC_B09_BROWSER;
assert.ok(chrome,'Use an installed Chrome executable, never install anything for this test');
const browser=await chromium.launch({headless:true,executablePath:chrome,args:['--disable-background-networking','--no-first-run']});
const selected={status:'ready',operational:'attention',source:'phone_only',cost:'cash_only',
 attention:[{topic:'route_review',state:'open',observedAtMs:Date.now()-2000}],pendingRoute:true,validForMs:30000};

async function runServer(enabled,run){
 for(const f of flags)process.env['VITE_SCC_'+f+'_ENABLED']=enabled?'true':'false';
 const server=await createServer({root,envFile:false,logLevel:'error',
  server:{host:'127.0.0.1',port:0,strictPort:true,cors:false,proxy:{}}});
 try {
  await server.listen();
  const addr=server.httpServer.address();
  assert.equal(addr.address,'127.0.0.1');await run('http://127.0.0.1:'+addr.port);
 } finally {await server.close();}
}
async function open(base,device,role,run){
 const context=await browser.newContext({...device,serviceWorkers:'block'});
 const page=await context.newPage();
 page.setDefaultTimeout(7500);
 const calls=[],unexpected=[],errors=[];
 page.on('pageerror',e=>errors.push(e.message));
 let revision=0,caseState='open',events=[];
 await context.route('**/*',r=>{
  const url=new URL(r.request().url());
  if(url.origin!==base){unexpected.push('external:'+url.host);return r.abort();}
  if(!url.pathname.startsWith('/api/'))return r.continue();
  const data=r.request().postDataJSON();calls.push({route:url.pathname,data});
  assert.equal(r.request().headers().authorization,'Bearer synthetic-browser-fixture');
  const ok=body=>r.fulfill({json:{status:'ready',...body}});
  if(url.pathname==='/api/fleet/workspace'){
   if(data.action==='workspaces')return ok({workspaces:[{id:org,role,state:'ACTIVE',name:'บริษัททดสอบเท่านั้น'}]});
   assert.equal(data.organizationId,org);
   if(data.action==='vehicles')return ok({role,vehicles:[{id:carOne,periodId:period,nickname:'รถทดสอบหนึ่ง'},{id:carTwo,periodId:period,nickname:'รถทดสอบสอง'}]});
   if(data.action==='members')return ok({items:[{id:member,accountCode:id(8),role:'DRIVER',state:'ACTIVE',name:'ผู้ขับจำลอง'}]});
   if(data.action==='assignments')return ok({items:[{id:assignment,membershipId:member,vehicleId:carOne,startsAt:'2026-01-01T00:00:00Z'}]});
   if(data.action==='listVehicleUses')return ok({eligibleVehicles:[],linkedVehicles:[]});
  }
  if(url.pathname==='/api/b07/owner-fleet-answer'){
   assert.deepEqual(data,{organizationId:org,after:null});assert.equal(role,'OWNER');
   return ok({items:[{vehicleId:carOne,label:'รถทดสอบหนึ่ง',assignmentState:'one',operational:'attention',reviewCount:1,pendingRoute:true,validForMs:30000},
   {vehicleId:carTwo,label:'รถทดสอบสอง',assignmentState:'ambiguous',operational:'unknown',reviewCount:0,validForMs:30000}],next:null});
  }
  if(url.pathname==='/api/b07/owner-answer'){assert.deepEqual(data,{assignmentId:assignment});return ok(selected);}
  if(url.pathname==='/api/b02/android/visibility'){
   assert.deepEqual(data,{assignmentId:assignment});const now=new Date().toISOString();
   return ok({state:'current',motion:'unknown',source:'personal_phone',ageSeconds:0,freshnessLimitSeconds:300,
    lastSeen:{latitude:13,longitude:100,accuracyMeters:8,occurredAt:now,receivedAt:now}});
  }
  if(url.pathname==='/api/b05/vehicle-cost'){
   assert.equal(data.assignmentId,assignment);
   return ok({cash:[{currency:'THB',minorUnits:150000,entryCount:2}],currencyBreakdown:[],observed:{meters:50000},estimate:{meters:40000,coveredMs:300000},
    costPerKm:[{currency:'THB',minorUnitsPerKm:3000,basis:'verified_odometer'}]});
  }
  if(url.pathname==='/api/b06/review'){
   if(role==='OWNER')assert.equal(data.assignmentId,assignment);
   else assert.deepEqual([data.organizationId,data.vehicleId,data.periodId,data.assignmentId],[org,carOne,period,undefined]);
   if(data.action==='list')return ok({items:[{id:caseId,openedAt:'2026-12-18T09:00:00Z',status:caseState}]});
   assert.equal(data.caseId,caseId);
   if(data.action==='append'){
    assert.equal(data.expectedVersion,revision);
    if(role==='OWNER'){assert.equal(data.kind,'resolved');caseState='resolved';}
    else{assert.equal(data.kind,'explanation');assert.equal(data.note,'มีการปิดถนน');}
    revision++;events=[{version:revision,role:role==='OWNER'?'owner':'assigned_driver',kind:data.kind,label:data.label,note:data.note,at:new Date().toISOString()}];
    return ok({revision,caseState});
   }
   if(data.action==='read')return ok({revision,caseState,items:events,expiresAt:new Date(Date.now()+60000).toISOString()});
  }
  unexpected.push(url.pathname);return r.fulfill({status:404,json:{status:'fixture_unexpected'}});
 });
 try{
  await page.goto(base+fixture+'?role='+role);
  await expect(page.getByRole('heading',{name:'บริษัททดสอบเท่านั้น'})).toBeVisible();
  await run(page,calls);
  assert.deepEqual(unexpected,[]);assert.deepEqual(errors,[]);
 }finally{await context.close();}
}
try{
 await runServer(true,async base=>{
  for(const device of [devices['Desktop Chrome'],devices['Pixel 7']]){
   await open(base,device,'OWNER',async (page,calls)=>{
    await page.getByRole('button',{name:'ดูภาพรวมรถบริษัท',exact:true}).click();
    await expect(page.getByText('มีมากกว่าหนึ่งการมอบหมาย ยังสรุปไม่ได้')).toBeVisible();
    await expect(page.getByText('มีเรื่องที่ควรตรวจสอบ · 1 เรื่อง')).toBeVisible();
    assert.ok(!calls.some(x=>x.route==='/api/b07/owner-answer'),'Must not select a vehicle by default');
    await page.getByRole('button',{name:'รถทดสอบหนึ่ง',exact:true}).click();
    const selectedCar=page.locator('#scc-fleet-car-'+carOne);
    await expect(selectedCar).toBeVisible();
    await expect(page.locator('#scc-fleet-car-'+carTwo)).toHaveCount(0);
    await selectedCar.getByRole('button',{name:'ดูสรุปการใช้รถ',exact:true}).click();
    await expect(selectedCar.getByText('เป็นข้อมูลโทรศัพท์ ไม่ได้ยืนยันพิกัดของตัวรถ')).toBeVisible();
    const view=selectedCar.locator('#scc-visibility-'+assignment);
    await selectedCar.getByRole('link',{name:'ดูหลักฐานจากโทรศัพท์',exact:true}).click();
    await expect.poll(()=>page.evaluate(()=>location.hash)).toBe('#scc-visibility-'+assignment);
    await view.getByRole('button',{name:'ดูตำแหน่งจากโทรศัพท์',exact:true}).click();
    await expect(view.getByText('ได้รับตำแหน่งตามรอบ')).toBeVisible();
    const cost=selectedCar.locator('#scc-cost-'+assignment);
    await cost.getByRole('button',{name:'ดูต้นทุนรถเทียบระยะทาง'}).click();
    await cost.getByRole('button',{name:'ดูรายงาน',exact:true}).click();
    await expect(cost.getByText('30 THB/กม. อ้างอิงเลขไมล์ที่ตรวจยืนยัน')).toBeVisible();
    await expect(cost.getByText(/ระยะประมาณจากโทรศัพท์ 40 กม./)).toBeVisible();
    const review=selectedCar.locator('#scc-review-'+assignment);
    await review.getByRole('button',{name:'เรื่องที่ต้องตรวจสอบและคำชี้แจง'}).click();
    await review.getByRole('button',{name:/เปิดตรวจสอบ/}).click();
    await review.getByLabel('การดำเนินการ').selectOption('resolved');
    await review.getByRole('button',{name:'บันทึก',exact:true}).click();
    await expect(review.getByText('ตรวจสอบแล้ว',{exact:true})).toBeVisible();
    assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth+1),'Horizontal page overflow');
   });
  }
  await open(base,devices['Pixel 7'],'DRIVER',async page=>{
   await expect(page.getByRole('button',{name:'ดูภาพรวมรถบริษัท',exact:true})).toHaveCount(0);
   await page.locator('#scc-fleet-car-'+carOne).getByRole('button',{name:/รถทดสอบหนึ่ง/}).click();
   const card=page.locator('#scc-fleet-car-'+carOne);
   await card.getByRole('button',{name:'เรื่องที่ต้องตรวจสอบและคำชี้แจง'}).click();
   await card.getByRole('button',{name:/เปิดตรวจสอบ/}).click();
   await expect(card.getByRole('option',{name:'ปิดการตรวจสอบ'})).toHaveCount(0);
   await card.getByLabel(/คำชี้แจง \(/).fill('มีการปิดถนน');
   await card.getByRole('button',{name:'บันทึก',exact:true}).click();
   await expect(card.getByText('มีการปิดถนน',{exact:true})).toBeVisible();
  });
 });
 await runServer(false,async base=>{
  await open(base,devices['Desktop Chrome'],'OWNER',async (page,calls)=>{
   await expect(page.getByRole('button',{name:'ดูภาพรวมรถบริษัท',exact:true})).toHaveCount(0);
   await page.locator('#scc-fleet-car-'+carOne).getByRole('button',{name:/รถทดสอบหนึ่ง/}).click();
   await expect(page.locator('#scc-fleet-car-'+carOne)).toBeVisible();
   await expect(page.getByRole('button',{name:'ดูสรุปการใช้รถ',exact:true})).toHaveCount(0);
   await expect(page.getByRole('button',{name:'เรื่องที่ต้องตรวจสอบและคำชี้แจง'})).toHaveCount(0);
   assert.ok(!calls.some(x=>/^\/api\/b0[2-7]\//.test(x.route)));
  });
 });
 console.log('B09_BROWSER_FIXTURE PASS desktop owner, mobile owner, mobile driver, closed-gate core; 0 external requests');
}finally{
 await browser.close();
 for(const [key,value] of Object.entries(baseEnv)){if(value===undefined)delete process.env[key];else process.env[key]=value;}
}
