import {test,expect} from '@playwright/test';
test('saved products: share fragment, minimal save, original link and separate purchase confirmation',async({page})=>{
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'saved-fixture',providers:['google']}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000101',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 const rows:any[]=[];let first=true;let firstRequest:string|undefined;
 await page.route('**/api/saved-products',async r=>{
  const p=r.request().postDataJSON();
  if(p.action==='save'){
   if(first){first=false;firstRequest=p.requestId;rows.push({id:p.requestId,url:p.url,title:null,category:null,scope:p.scope,revision:1,createdAt:'2026-12-12T00:00:00Z',clickCount:0,purchaseCount:0,lastPurchase:null});return r.fulfill({status:503,json:{error:'saved_products_unavailable'}});}
   expect(p.requestId).toBe(firstRequest);
  }
  if(p.action==='confirmPurchase'){rows[0].purchaseCount++;rows[0].lastPurchase='2026-12-12T00:00:00Z';}
  if(p.action==='edit'){expect(p.id).toBe(rows[0].id);expect(p.expectedRevision).toBe(rows[0].revision);Object.assign(rows[0],{title:p.title,category:p.category,scope:p.scope,revision:rows[0].revision+1});}
  await r.fulfill({json:{status:'ready',items:rows}});
 });
 const link='https://shopee.co.th/product/123/456';
 await page.goto('/');
 await expect.poll(()=>page.evaluate(()=>Boolean(navigator.serviceWorker.controller))).toBe(true);
 // Real navigation POST through the installed worker, not just a simulated fragment.
 await page.evaluate(url=>{const f=document.createElement('form');f.method='POST';f.action='/share-product';const input=document.createElement('input');input.name='text';input.value='สินค้าทดสอบ '+url;f.append(input);document.body.append(f);f.submit();},link);
 await expect(page.getByLabel('วางลิงก์สินค้า')).toHaveValue(link);
 expect(new URL(page.url()).hash).toBe('');
 await page.getByRole('button',{name:'บันทึกสินค้า',exact:true}).click();
 const destination=page.getByRole('group',{name:'เลือกประเภทก่อนบันทึก'});
 await expect(destination).toBeVisible();expect(rows).toHaveLength(0);
 await destination.getByRole('button',{name:'เกี่ยวกับรถ',exact:true}).click();
 await page.getByRole('button',{name:'ลองคำขอเดิม'}).click();
 await expect(page.getByText('บันทึกแล้ว',{exact:true})).toBeVisible();
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveAttribute('href',link);
 await expect(page.getByText(/ยืนยันซื้อ 0 ครั้ง/)).toBeVisible();
 page.once('dialog',d=>d.accept());await page.getByRole('button',{name:'ซื้อแล้ว',exact:true}).click();
 await expect(page.getByText(/ยืนยันซื้อ 1 ครั้ง/)).toBeVisible();
 const scopes=page.getByRole('group',{name:'พื้นที่จัดเก็บสินค้า'}),vehicle=scopes.getByRole('button',{name:'เกี่ยวกับรถ',exact:true}),personal=scopes.getByRole('button',{name:'สินค้าส่วนตัว',exact:true});
 const assertScope=async(active:typeof vehicle,inactive:typeof vehicle)=>{
  await expect(active).toHaveAttribute('aria-pressed','true');
  await expect(inactive).toHaveAttribute('aria-pressed','false');
  await expect(active).toHaveCSS('background-color','rgb(25, 195, 154)');
  await expect(inactive).toHaveCSS('background-color','rgb(255, 255, 255)');
 };
 await assertScope(vehicle,personal);
 await personal.click();await assertScope(personal,vehicle);
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveCount(0);
 await vehicle.click();await assertScope(vehicle,personal);
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveCount(1);
 // Move the existing item without duplicating it; visible scope and actual style must agree.
 await page.getByRole('button',{name:'แก้ไข / ย้ายหมวด',exact:true}).click();
 await page.getByLabel('ชื่อสินค้า (ไม่บังคับ)').fill('ไฟฉายทดสอบ');
 await page.getByLabel('หมวดหมู่ (ไม่บังคับ)').fill('อุปกรณ์ทั่วไป');
 const editScope=page.getByRole('group',{name:'เปลี่ยนประเภทสินค้า'});
 const moveTo=(name:string)=>editScope.getByRole('button',{name,exact:true}).click();
 await expect(editScope.getByRole('button',{name:'เกี่ยวกับรถ',exact:true})).toHaveAttribute('aria-pressed','true');
 await moveTo('สินค้าส่วนตัว');
 await page.getByRole('button',{name:'บันทึกการแก้ไข'}).click();
 await expect(page.getByText('ย้ายสินค้าไปยังสินค้าส่วนตัวแล้ว',{exact:true})).toBeVisible();
 await assertScope(personal,vehicle);
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveCount(1);
 await expect(page.getByText(/ยืนยันซื้อ 1 ครั้ง/)).toBeVisible();
 const originalId=rows[0].id;
 await page.getByRole('button',{name:'แก้ไข / ย้ายหมวด',exact:true}).click();
 await moveTo('เกี่ยวกับรถ');
 await page.getByRole('button',{name:'ยกเลิก',exact:true}).click();
 expect(rows[0].scope).toBe('PERSONAL');await assertScope(personal,vehicle);
 await page.getByRole('button',{name:'แก้ไข / ย้ายหมวด',exact:true}).click();
 await moveTo('เกี่ยวกับรถ');
 await page.getByRole('button',{name:'บันทึกการแก้ไข'}).click();
 await expect(page.getByText('ย้ายสินค้าไปยังเกี่ยวกับรถแล้ว',{exact:true})).toBeVisible();
 await assertScope(vehicle,personal);
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveAttribute('href',link);
 await page.getByRole('button',{name:'แก้ไข / ย้ายหมวด',exact:true}).click();
 await moveTo('สินค้าส่วนตัว');
 await page.getByRole('button',{name:'บันทึกการแก้ไข'}).click();
 await assertScope(personal,vehicle);
 expect(rows[0].id).toBe(originalId);expect(rows[0].purchaseCount).toBe(1);expect(rows).toHaveLength(1);
 await expect(page.getByRole('heading',{name:'ไฟฉายทดสอบ'})).toBeVisible();
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveAttribute('href',link);
 await page.getByLabel('ค้นหาสินค้าที่บันทึก').fill('ไม่ตรง');
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveCount(0);
 await page.getByLabel('ค้นหาสินค้าที่บันทึก').fill('ไฟฉาย');
 await expect(page.getByRole('heading',{name:'ไฟฉายทดสอบ'})).toBeVisible();
 expect(rows).toHaveLength(1);
 // Additional private categories, including unclassified and a custom category; no cross-scope grouping.
 const extra=(id:string,title:string,category:string|null,scope='PERSONAL')=>({...rows[0],id,title,category,scope,url:'https://shopee.co.th/product/123/'+id,revision:1});
 rows.push(extra('501','ไฟฉายสำรอง','อุปกรณ์ทั่วไป'),extra('502','อาหารแมว','สัตว์เลี้ยง'),extra('503','ของที่ยังไม่จัด',null),extra('504','น้ำมันเครื่อง','เฉพาะรถ','VEHICLE'));
 await page.getByLabel('ค้นหาสินค้าที่บันทึก').fill('');
 await page.getByRole('button',{name:'โหลดใหม่'}).click();
 const filters=page.getByRole('group',{name:'กรองหมวดหมู่สินค้าส่วนตัว'});
 await expect(filters.getByRole('button',{name:'ทั้งหมด 4',exact:true})).toBeVisible();
 await expect(filters.getByRole('button',{name:'เฉพาะรถ 1',exact:true})).toHaveCount(0);
 await filters.getByRole('button',{name:'อุปกรณ์ทั่วไป 2',exact:true}).click();
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveCount(2);
 await page.getByLabel('ค้นหาสินค้าที่บันทึก').fill('สำรอง');
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveCount(1);
 await expect(page.getByRole('heading',{name:'ไฟฉายสำรอง'})).toBeVisible();
 await page.getByLabel('ค้นหาสินค้าที่บันทึก').fill('');
 await filters.getByRole('button',{name:'ยังไม่จัดหมวดหมู่ 1',exact:true}).click();
 await expect(page.getByRole('heading',{name:'ของที่ยังไม่จัด'})).toBeVisible();
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveCount(1);
 await filters.getByRole('button',{name:'ทั้งหมด 4',exact:true}).click();
 await page.getByRole('heading',{name:'ไฟฉายทดสอบ'}).locator('..').getByRole('button',{name:'แก้ไข / ย้ายหมวด',exact:true}).click();
 await page.getByLabel('เลือกหมวดหมู่ที่แนะนำ').selectOption('ของใช้ในบ้าน');
 await expect(page.getByLabel('หมวดหมู่ (ไม่บังคับ)')).toHaveValue('ของใช้ในบ้าน');
 await page.getByLabel('หมวดหมู่ (ไม่บังคับ)').fill('งานอดิเรก');
 await page.getByRole('button',{name:'บันทึกการแก้ไข'}).click();
 await expect(filters.getByRole('button',{name:'งานอดิเรก 1',exact:true})).toBeVisible();
 await filters.getByRole('button',{name:'งานอดิเรก 1',exact:true}).click();
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveAttribute('href',link);
 await vehicle.click();await expect(filters).toHaveCount(0);
 await personal.click();await expect(filters.getByRole('button',{name:'ทั้งหมด 4',exact:true})).toHaveAttribute('aria-pressed','true');
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveCount(4);
 const m=await (await page.request.get('/manifest.webmanifest')).json();expect(m.share_target.method).toBe('POST');
});

test('clipboard capture from home: explicit destination, cancel, private retry and fallback',async({page})=>{
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'saved-fixture',providers:['google']}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000101',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });

 await page.addInitScript(()=>{
  const fixture={reads:0,mode:'ok',value:'ชื่อสินค้า ข้อความส่วนตัว https://s.shopee.co.th/fixtureA'};
  Object.defineProperty(window,'__clipboardFixture',{value:fixture});
  Object.defineProperty(navigator,'clipboard',{configurable:true,value:{readText:async()=>{fixture.reads++;if(fixture.mode==='denied')throw new DOMException('Denied','NotAllowedError');return fixture.value;}}});
 });
 const link='https://s.shopee.co.th/fixtureA',rows:any[]=[],writes:any[]=[];
 let uncertain=false;
 await page.route('**/api/saved-products',async r=>{
  const p=r.request().postDataJSON();
  if(p.action==='save'){
   writes.push(p);expect(Object.keys(p).sort()).toEqual(['action','requestId','scope','url']);expect(['VEHICLE','PERSONAL']).toContain(p.scope);
   if(!rows.some(i=>i.url===p.url))rows.push({id:p.requestId,url:p.url,title:null,category:null,scope:p.scope,revision:1,createdAt:'2026-12-12T00:00:00Z',clickCount:0,purchaseCount:0,lastPurchase:null});
   if(uncertain){uncertain=false;return r.fulfill({status:503,json:{error:'saved_products_unavailable'}});}
  }
  await r.fulfill({json:{status:'ready',items:rows}});
 });
 await page.goto('/');
 const home=page.getByRole('region',{name:'บันทึกสินค้าด่วน'}),quick=home.getByRole('button',{name:'บันทึกสินค้าจากลิงก์ที่คัดลอก'});
 await expect(quick).toBeEnabled();
 const reads=()=>page.evaluate(()=>((window as any).__clipboardFixture).reads);
 const change=(value:string,mode='ok')=>page.evaluate(({value,mode})=>Object.assign((window as any).__clipboardFixture,{value,mode}),{value,mode});
 expect(await reads()).toBe(0);expect(writes).toHaveLength(0);
 const destination=home.getByRole('group',{name:'เลือกประเภทก่อนบันทึก'});
 const choose=async(name:'เกี่ยวกับรถ'|'สินค้าส่วนตัว')=>{await expect(destination).toBeVisible();await destination.getByRole('button',{name,exact:true}).click();};
 await quick.click();await expect(destination).toBeVisible();expect(writes).toHaveLength(0);
 await destination.getByRole('button',{name:'ยกเลิก'}).click();await expect(destination).toHaveCount(0);expect(writes).toHaveLength(0);
 await quick.click();await expect(destination).toBeVisible();expect(writes).toHaveLength(0);await choose('สินค้าส่วนตัว');await expect(home.getByText('บันทึกแล้ว',{exact:true})).toBeVisible();
 expect(await reads()).toBe(2);expect(writes[0].url).toBe(link);expect(writes[0].scope).toBe('PERSONAL');expect(rows).toHaveLength(1);
 await quick.click();await choose('สินค้าส่วนตัว');await expect(home.getByText('บันทึกแล้ว',{exact:true})).toBeVisible();expect(rows).toHaveLength(1);
 await change('ข้อความส่วนตัว https://evil.example/private');await quick.click();await expect(home.getByText(/ไม่พบลิงก์ Shopee/)).toBeVisible();expect(writes).toHaveLength(2);
 await change(link+' https://s.lazada.co.th/another');await quick.click();await expect(home.getByText(/ไม่พบลิงก์ Shopee/)).toBeVisible();expect(writes).toHaveLength(2);
 await change('do not read','denied');await quick.click();await expect(home.getByText(/อ่านลิงก์ที่คัดลอกไม่ได้/)).toBeVisible();expect(writes).toHaveLength(2);await expect(home.getByLabel('วางลิงก์สินค้า')).toBeVisible();
 await home.getByLabel('วางลิงก์สินค้า').fill(link);await home.getByRole('button',{name:'บันทึกสินค้า',exact:true}).click();await expect(destination).toBeVisible();expect(writes).toHaveLength(2);await choose('สินค้าส่วนตัว');await expect(home.getByText('บันทึกแล้ว',{exact:true})).toBeVisible();expect(rows).toHaveLength(1);
 await change('https://s.lazada.co.th/fixtureB');uncertain=true;await quick.click();await expect(destination).toBeVisible();expect(writes).toHaveLength(3);await choose('เกี่ยวกับรถ');
 await expect(home.getByRole('button',{name:'ลองคำขอเดิม'})).toBeVisible();const request=writes.at(-1).requestId;
 await expect(quick).toBeDisabled();await home.getByRole('button',{name:'ลองคำขอเดิม'}).click();await expect(home.getByText('บันทึกแล้ว',{exact:true})).toBeVisible();expect(writes.at(-1).requestId).toBe(request);expect(rows).toHaveLength(2);
 expect(writes.at(-1).scope).toBe('VEHICLE');
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveCount(1);
 const scopes=page.getByRole('group',{name:'พื้นที่จัดเก็บสินค้า'});
 await scopes.getByRole('button',{name:'สินค้าส่วนตัว',exact:true}).click();await expect(page.getByRole('link',{name:'ซื้อซ้ำ'})).toHaveAttribute('href',link);
 expect(await reads()).toBe(7);
});


test('A11 deliberate reorder resolves latest central destination with visible original choice',async({page,context})=>{
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'saved-fixture',providers:['google']}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000101',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });

 const item={id:'a1100000-0000-4000-8000-000000000111',url:'https://shopee.co.th/product/123/456',title:'Synthetic recurring product',category:null,scope:'VEHICLE',revision:1,createdAt:'2026-12-12T00:00:00Z',clickCount:0,purchaseCount:0,lastPurchase:null,affiliateAvailable:false};
 const central='https://s.shopee.co.th/fixture_reorder';
 let eligible=true;let requests:any[]=[];
 await context.route('https://shopee.co.th/**',r=>r.fulfill({body:'original fixture'}));
 await context.route('https://s.shopee.co.th/**',r=>r.fulfill({body:'affiliate fixture'}));
 await page.route('**/api/saved-products',async r=>{
  const p=r.request().postDataJSON();requests.push(p);
  const result:any={status:'ready',items:[item]};
  if(p.action==='click'){item.clickCount++;result.reorder={originalUrl:item.url,effectiveUrl:eligible&&!p.preferOriginal?central:item.url,source:eligible&&!p.preferOriginal?'AFFILIATE':'ORIGINAL',disclosure:eligible&&!p.preferOriginal?'fixture disclosure':null};}
  await r.fulfill({json:result});
 });
 await page.goto('/');
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 const reorder=page.getByRole('link',{name:'ซื้อซ้ำ',exact:true});
 await expect(reorder).toHaveAttribute('href',item.url);
 await expect(page.getByText(/ปุ่มซื้อซ้ำอาจเปิดผ่านลิงก์ Affiliate/)).toBeVisible();
 const open=async(link:any,expected:string)=>{
  const event=context.waitForEvent('page');await link.click();const popup=await event;await popup.waitForURL(expected);await popup.close();
 };
 await open(reorder,central);
 expect(requests.filter(p=>p.action==='click').at(-1).preferOriginal).toBe(false);
 await open(page.getByRole('link',{name:'เปิดลิงก์ต้นฉบับ',exact:true}),item.url);
 expect(requests.filter(p=>p.action==='click').at(-1).preferOriginal).toBe(true);
 eligible=false;await open(reorder,item.url);
 await expect(page.getByText(/ยืนยันซื้อ 0 ครั้ง/)).toBeVisible();
});
