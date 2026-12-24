import {test,expect} from '@playwright/test';
test('save first via share worker, recover request, name and organize compact rows',async({page})=>{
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

 const link='https://shopee.co.th/product/123/456',rows:any[]=[];let first=true;let rid='';
 await page.route('**/api/saved-products',async r=>{const p=r.request().postDataJSON();
 if(p.action==='save'){if(first){first=false;rid=p.requestId;rows.push({id:rid,url:p.url,title:null,category:null,scope:p.scope,revision:1,createdAt:'2026-12-12T00:00:00Z',clickCount:0,purchaseCount:2,lastPurchase:null});return r.fulfill({status:503,json:{error:'saved_products_unavailable'}});}expect(p.requestId).toBe(rid);}
 if(p.action==='edit'){const i=rows.find(x=>x.id===p.id);expect(i.revision).toBe(p.expectedRevision);Object.assign(i,{title:p.title,category:p.category,scope:p.scope,revision:i.revision+1,...(p.url?{url:p.url,affiliateAvailable:false}:{})});}
 if(p.action==='confirmPurchase'){const i=rows.find(x=>x.id===p.id);expect(p.privatePurchasePriceThb).toBe('250.50');i.privatePurchaseHistory=[{id:p.requestId,amountThb:'250.50',occurredAt:'2026-12-14T00:00:00Z'}];i.purchaseCount++;}
 await r.fulfill({json:{status:'ready',items:rows,publicSubmissions:[],autoIntakeEnabled:true,autoIntakeHistoryEnabled:false,autoPublicSubmissions:[]}});});
 await page.goto('/');await expect.poll(()=>page.evaluate(()=>Boolean(navigator.serviceWorker.controller))).toBe(true);
 await page.evaluate(url=>{const f=document.createElement('form');f.method='POST';f.action='/share-product';const input=document.createElement('input');input.name='text';input.value='สินค้าทดสอบ '+url;f.append(input);document.body.append(f);f.submit();},link);
 await expect(page.getByLabel('วางลิงก์สินค้า')).toHaveValue(link);expect(new URL(page.url()).hash).toBe('');
 await page.getByRole('button',{name:'บันทึกสินค้า',exact:true}).click();await page.getByRole('button',{name:'ลองคำขอเดิม'}).click();
 const naming=page.getByRole('form',{name:'ตั้งชื่อหลังบันทึกสินค้า'});await expect(naming).toBeVisible();expect(rows).toHaveLength(1);
 await expect(page.getByRole('button',{name:'เสนอสินค้าสาธารณะให้ระบบจัดทำลิงก์'})).toHaveCount(0);
 await expect(page.getByRole('form',{name:'ยืนยันการส่งรายการสาธารณะ'})).toHaveCount(0);
 await naming.getByLabel('ชื่อสินค้า').fill('ไฟฉายทดสอบ');await naming.getByRole('button',{name:'บันทึกชื่อ'}).click();
 const reorder=page.getByRole('link',{name:'ซื้อซ้ำ ไฟฉายทดสอบ'});await expect(reorder).toHaveAttribute('href',link);
 await expect(page.getByText(link,{exact:true})).toHaveCount(0);await expect(page.getByText(/ยืนยันซื้อ 2 ครั้ง/)).toHaveCount(0);await expect(page.getByRole('group',{name:'เลือกประเภทก่อนบันทึก'})).toHaveCount(0);
 await page.getByRole('button',{name:'แก้ไข ไฟฉายทดสอบ'}).click();await expect(page.getByLabel('หมวดหมู่ (ไม่บังคับ)',{exact:true})).toHaveCount(0);await page.getByLabel('เลือกหมวดหมู่ที่แนะนำ').selectOption('other');await page.getByLabel('หมวดหมู่ (ไม่บังคับ)').fill('งานอดิเรก');await page.getByRole('button',{name:'บันทึกการแก้ไข'}).click();
 await expect(page.getByRole('button',{name:'แก้ไข ไฟฉายทดสอบ'})).toBeEnabled();expect(rows[0].id).toBe(rid);expect(rows[0].purchaseCount).toBe(2);expect(rows[0].url).toBe(link);
 await page.getByRole('button',{name:'แก้ไข ไฟฉายทดสอบ'}).click();
 await expect(page.getByLabel('ลิงก์สินค้า',{exact:true})).toHaveValue(link);
 await page.getByLabel('ลิงก์สินค้า',{exact:true}).fill('https://evil.example/invalid');
 await page.getByRole('button',{name:'บันทึกการแก้ไข'}).click();
 await expect(page.getByText('กรุณาระบุลิงก์ Shopee หรือ Lazada ที่ถูกต้อง')).toBeVisible();expect(rows[0].url).toBe(link);
 await page.getByRole('button',{name:'ยกเลิก',exact:true}).click();
 await page.getByRole('button',{name:'แก้ไข ไฟฉายทดสอบ'}).click();
 const next='https://s.lazada.co.th/fixtureReplacement';
 await page.evaluate(url=>{Object.defineProperty(navigator,'clipboard',{configurable:true,value:{readText:async()=>url}});},next);
 await page.getByRole('button',{name:'ใช้ลิงก์ที่คัดลอก'}).click();
 await expect(page.getByLabel('ลิงก์สินค้า',{exact:true})).toHaveValue(next);expect(rows[0].url).toBe(link);
 await page.getByRole('button',{name:'บันทึกการแก้ไข'}).click();
 await expect(reorder).toHaveAttribute('href',next);expect(rows).toHaveLength(1);expect(rows[0].id).toBe(rid);expect(rows[0].purchaseCount).toBe(2);expect(rows[0].category).toBe('งานอดิเรก');
 await page.getByRole('button',{name:'แก้ไข ไฟฉายทดสอบ'}).click();await page.getByText('ตัวเลือกเพิ่มเติม',{exact:true}).click();await page.getByLabel('ราคาที่ซื้อจริง (บาท ไม่บังคับ)').fill('250.50');page.once('dialog',d=>d.accept());await page.getByRole('button',{name:'ซื้อแล้ว',exact:true}).click();await expect(page.getByRole('button',{name:'แก้ไข ไฟฉายทดสอบ'})).toBeEnabled();
 await page.getByRole('button',{name:'แก้ไข ไฟฉายทดสอบ'}).click();await page.getByText('ตัวเลือกเพิ่มเติม',{exact:true}).click();await expect(page.getByLabel('ประวัติราคาที่ซื้อส่วนตัว')).toContainText('250.50');await page.getByRole('button',{name:'ยกเลิก',exact:true}).click();
 rows.push({...rows[0],id:'other',title:'น้ำมันเครื่อง',category:'รถยนต์',scope:'VEHICLE',url:'https://shopee.co.th/product/123/789'});
 await page.getByRole('button',{name:'จัดการข้อมูล'}).click();await page.getByRole('button',{name:'โหลดใหม่'}).click();
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ น้ำมันเครื่อง'})).toBeVisible();
 await page.getByLabel('หมวดหมู่สินค้า').selectOption('category:งานอดิเรก');await expect(reorder).toBeVisible();await expect(page.getByRole('link',{name:'ซื้อซ้ำ น้ำมันเครื่อง'})).toHaveCount(0);
 await page.getByLabel('หมวดหมู่สินค้า').selectOption('all');await page.getByRole('button',{name:'ค้นหาสินค้า',exact:true}).click();await page.getByLabel('ค้นหาสินค้าที่บันทึก').fill('น้ำมัน');await expect(reorder).toHaveCount(0);await expect(page.getByRole('link',{name:'ซื้อซ้ำ น้ำมันเครื่อง'})).toBeVisible();
 await page.setViewportSize({width:360,height:780});await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 const m=await (await page.request.get('/manifest.webmanifest')).json();expect(m.share_target.method).toBe('POST');
});
test('clipboard one action, duplicate legacy scope, fallback and uncertain retry',async({page})=>{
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

 const link='https://s.shopee.co.th/fixtureA',rows:any[]=[],writes:any[]=[];let uncertain=false;
 await page.route('**/api/saved-products',async r=>{const p=r.request().postDataJSON();
 if(p.action==='save'){writes.push(p);expect(Object.keys(p).sort()).toEqual(['action','requestId','scope','url']);const prior=rows.find(i=>i.url===p.url);
 if(prior&&prior.scope!==p.scope)return r.fulfill({status:409,json:{error:'saved_product_conflict'}});
 if(!prior)rows.push({id:p.requestId,url:p.url,title:null,category:null,scope:p.scope,revision:1,createdAt:'2026-12-12T00:00:00Z',clickCount:0,purchaseCount:0,lastPurchase:null});
 if(uncertain){uncertain=false;return r.fulfill({status:503,json:{error:'saved_products_unavailable'}});}}
 await r.fulfill({json:{status:'ready',items:rows}});});
 await page.goto('/');
 const footer=page.locator('footer');
 await expect(footer.getByRole('button',{name:'หน้าหลัก',exact:true})).toHaveCount(1);
 await expect(footer.getByRole('button',{name:'สินค้าที่บันทึก',exact:true})).toHaveCount(1);
 await expect(footer.locator('button')).toHaveCount(4);
 await expect(footer.getByRole('button',{name:/เพิ่มสินค้า|บันทึกสินค้า/})).toHaveCount(0);
 await page.setViewportSize({width:360,height:780});await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 await footer.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 const home=page.getByRole('region',{name:'สินค้าที่บันทึก',exact:true});
 const quick=home.getByRole('button',{name:'เพิ่มสินค้า',exact:true});
 await expect(home.getByRole('heading',{name:'บันทึกไว้ ซื้อซ้ำง่ายขึ้น'})).toBeVisible();
 await home.getByRole('button',{name:'อ่านเพิ่มเติม'}).click();
 await expect(home.getByText(/อาจได้รับค่าคอมมิชชัน/)).toBeVisible();
 await expect(quick).toBeVisible();
 await expect(footer.locator('button')).toHaveCount(4);
 const reads=()=>page.evaluate(()=>((window as any).__clipboardFixture).reads);
 const change=(value:string,mode='ok')=>page.evaluate(({value,mode})=>Object.assign((window as any).__clipboardFixture,{value,mode}),{value,mode});
 const later=()=>home.getByRole('button',{name:'ไว้ภายหลัง'}).click();
 expect(await reads()).toBe(0);expect(writes).toHaveLength(0);await quick.click();await expect(home.getByRole('form',{name:'ตั้งชื่อหลังบันทึกสินค้า'})).toBeVisible();expect(writes).toHaveLength(1);expect(writes[0].url).toBe(link);await later();
 await quick.click();await expect(home.getByText('บันทึกแล้ว',{exact:true})).toBeVisible();expect(rows).toHaveLength(1);await later();
 await change('ข้อความส่วนตัว https://evil.example/private');await quick.click();await expect(home.getByText(/ไม่พบลิงก์ Shopee/)).toBeVisible();expect(writes).toHaveLength(2);await expect(home.getByLabel('วางลิงก์สินค้า')).toBeVisible();await home.getByRole('button',{name:'ยกเลิก'}).click();await expect(home.getByLabel('วางลิงก์สินค้า')).toHaveCount(0);await expect(quick).toBeVisible();
 await change(link+' https://s.lazada.co.th/another');await quick.click();await expect(home.getByText(/ไม่พบลิงก์ Shopee/)).toBeVisible();expect(writes).toHaveLength(2);
 await change('do not read','denied');await quick.click();await expect(home.getByText(/อ่านลิงก์ที่คัดลอกไม่ได้/)).toBeVisible();await home.getByLabel('วางลิงก์สินค้า').fill(link);await home.getByRole('button',{name:'บันทึกสินค้า',exact:true}).click();await expect(home.getByText('บันทึกแล้ว',{exact:true})).toBeVisible();await later();
 await change('https://s.lazada.co.th/fixtureB');uncertain=true;await quick.click();await expect(home.getByRole('button',{name:'ลองคำขอเดิม'})).toBeVisible();const request=writes.at(-1).requestId;await home.getByRole('button',{name:'ลองคำขอเดิม'}).click();await expect(home.getByText('บันทึกแล้ว',{exact:true})).toBeVisible();expect(writes.at(-1).requestId).toBe(request);expect(rows).toHaveLength(2);await later();
 const legacy='https://shopee.co.th/product/123/999';rows.push({...rows[0],id:'legacy',url:legacy,scope:'VEHICLE',title:'สินค้าเดิม'});await change(legacy);await quick.click();await expect(home.getByText('บันทึกแล้ว',{exact:true})).toBeVisible();expect(rows).toHaveLength(3);expect(rows[2].scope).toBe('VEHICLE');
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ สินค้าเดิม'})).toBeVisible();await expect(page.getByRole('link',{name:'ซื้อซ้ำ สินค้าที่ยังไม่มีชื่อ'})).toHaveCount(2);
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
 const alternate='https://s.shopee.co.th/fixture_comparison';
 let eligible=true,bound=false;let requests:any[]=[];
 await context.route('https://shopee.co.th/**',r=>r.fulfill({body:'original fixture'}));
 await context.route('https://s.shopee.co.th/**',r=>r.fulfill({body:'affiliate fixture'}));
 await page.route('**/api/saved-products',async r=>{
  const p=r.request().postDataJSON();requests.push(p);
  const result:any={status:'ready',items:[{...item,compareAvailable:eligible,affiliateAvailable:eligible,affiliateBound:bound}]};
  if(p.action==='compare')result.comparison=eligible?{group:'ของใช้',basis:'Synthetic reviewed size',original:{title:item.title,brand:'Fixture A',specification:'Same size'},alternatives:[{offerId:'fixture-alt',title:'Synthetic alternative',brand:'Fixture B',specification:'Same size'}]}:null;
  if(p.action==='compareOpen')result.comparison={destination:alternate,disclosure:'fixture disclosure'};
  if(p.action==='click'){item.clickCount++;result.reorder={originalUrl:item.url,effectiveUrl:eligible&&!p.preferOriginal?central:item.url,source:eligible&&!p.preferOriginal?'AFFILIATE':'ORIGINAL',disclosure:eligible&&!p.preferOriginal?'fixture disclosure':null};}
  await r.fulfill({json:result});
 });
 await page.goto('/');
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 const reorder=page.getByRole('link',{name:/^ซื้อซ้ำ(?:ผ่าน Affiliate)? Synthetic recurring product$/});
 await expect(reorder).toHaveAttribute('href',item.url);
 const row=page.locator('article').filter({has:reorder});
 await expect(row).toHaveAttribute('data-affiliate-ready','true');
 await expect(row).toHaveClass(/border-l-primary/);
 await expect(row).toHaveClass(/bg-accent/);
 await expect(row.getByText('ซื้อซ้ำผ่าน Affiliate',{exact:true})).toBeVisible();
 await expect(reorder).toHaveAccessibleName('ซื้อซ้ำผ่าน Affiliate Synthetic recurring product');
 await page.getByRole('button',{name:'อ่านเพิ่มเติม'}).click();
 await expect(page.getByText(/อาจได้รับค่าคอมมิชชัน/)).toBeVisible();
 const open=async(link:any,expected:string)=>{
  const event=context.waitForEvent('page');await link.click();const popup=await event;await popup.waitForURL(expected);await popup.close();
 };
 await page.getByRole('button',{name:'เปรียบเทียบ Synthetic recurring product'}).click();
 const comparePanel=page.getByRole('region',{name:'เปรียบเทียบสินค้า'});
 await expect(comparePanel.getByText('Synthetic alternative',{exact:true})).toBeVisible();
 expect(requests.filter(p=>p.action==='click')).toHaveLength(0);
 const alternativePopup=context.waitForEvent('page');await comparePanel.getByRole('button',{name:'เลือกสินค้านี้'}).click();const alt=await alternativePopup;await alt.waitForURL(alternate);await alt.close();
 await comparePanel.getByRole('button',{name:'ปิด',exact:true}).click();
 await open(reorder,central);
 expect(requests.filter(p=>p.action==='click').at(-1).preferOriginal).toBe(false);
 await page.getByRole('button',{name:'แก้ไข Synthetic recurring product'}).click();
 await page.getByText('ตัวเลือกเพิ่มเติม',{exact:true}).click();
 await open(page.getByRole('link',{name:'เปิดลิงก์ต้นฉบับ',exact:true}),item.url);
 await page.getByRole('button',{name:'ยกเลิก',exact:true}).click();
 expect(requests.filter(p=>p.action==='click').at(-1).preferOriginal).toBe(true);
 eligible=false;await open(reorder,item.url);
 await expect(row).not.toHaveAttribute('data-affiliate-ready','true');
 await expect(row.getByText('ซื้อซ้ำผ่าน Affiliate',{exact:true})).toHaveCount(0);
 await expect(row).not.toHaveClass(/bg-accent/);
 await expect(reorder).toHaveAccessibleName('ซื้อซ้ำ Synthetic recurring product');
 bound=true;
 await open(reorder,item.url);
 await expect(row.getByText('ผูก Affiliate แล้ว',{exact:true})).toBeVisible();
 await expect(row).toHaveClass(/bg-accent/);
 await expect(row).not.toHaveAttribute('data-affiliate-ready','true');
 await expect(reorder).toHaveAccessibleName('ซื้อซ้ำ Synthetic recurring product');
 await expect(page.getByRole('button',{name:'เปรียบเทียบ Synthetic recurring product'})).toHaveCount(0);
 // A blocked popup is a transport condition, not a change of Affiliate eligibility.
 eligible=true;
 await page.evaluate(()=>{window.open=()=>null;});
 await reorder.click();await page.waitForURL(central);
 expect(requests.filter(p=>p.action==='click').at(-1).preferOriginal).toBe(false);
 await expect(page.getByText(/ยืนยันซื้อ 0 ครั้ง/)).toHaveCount(0);
});

test('persistent category contract: empty category, icon, assignment, rename, detach and readback',async({page})=>{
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


 const categories:any[]=[];
 const item:any={id:'a1000000-0000-4000-8000-000000000099',url:'https://shopee.co.th/product/123/456',title:'น้ำมันเครื่อง',category:null,categoryId:null,scope:'VEHICLE',revision:1,createdAt:'2026-12-12T00:00:00Z',clickCount:2,purchaseCount:1,lastPurchase:null};
 const ownedVehicles=[{periodId:'fixture-owner-period',title:'รถทดสอบ'}];
 const calls:any[]=[];let uncertain=true;
 await page.route('**/api/saved-products',async r=>{
 const p=r.request().postDataJSON();calls.push(p);
 if(p.action==='categoryCreate'){if(!categories.some(c=>c.id===p.requestId))categories.push({id:p.requestId,name:p.name,iconKey:p.iconKey,revision:1});if(uncertain){uncertain=false;return r.fulfill({status:503,json:{error:'saved_products_unavailable'}});}}
 if(p.action==='edit'){const c=categories.find(c=>c.name===p.category);Object.assign(item,{title:p.title,category:c?.name??null,categoryId:c?.id??null,revision:item.revision+1});}
 if(p.action==='categoryEdit'){const c=categories.find(c=>c.id===p.id);expect(c.revision).toBe(p.expectedRevision);Object.assign(c,{name:p.name,iconKey:p.iconKey,revision:c.revision+1});if(item.categoryId===c.id){item.category=c.name;item.revision++;}}
 if(p.action==='categoryRemove'){const c=categories.find(c=>c.id===p.id);expect(c.revision).toBe(p.expectedRevision);categories.splice(categories.indexOf(c),1);if(item.categoryId===p.id){item.category=null;item.categoryId=null;item.revision++;}}
 if(p.action==='vehicleAssociation'){expect(item.revision).toBe(p.expectedRevision);Object.assign(item,{vehiclePeriodId:p.periodId,revision:item.revision+1});}
 await r.fulfill({json:{status:'ready',items:[item],categories,ownedVehicles}});
 });
 await page.goto('/');await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 await page.getByRole('button',{name:'จัดการหมวดหมู่',exact:true}).click();
 const panel=page.getByRole('region',{name:'จัดการหมวดหมู่ส่วนตัว'});
 await panel.getByRole('button',{name:'สร้างหมวดหมู่'}).click();let form=panel.getByRole('form',{name:'ข้อมูลหมวดหมู่'});
 await expect(form.getByLabel('ชื่อหมวดหมู่',{exact:true})).toHaveCount(0);await form.getByLabel('เลือกชื่อหมวดหมู่').selectOption('category:การเกษตร');await expect(form.getByLabel('ชื่อหมวดหมู่',{exact:true})).toHaveCount(0);await form.getByLabel('เลือกชื่อหมวดหมู่').selectOption('other');await form.getByLabel('ชื่อหมวดหมู่',{exact:true}).fill('บำรุงรักษา');await form.getByRole('button',{name:'รถยนต์',exact:true}).click();await form.getByRole('button',{name:'บันทึกหมวดหมู่'}).click();
 await page.getByRole('button',{name:'ตรวจรายการล่าสุด'}).click();await expect(panel.getByRole('button',{name:'แก้ไขหมวดหมู่ บำรุงรักษา'})).toBeVisible();expect(categories).toHaveLength(1);expect(categories[0].iconKey).toBe('car');
 await page.getByLabel('หมวดหมู่สินค้า').selectOption('category:บำรุงรักษา');await expect(page.getByRole('link',{name:'ซื้อซ้ำ น้ำมันเครื่อง'})).toHaveCount(0);
 await page.getByLabel('หมวดหมู่สินค้า').selectOption('all');await page.getByRole('button',{name:'แก้ไข น้ำมันเครื่อง'}).click();
 await page.getByLabel('เลือกหมวดหมู่ที่แนะนำ').selectOption('category:บำรุงรักษา');await page.getByRole('button',{name:'บันทึกการแก้ไข'}).click();
 await expect(page.getByRole('button',{name:'แก้ไข น้ำมันเครื่อง'})).toBeEnabled();expect(item.categoryId).toBe(categories[0].id);
 await page.reload();await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 await page.getByRole('button',{name:'จัดการหมวดหมู่',exact:true}).click();
 await panel.getByRole('button',{name:'แก้ไขหมวดหมู่ บำรุงรักษา'}).click();form=panel.getByRole('form',{name:'ข้อมูลหมวดหมู่'});
 await expect(form.getByRole('button',{name:'รถยนต์',exact:true})).toHaveAttribute('aria-pressed','true');await form.getByLabel('เลือกชื่อหมวดหมู่').selectOption('other');await form.getByLabel('ชื่อหมวดหมู่',{exact:true}).fill('อะไหล่');await form.getByRole('button',{name:'บันทึกหมวดหมู่'}).click();
 await panel.getByRole('button',{name:'แก้ไขหมวดหมู่ อะไหล่'}).click();
 page.once('dialog',d=>d.accept());await panel.getByRole('button',{name:'ลบหมวดหมู่'}).click();
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ น้ำมันเครื่อง'})).toBeVisible();await expect(panel.getByRole('button',{name:'แก้ไขหมวดหมู่ อะไหล่'})).toHaveCount(0);
 expect(item.categoryId).toBeNull();expect(item.url).toBe('https://shopee.co.th/product/123/456');expect(item.clickCount).toBe(2);expect(item.purchaseCount).toBe(1);
 await page.getByRole('button',{name:'แก้ไข น้ำมันเครื่อง'}).click();
 await page.getByLabel('ผูกกับรถ (ไม่บังคับ)').selectOption('fixture-owner-period');
 await expect(page.getByLabel('ผูกกับรถ (ไม่บังคับ)')).toHaveCount(0);
 expect(item.vehiclePeriodId).toBe('fixture-owner-period');
 await page.getByRole('button',{name:'แก้ไข น้ำมันเครื่อง'}).click();
 await expect(page.getByLabel('ผูกกับรถ (ไม่บังคับ)')).toHaveValue('fixture-owner-period');
 await page.getByLabel('ผูกกับรถ (ไม่บังคับ)').selectOption('');
 await expect(page.getByLabel('ผูกกับรถ (ไม่บังคับ)')).toHaveCount(0);
 expect(item.vehiclePeriodId).toBeNull();
 expect(calls.filter(p=>p.action==='categoryCreate')).toHaveLength(1);
 await panel.getByRole('button',{name:'สร้างหมวดหมู่'}).click();form=panel.getByRole('form',{name:'ข้อมูลหมวดหมู่'});
 const preset=form.getByLabel('เลือกชื่อหมวดหมู่');
 const auto=form.getByRole('button',{name:'อัตโนมัติ (ตามหมวดหมู่)',exact:true});
 await preset.selectOption('category:คอมพิวเตอร์และอุปกรณ์ไอที');
 await expect(auto).toHaveAttribute('aria-pressed','true');
 await expect(auto.locator('svg.lucide-monitor')).toBeVisible();
 await expect(form.getByRole('button',{name:'โทรศัพท์มือถือ',exact:true})).toBeVisible();
 await expect(form.getByRole('button',{name:'การเกษตร',exact:true})).toBeVisible();
 await expect(form.getByRole('button',{name:'สุขภาพ',exact:true})).toBeVisible();
 await expect(form.getByRole('button',{name:'ทั่วไป (กล่อง)',exact:true})).toBeVisible();
 await expect(form.locator('fieldset button')).toHaveCount(19);
 await preset.selectOption('category:โทรศัพท์และอุปกรณ์มือถือ');
 await expect(auto.locator('svg.lucide-smartphone')).toBeVisible();
 await expect(form.getByLabel('ชื่อหมวดหมู่',{exact:true})).toHaveCount(0);
 await form.getByRole('button',{name:'บันทึกหมวดหมู่'}).click();
 await expect(panel.getByRole('button',{name:'แก้ไขหมวดหมู่ โทรศัพท์และอุปกรณ์มือถือ'})).toBeVisible();
 expect(categories[0].iconKey).toBe('package');
 await page.getByRole('button',{name:'แก้ไข น้ำมันเครื่อง'}).click();
 await page.getByLabel('เลือกหมวดหมู่ที่แนะนำ').selectOption('category:โทรศัพท์และอุปกรณ์มือถือ');
 await page.getByRole('button',{name:'บันทึกการแก้ไข'}).click();
 const row=page.getByRole('link',{name:'ซื้อซ้ำ น้ำมันเครื่อง'});
 await expect(row.locator('svg.lucide-smartphone')).toBeVisible();
 await panel.getByRole('button',{name:'แก้ไขหมวดหมู่ โทรศัพท์และอุปกรณ์มือถือ'}).click();
 form=panel.getByRole('form',{name:'ข้อมูลหมวดหมู่'});
 await form.getByRole('button',{name:'เครื่องเสียง',exact:true}).click();
 await form.getByRole('button',{name:'บันทึกหมวดหมู่'}).click();
 await expect(row.locator('svg.lucide-headphones')).toBeVisible();
 expect(categories[0].iconKey).toBe('headphones');
 await page.reload();await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 await expect(page.getByRole('link',{name:'ซื้อซ้ำ น้ำมันเครื่อง'}).locator('svg.lucide-headphones')).toBeVisible();
});


test('UX08 private discovery uses owner-confirmed purchases, combined current-vehicle filters and no writes',async({page})=>{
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

 const base={scope:'UNCLASSIFIED',revision:1,category:'ดูแลรถ',purchaseCount:0,lastPurchase:null,clickCount:0};
 const item=(id:string,title:string,createdAt:string,vehiclePeriodId:string|null,purchaseCount:number,lastPurchase:string|null,clickCount:number,category='ดูแลรถ')=>({...base,id,title,createdAt,vehiclePeriodId,purchaseCount,lastPurchase,clickCount,category,url:'https://shopee.co.th/product/123/'+id});
 const rows=[
  item('101','Café click only','2026-12-14T00:00:00Z','period-a',0,null,99),
  item('102','น้ำมันเครื่อง','2026-12-10T00:00:00Z','period-a',4,'2026-12-11T00:00:00Z',1),
  item('103','กรองน้ำมัน','2026-12-12T00:00:00Z','period-b',1,'2026-12-13T00:00:00Z',2),
  item('104','ไฟฉาย','2026-12-13T00:00:00Z',null,0,null,3,'ของใช้')
 ];
 const calls:any[]=[];
 await page.route('**/api/saved-products',async r=>{calls.push(r.request().postDataJSON());await r.fulfill({json:{status:'ready',items:rows,categories:[]}});});
 await page.goto('/');await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 const panel=page.getByRole('region',{name:'สินค้าที่บันทึก',exact:true});
 const links=panel.getByRole('link',{name:/^ซื้อซ้ำ /});
 const names=()=>links.evaluateAll(es=>es.map(e=>e.getAttribute('aria-label')));
 const category=panel.getByLabel('หมวดหมู่สินค้า');
 const searchButton=panel.getByRole('button',{name:'ค้นหาสินค้า',exact:true});
 const readMore=panel.getByRole('button',{name:'อ่านเพิ่มเติม',exact:true});
 await expect(readMore).toBeVisible();
 await expect(panel.getByText(/อาจได้รับค่าคอมมิชชัน/)).toHaveCount(0);
 await readMore.click();
 await expect(panel.getByText(/อาจได้รับค่าคอมมิชชัน/)).toBeVisible();
 await panel.getByRole('button',{name:'ซ่อนรายละเอียด',exact:true}).click();
 await expect(panel.getByText(/อาจได้รับค่าคอมมิชชัน/)).toHaveCount(0);
 await expect(searchButton).toBeVisible();
 await expect(panel.getByLabel('ค้นหาสินค้าที่บันทึก')).toHaveCount(0);
 await searchButton.click();
 const query=panel.getByLabel('ค้นหาสินค้าที่บันทึก');
 await expect(query).toBeVisible();
 await expect(links).toHaveCount(4);
 // Confirmed purchase facts rank first by lastPurchase; saved-only items remain visible and follow by saved time.
 expect(await names()).toEqual(['ซื้อซ้ำ กรองน้ำมัน','ซื้อซ้ำ น้ำมันเครื่อง','ซื้อซ้ำ Café click only','ซื้อซ้ำ ไฟฉาย']);
 await expect(panel.getByLabel('กรองสินค้าตามรถ')).toHaveCount(0);
 await expect(panel.getByLabel('จัดเรียงสินค้าที่บันทึก')).toHaveCount(0);
 await expect(panel.getByRole('button',{name:'ล้างตัวกรองและการจัดเรียง'})).toHaveCount(0);
 const requestsBefore=calls.length;
 await category.selectOption('category:ของใช้');await expect(links).toHaveCount(1);await expect(links.first()).toHaveAttribute('aria-label','ซื้อซ้ำ ไฟฉาย');
 await query.fill('CAFE\u0301');await expect(links).toHaveCount(0);
 await category.selectOption('all');await expect(links).toHaveCount(1);
 await query.fill('CAFE\u0301');await expect(links).toHaveCount(1);await expect(links.first()).toHaveAttribute('aria-label','ซื้อซ้ำ Café click only');
 await query.fill('');await expect(links).toHaveCount(4);
 expect(calls).toHaveLength(requestsBefore);expect(calls.every(c=>c.action==='list')).toBe(true);
 await page.setViewportSize({width:360,height:780});await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 const searchBox=await query.boundingBox(),categoryBox=await category.boundingBox();
 expect(searchBox).not.toBeNull();expect(categoryBox).not.toBeNull();
 expect(searchBox!.height).toBeLessThanOrEqual(40);expect(categoryBox!.height).toBeLessThanOrEqual(40);
 expect(searchBox!.x+searchBox!.width).toBeLessThanOrEqual(categoryBox!.x+1);
 await panel.getByRole('button',{name:'ปิดช่องค้นหา'}).click();
 await expect(panel.getByLabel('ค้นหาสินค้าที่บันทึก')).toHaveCount(0);
 await expect(panel.getByRole('button',{name:'ค้นหาสินค้า',exact:true})).toBeVisible();

});

test('#138 owner replaces an incomplete link on the same saved product',async({page})=>{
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

 const item={id:'a1100000-0000-4000-8000-000000000111',url:'https://th.shp.ee/fixtureRepair',title:'สินค้าทดสอบ',scope:'UNCLASSIFIED',revision:1,createdAt:'2026-12-12T00:00:00Z',clickCount:0,purchaseCount:0,lastPurchase:null,linkIncomplete:true};
 const newUrl='https://shopee.co.th/product/12345/123456789';
 let edits=0;
 await page.route('**/api/saved-products',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='edit'){expect(p.id).toBe(item.id);expect(p.url).toBe(newUrl);edits++;item.url=newUrl;item.revision++;item.linkIncomplete=false;}
  return r.fulfill({json:{status:'ready',items:[item]}});
 });
 await page.goto('/');
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 const row=page.locator('article').filter({hasText:'สินค้าทดสอบ'});
 await expect(row.getByText('ลิงก์ไม่สมบูรณ์',{exact:true})).toBeVisible();
 await expect(row.getByRole('link',{name:/ซื้อซ้ำ/})).toHaveCount(0);
 await row.getByRole('button',{name:'แก้ลิงก์',exact:true}).click();
 await row.getByRole('button',{name:'บันทึกการแก้ไข'}).click();
 expect(edits).toBe(0);
 await row.getByRole('textbox',{name:'ลิงก์สินค้า'}).fill(newUrl);
 await row.getByRole('button',{name:'บันทึกการแก้ไข'}).click();
 await expect(row.getByRole('link',{name:/ซื้อซ้ำ/})).toHaveAttribute('href',newUrl);
 await expect(row.getByText('ลิงก์ไม่สมบูรณ์',{exact:true})).toHaveCount(0);
 expect(edits).toBe(1);
});

test('#138 user can find and confirm removal of one saved link',async({page})=>{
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


 const selected={id:'a1100000-0000-4000-8000-000000000111',url:'https://th.shp.ee/fixtureRepair',title:'สินค้าที่จะลบทดสอบ',scope:'UNCLASSIFIED',revision:3,createdAt:'2026-12-12T00:00:00Z',clickCount:2,purchaseCount:1,lastPurchase:null,linkIncomplete:true};
 const retained={...selected,id:'a1100000-0000-4000-8000-000000000112',title:'สินค้าที่เก็บไว้',url:'https://th.shp.ee/fixtureKeep',linkIncomplete:false};
 let items=[selected,retained],removed=0;
 await page.route('**/api/saved-products',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='remove'){expect(p).toEqual({action:'remove',id:selected.id,expectedRevision:3});removed++;items=[retained];}
  return r.fulfill({json:{status:'ready',items}});
 });
 await page.goto('/');
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 const row=page.locator('article').filter({hasText:selected.title});
 await row.getByRole('button',{name:'แก้ลิงก์',exact:true}).click();
 const button=row.getByRole('button',{name:'ลบลิงก์ที่บันทึก',exact:true});
 await expect(button).toBeVisible();
 await expect(row.locator('details[open]')).toHaveCount(0);
 page.once('dialog',d=>{expect(d.message()).toContain('ประวัติซื้อซ้ำส่วนตัว');return d.dismiss();});
 await button.click();
 expect(removed).toBe(0);
 await expect(row).toBeVisible();
 page.once('dialog',d=>d.accept());
 await button.click();
 await expect(row).toHaveCount(0);
 await expect(page.getByText(retained.title,{exact:true})).toBeVisible();
 expect(removed).toBe(1);
});

test('real purchase history loads only on open, retries and paginates without fake balances',async({page})=>{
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



 const actions:Record<string,unknown>[]=[];
 let firstStatus=503;
 const report=(n:number)=>({id:String(n),title:'สินค้าที่แจ้งซื้อ '+n,reportedAt:'2026-12-18T10:00:00.000Z'});
 await page.route('**/api/saved-products',r=>{
  const p=r.request().postDataJSON();
  actions.push(p);
  if(p.action==='list')return r.fulfill({json:{status:'ready',items:[]}});
  expect(r.request().headers().authorization).toMatch(/^Bearer /);
  expect(p.action).toBe('purchaseHistory');
  if(firstStatus===503){firstStatus=200;return r.fulfill({status:503});}
  const rows=p.before?Array.from({length:2},(_,i)=>report(26+i)):Array.from({length:25},(_,i)=>report(i+1));
  return r.fulfill({json:{status:'ready',items:[],purchaseReports:{total:27,rows,nextCursor:p.before?null:'25'}}});
 });
 await page.goto('/');
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 await page.getByText('ประวัติการซื้อและเงินคืน',{exact:true}).click();
 const history=page.getByRole('region',{name:'ประวัติการซื้อและเงินคืน'});
 await expect(history.getByText('โหลดประวัติการซื้อไม่ได้',{exact:true})).toBeVisible();
 await history.getByRole('button',{name:'ลองใหม่'}).click();
 await expect(history.getByText('ยังไม่มียอดยืนยัน',{exact:true})).toBeVisible();
 await expect(history.getByText('27',{exact:true})).toBeVisible();
 await expect(history.getByRole('article')).toHaveCount(25);
 await expect(history.getByText('รอตรวจสอบ',{exact:true})).toHaveCount(25);
 await history.getByRole('button',{name:'ดูรายการเพิ่มเติม'}).click();
 await expect(history.getByRole('article')).toHaveCount(27);
 await expect(history.getByRole('button',{name:'ดูรายการเพิ่มเติม'})).toHaveCount(0);
 await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 expect(actions).toEqual([{action:'list'},{action:'purchaseHistory'},{action:'purchaseHistory'},{action:'purchaseHistory',before:'25'}]);
});

test('buyer logs a visit, reopens after checkout and gets a purchase prompt for 24 hours only',async({page,context})=>{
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


 const item={id:'a1100000-0000-4000-8000-000000000115',url:'https://shopee.co.th/product/12345/987654321',title:'สินค้ายืนยันเอง',scope:'UNCLASSIFIED',revision:1,createdAt:'2026-12-12T00:00:00Z',clickCount:4,purchaseCount:0,lastPurchase:null as string|null};
 const other={...item,id:'a1100000-0000-4000-8000-000000000116',title:'รายการที่เคยเปิด',url:'https://shopee.co.th/product/12345/987654322'};
 const actions:string[]=[];
 await context.route(other.url,r=>r.fulfill({body:'Second test product'}));
 await context.route(item.url,r=>r.fulfill({body:'Synthetic product destination'}));
 await page.route('**/api/saved-products',r=>{
  const p=r.request().postDataJSON();
  actions.push(p.action);
  if(p.action==='purchaseHistory')return r.fulfill({json:{status:'ready',items:[],purchaseReports:{
   total:item.purchaseCount,rows:item.lastPurchase?[{id:'report-fixture',title:item.title,reportedAt:item.lastPurchase}]:[],nextCursor:null,
  }}});
  if(p.action==='click'){const target=[item,other].find(i=>i.id===p.id)!;target.clickCount++;return r.fulfill({json:{status:'ready',items:[item,other],reorder:{originalUrl:target.url,effectiveUrl:target.url,source:'ORIGINAL'}}});}
  if(p.action==='confirmPurchase'){expect(p).toEqual({action:'confirmPurchase',id:item.id,requestId:expect.stringMatching(/^[0-9a-f-]{36}$/)});item.purchaseCount++;item.lastPurchase='2026-12-18T10:00:00.000Z';}
  return r.fulfill({json:{status:'ready',items:[item,other]}});
 });
 await page.goto('/');
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 const row=page.getByRole('article').filter({hasText:item.title});
 const report=row.getByRole('button',{name:'บันทึกว่าซื้อแล้ว',exact:true});
 await expect(page.getByRole('button',{name:'บันทึกว่าซื้อแล้ว',exact:true})).toHaveCount(0);
 const clickedAt=Date.now();
 const popup=context.waitForEvent('page');
 await row.getByRole('link',{name:'ซื้อซ้ำ '+item.title,exact:true}).click();
 const opened=await popup;await opened.waitForURL(item.url);await opened.close();
 await expect(report).toBeVisible();
 await expect(row.getByText('เปิดดูสินค้าแล้ว ยังไม่ได้แจ้งว่าซื้อ',{exact:true})).toHaveCount(0);
 const linkBox=await row.getByRole('link',{name:'ซื้อซ้ำ '+item.title,exact:true}).boundingBox(),reportBox=await report.boundingBox();
 expect(reportBox!.x).toBeGreaterThan(linkBox!.x);
 expect(Math.abs(reportBox!.y+reportBox!.height/2-linkBox!.y-linkBox!.height/2)).toBeLessThan(3);
 expect(actions.filter(a=>a!=='list')).toEqual(['click']);
 await expect(row.getByText(/รอตรวจสอบ/)).toHaveCount(0);
 const storedExpiry=await page.evaluate(id=>JSON.parse(localStorage.getItem('scc-reorder-purchase-prompt:v1:saved-fixture')??'{}')[id],item.id);
 expect(storedExpiry-clickedAt).toBeGreaterThanOrEqual(24*60*60*1000);
 expect(storedExpiry-clickedAt).toBeLessThan(24*60*60*1000+3000);
 await page.reload();
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 await expect(report).toBeVisible();
 await expect(page.getByRole('article').filter({hasText:other.title}).getByRole('button',{name:'บันทึกว่าซื้อแล้ว',exact:true})).toHaveCount(0);
 page.once('dialog',d=>d.dismiss());
 await report.click();
 expect(actions.filter(a=>a!=='list')).toEqual(['click']);
 page.once('dialog',d=>d.accept());
 await report.click();
 await expect(row.getByText('แจ้งว่าซื้อแล้ว · รอตรวจสอบ',{exact:true})).toBeVisible();
 await expect(row.locator('time')).toHaveAttribute('datetime',item.lastPurchase!);
 expect(actions.filter(a=>a!=='list')).toEqual(['click','confirmPurchase']);
 await expect(report).toHaveCount(0);
 const otherPopup=context.waitForEvent('page');
 await page.getByRole('link',{name:'ซื้อซ้ำ '+other.title,exact:true}).click();
 const openedOther=await otherPopup;await openedOther.waitForURL(other.url);await openedOther.close();
 await expect(page.getByRole('article').filter({hasText:other.title}).getByRole('button',{name:'บันทึกว่าซื้อแล้ว',exact:true})).toBeVisible();
 await expect(report).toHaveCount(0);
 await page.reload();
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 await expect(row.getByText('แจ้งว่าซื้อแล้ว · รอตรวจสอบ',{exact:true})).toBeVisible();
 await expect(report).toHaveCount(0);
 await expect(page.getByRole('article').filter({hasText:other.title}).getByRole('button',{name:'บันทึกว่าซื้อแล้ว',exact:true})).toBeVisible();
 await page.evaluate(id=>{const k='scc-reorder-purchase-prompt:v1:saved-fixture';const entries=JSON.parse(localStorage.getItem(k)??'{}');entries[id]=Date.now()-1;localStorage.setItem(k,JSON.stringify(entries));},other.id);
 await page.reload();
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 await expect(page.getByRole('button',{name:'บันทึกว่าซื้อแล้ว',exact:true})).toHaveCount(0);
 await page.getByText('ประวัติการซื้อและเงินคืน',{exact:true}).click();
 const history=page.getByRole('region',{name:'ประวัติการซื้อและเงินคืน'});
 await expect(history.getByRole('article')).toHaveCount(1);
 await expect(history.getByText(item.title,{exact:true})).toBeVisible();
 await expect(history.getByText(other.title,{exact:true})).toHaveCount(0);
 await expect(history.locator('time')).toHaveAttribute('datetime',item.lastPurchase!);

});
