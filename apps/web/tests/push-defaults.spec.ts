import {test,expect,type Page} from '@playwright/test';
test.use({serviceWorkers:'block'});
const sections=['maintenance','renewal','speed','stop','routine','route'];
const endpoint:Record<string,string>={maintenance:'/api/vehicles/maintenance-mileage-push',renewal:'/api/partners/renewal-notices',speed:'/api/vehicles/owner-speed-push',stop:'/api/vehicles/owner-stop-push',routine:'/api/vehicles/owner-routine-push',route:'/api/vehicles/owner-route-alerts'};
test.skip(process.env.VITE_SCC_OWNER_SPEED_PUSH_ENABLED!=='true'||process.env.VITE_SCC_OWNER_STOP_PUSH_ENABLED!=='true'||process.env.VITE_SCC_OWNER_ROUTINE_PUSH_ENABLED!=='true'||process.env.VITE_SCC_OWNER_ROUTE_PUSH_ENABLED!=='true','Requires local push flags');
async function fixture(page:Page,grant:'granted'|'denied'='granted',existing=false){
 const registered=new Set<string>(),writes:string[]=[];let acked=false;
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/**',r=>r.fulfill({status:403,json:{status:'denied'}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['facebook'],manualLinking:true}}));
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'fixture',providers:['facebook']}}));
 for(const c of sections)await page.route('**'+endpoint[c],r=>{
  const b=r.request().postDataJSON();
  if(c==='route')return r.fulfill({status:404,json:{status:'unavailable'}});
    if(b.action==='inbox')return r.fulfill({json:{status:'ready',events:c==='maintenance'?[{id:'10000000-0000-4000-8000-000000000001',vehicleName:'Fixture vehicle',workName:'Fixture oil',dueKm:110000,currentKm:109123,approximate:true,observedAt:'2026-12-25T05:00:00Z',acknowledgedAt:acked?'2026-12-25T05:01:00Z':null,resolvedAt:null}]:[]}});
  if(b.action==='ack'){expect(c).toBe('maintenance');acked=true;writes.push('ack:maintenance');return r.fulfill({json:{status:'ready',id:b.id,acknowledgedAt:'2026-12-25T05:01:00Z'}});}
  if(b.action==='register'){writes.push('register:'+c);registered.add(c);}
  if(b.action==='revoke'){writes.push('revoke:'+c);registered.delete(c);}
  return r.fulfill({json:{status:'ready',registered:registered.has(c)&&!!b.endpoint,publicKey:'B'+'A'.repeat(86)}});
 });
 await page.addInitScript(({grant,existing})=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600,enc=(x:object)=>btoa(JSON.stringify(x)).replace(/=/g,'');
  const jwt=enc({alg:'HS256',typ:'JWT'})+'.'+enc({sub:id,exp,role:'authenticated'})+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
  if(existing){localStorage.setItem('scc:push-setup:v1:fixture','1');localStorage.setItem('fixture.permission','granted');}
  let permissions=0;let permission=localStorage.getItem('fixture.permission')??'default';
  Object.defineProperty(Notification,'permission',{get:()=>permission});
  Object.defineProperty(Notification,'requestPermission',{value:async()=>{permissions++;permission=grant;localStorage.setItem('fixture.permission',grant);return grant;}});
  Object.defineProperty(window,'pushPromptCount',{get:()=>permissions});
  const scopes=['/maintenance-push/','/renewal-push/','/speed-push/','/stop-push/','/routine-push/','/route-watch-push/'];
  const workers=new Map<string,ServiceWorkerRegistration>();
  function worker(path:string){
   if(workers.has(path))return workers.get(path)!;
   const memoryKey='fixture.sub:'+path,stored=localStorage.getItem(memoryKey);
   let sub:PushSubscription|null=null;
   const make=(key:ArrayBuffer)=>({endpoint:'https://fcm.googleapis.com/fcm/send/fixture-'+path.replaceAll('/',''),options:{applicationServerKey:key},unsubscribe:async()=>{sub=null;localStorage.removeItem(memoryKey);return true;}} as unknown as PushSubscription);
   if(stored)sub=make(Uint8Array.from(JSON.parse(stored)).buffer);
   const reg={scope:location.origin+path,active:{state:'activated'},pushManager:{getSubscription:async()=>sub,subscribe:async(options:PushSubscriptionOptionsInit)=>{
    const bytes=new Uint8Array(options.applicationServerKey as ArrayBuffer);sub=make(bytes.buffer);localStorage.setItem(memoryKey,JSON.stringify(Array.from(bytes)));return sub;
   }}} as unknown as ServiceWorkerRegistration;
   workers.set(path,reg);return reg;
  }
  const {getRegistration,register}=navigator.serviceWorker;
  navigator.serviceWorker.getRegistration=(url?:string)=>url&&scopes.includes(url)?Promise.resolve(workers.get(url)??(localStorage.getItem('fixture.sub:'+url)?worker(url):undefined)):getRegistration.call(navigator.serviceWorker,url);
  navigator.serviceWorker.register=(url:string|URL,options?:RegistrationOptions)=>{const p=scopes.find(x=>url===x+'sw.js');return p?Promise.resolve(worker(p)):register.call(navigator.serviceWorker,url,options);};
 },{grant,existing});
 return {registered,writes};
}
test('one explicit permission enrolls default channels, no silent write, opt-out survives reload',async({page})=>{
 const {registered,writes}=await fixture(page);
 await page.goto('/');
 const setup=page.getByRole('region',{name:'ตั้งค่าการแจ้งเตือนบนเครื่องนี้'});
 await expect(setup.getByRole('button',{name:'เปิดรับแจ้งเตือนบนเครื่องนี้'})).toBeVisible();
 expect(writes).toEqual([]);expect(await page.evaluate(()=>Reflect.get(window,'pushPromptCount'))).toBe(0);
 await setup.getByRole('button',{name:'เปิดรับแจ้งเตือนบนเครื่องนี้'}).click();
 await expect(page.getByText(/เปิดรับแจ้งเตือนสำเร็จ 5 จาก 6 ประเภท/)).toBeVisible();
 expect(await page.evaluate(()=>Reflect.get(window,'pushPromptCount'))).toBe(1);
 expect([...registered].sort()).toEqual(['maintenance','renewal','routine','speed','stop']);
 await page.getByRole('button',{name:'แจ้งเตือน',exact:true}).click();await page.getByRole('button',{name:'ตั้งค่าการแจ้งเตือนบนเครื่องนี้',exact:true}).click();
 const speed=setup.getByLabel('ขับรถเร็วเกินกำหนด').locator('../..');
 await expect(speed.getByText('เปิดแล้ว',{exact:true})).toBeVisible();
 await speed.getByRole('button',{name:'ปิด',exact:true}).click();
 await expect(speed.getByText('ปิดอยู่',{exact:true})).toBeVisible();
 expect(registered.has('speed')).toBe(false);expect(writes.filter(x=>x==='revoke:speed')).toHaveLength(1);
 await page.reload();await page.getByRole('button',{name:'แจ้งเตือน',exact:true}).click();await page.getByRole('button',{name:'ตั้งค่าการแจ้งเตือนบนเครื่องนี้',exact:true}).click();
 await expect(setup.getByLabel('ขับรถเร็วเกินกำหนด')).not.toBeChecked();
 await expect(setup.getByLabel('เตือนต่ออายุเอกสารรถ')).toBeChecked();
 await setup.getByRole('button',{name:'เปิดรับแจ้งเตือนที่เลือก'}).click();
 await expect(page.getByText(/เปิดรับแจ้งเตือนสำเร็จ 4 จาก 4 ประเภท/)).toBeVisible();
 expect(writes.filter(x=>x==='register:speed')).toHaveLength(1);
 expect(await page.evaluate(()=>Reflect.get(window,'pushPromptCount'))).toBe(0);
});
test('denied browser permission never registers or prompts again automatically',async({page})=>{
 const {writes}=await fixture(page,'denied');await page.goto('/');
 const setup=page.getByRole('region',{name:'ตั้งค่าการแจ้งเตือนบนเครื่องนี้'});
 await setup.getByRole('button',{name:'เปิดรับแจ้งเตือนบนเครื่องนี้'}).click();
 await expect(page.getByText(/ยังไม่ได้อนุญาตแจ้งเตือน/)).toBeVisible();
 expect(writes).toEqual([]);expect(await page.evaluate(()=>Reflect.get(window,'pushPromptCount'))).toBe(1);
 await page.reload();await expect(setup).toHaveCount(0);
 await page.getByRole('button',{name:'แจ้งเตือน',exact:true}).click();await page.getByRole('button',{name:'ตั้งค่าการแจ้งเตือนบนเครื่องนี้',exact:true}).click();
 await expect(setup).toBeVisible();expect(writes).toEqual([]);expect(await page.evaluate(()=>Reflect.get(window,'pushPromptCount'))).toBe(0);
});

test('existing P5 consent offers only the new maintenance category and inbox acknowledges real cycle snapshot',async({page})=>{
 const {registered,writes}=await fixture(page,'granted',true);await page.goto('/');
 const setup=page.getByRole('region',{name:'ตั้งค่าการแจ้งเตือนบนเครื่องนี้'});
 await expect(setup.getByRole('button',{name:'เปิดรับแจ้งเตือนซ่อมบำรุง'})).toBeVisible();
 expect(writes).toEqual([]);expect(await page.evaluate(()=>Reflect.get(window,'pushPromptCount'))).toBe(0);
 await setup.getByRole('button',{name:'เปิดรับแจ้งเตือนซ่อมบำรุง'}).click();
 await expect(page.getByText(/เปิดรับแจ้งเตือนสำเร็จ 1 จาก 1 ประเภท/)).toBeVisible();
 expect(writes).toEqual(['register:maintenance']);expect([...registered]).toEqual(['maintenance']);
 expect(await page.evaluate(()=>Reflect.get(window,'pushPromptCount'))).toBe(0);
 await page.reload();await expect(setup).toHaveCount(0);
 await page.goto('/#scc-maintenance-alerts');
 const inbox=page.getByRole('region',{name:'แจ้งเตือนครบระยะซ่อมบำรุง'});
 await expect(inbox.getByText(/Fixture vehicle.*Fixture oil/)).toBeVisible();
 await expect(inbox.getByText(/ประมาณ เหลือ 877 กม./)).toBeVisible();
 await inbox.getByRole('button',{name:'รับทราบ',exact:true}).click();
 await expect(inbox.getByText('รับทราบแล้ว',{exact:true})).toBeVisible();
 expect(writes).toEqual(['register:maintenance','ack:maintenance']);
});