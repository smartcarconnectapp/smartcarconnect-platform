import {test,expect} from '@playwright/test';
test('owner affiliate management links to provider reports, prevents redundant draft entry and filters central listings',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['custom:line'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'workspace-fixture',providers:['custom:line']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({json:{status:'ready',role:'OWNER',members:[]}}));
 await page.route('**/api/catalog/curated',r=>r.fulfill({json:{status:'ready',items:[],categories:[],truncated:false}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/admin/member-overview',r=>r.fulfill({json:{status:'ready',counts:{registered:8,enabled:8,newToday:2,new7d:8,new30d:8,activeVehicles:4,withPersonalVehicle:null,withCareRecord:null,withSavedProduct:null},asOf:'2026-12-13T12:00:00Z',minimumCohort:5}}));
 await page.route('**/api/catalog/offers',r=>r.fulfill({json:{status:'ready',items:[{id:'product-1',title:'Fixture lamp',status:'ACTIVE',revision:1,url:'https://shopee.co.th/product/123/456',variant:'Blue',offers:[{id:'offer-1',seller:'Fixture shop',sellerStatus:'ACTIVE',variantKey:'Blue',availability:'AVAILABLE',observedAt:'2026-12-13T12:00:00Z'}]}]}}));
 const offers=[{id:'offer-1',title:'Fixture lamp',seller:'Fixture shop',variant:'Blue',url:'https://shopee.co.th/product/123/456',availability:'AVAILABLE'},{id:'offer-2',title:'Fixture filter',seller:'Other shop',variant:'Small',url:'https://shopee.co.th/product/222/333',availability:'AVAILABLE'}];
 const links=[{id:'link-1',accountId:'account-1',offerId:'offer-1',shortUrl:'https://s.shopee.co.th/fixtureOnly',status:'DRAFT',title:offers[0].title,seller:offers[0].seller,variant:offers[0].variant,originalUrl:offers[0].url}];
 const actions:string[]=[];const groups:any[]=[],members:any[]=[],centralCategories:any[]=[];
 await page.route('**/api/admin/affiliate',r=>{const p=r.request().postDataJSON();actions.push(p.action);
 if(p.action==='pushStatus')return r.fulfill({json:{status:'ready',available:false,registered:false,publicKey:null}});
 if(p.action==='centralCategoryCreate')centralCategories.push({id:p.requestId,name:p.name,parentId:p.parentId});
 if(p.action==='centralGroupCategory'){const g=groups.find(g=>g.id===p.groupId);expect(g.centralCategoryId??null).toBe(p.expectedCategoryId);g.centralCategoryId=p.categoryId;}
 if(p.action==='comparisonGroupCreate')groups.push({id:p.requestId,name:p.name,basis:p.basis,variantId:p.variantId,active:true});
 if(p.action==='comparisonMemberDraft')members.push({id:p.requestId,groupId:p.groupId,offerId:p.offerId,evidenceId:p.evidenceId,brand:p.brand,specification:p.specification,active:false,digest:'a'.repeat(64),expiresAt:'2027-01-01T00:00:00Z'});
 if(p.action==='comparisonMemberReview'){const m=members.find(m=>m.id===p.memberId);expect(p.expectedDigest).toBe(m.digest);m.active=true;}
 return r.fulfill({json:{status:'ready',accounts:[{id:'account-1',externalAccountRef:'fixture',status:'DRAFT',channelAuthorizationStatus:'UNVERIFIED'}],offers,links,observations:[],activationEnabled:false,payoutEnabled:false,centralCategories,comparisonGroups:groups,comparisonMembers:members,comparisonVariants:[{id:'variant-1',title:'Synthetic verified vehicle'}],comparisonEvidence:[{offerId:'offer-1',evidenceId:'evidence-1',reference:'https://example.test/public-review'}],queueEnabled:true,c01UnlinkedCount:1,c01Offset:0,c01UnlinkedRows:[{status:'NEEDS_REVIEW',originalUrl:'https://s.shopee.co.th/fixture_private?utm_source=scc'}],publicQueueAvailable:true,demandOpportunities:[{taskKey:'fixture-task',sellerId:'123',itemId:'456',variantId:'789',savedBand:'5–9',reorderBand:null,linkStatus:'MISSING',comparisonStatus:'MISSING'}]}});});
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated',session_id:'10000000-0000-4000-8000-000000000001'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'custom:line'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 await page.goto('/admin');
 await expect(page.getByRole('region',{name:'ภาพรวมแพลตฟอร์ม'}).getByText('บัญชีที่ลงทะเบียน')).toBeVisible();const urgent=page.getByRole('region',{name:'งานเร่งด่วน Affiliate'});await expect(urgent.getByText(/สินค้าที่สมาชิกบันทึกไว้และยังไม่มี Affiliate Link:/)).toContainText('1');await expect(urgent.getByText('สินค้าที่พบและได้รับอนุญาต:')).toHaveCount(0);await expect(urgent.getByText('รายการสาธารณะ:')).toHaveCount(0);await expect(urgent.getByText('ความต้องการรวมที่ได้รับอนุญาต:')).toHaveCount(0);
 await expect(page.getByRole('button',{name:'เปิดแจ้งเตือน',exact:true})).toBeDisabled();
 await page.setViewportSize({width:390,height:844});
 const menu=page.getByRole('button',{name:'เมนู',exact:true}),nav=page.getByRole('navigation',{name:'เมนูหลังบ้าน'});await expect(menu).toHaveAttribute('aria-expanded','false');await expect(nav).not.toBeVisible();await menu.click();await expect(menu).toHaveAttribute('aria-expanded','true');await expect(nav.getByRole('button')).toHaveCount(8);
 await expect.poll(()=>nav.evaluate(n=>n.scrollWidth<=n.clientWidth&&Array.from(n.querySelectorAll('button')).every(b=>b.getBoundingClientRect().width<=n.getBoundingClientRect().width&&b.scrollWidth<=b.clientWidth))).toBe(true);
 await nav.getByRole('button',{name:'จัดการทีมงาน',exact:true}).focus();await page.keyboard.press('Escape');await expect(menu).toBeFocused();await expect(nav).not.toBeVisible();await menu.click();
 await page.getByRole('button',{name:'สมาชิกและการเติบโต',exact:true}).click();await expect(page.getByRole('region',{name:'สมาชิกและการเติบโต'}).getByText('ไม่แสดง',{exact:true})).toHaveCount(3);
 await expect.poll(()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
 await expect(menu).toHaveAttribute('aria-expanded','false');await expect(nav).not.toBeVisible();await expect(menu).toBeFocused();await page.setViewportSize({width:1280,height:800});await expect(nav).toBeVisible();await expect(nav.getByRole('button',{name:'สมาชิกและการเติบโต',exact:true})).toHaveAttribute('aria-current','page');await page.setViewportSize({width:390,height:844});await expect(nav).not.toBeVisible();await menu.click();
 await page.getByRole('button',{name:'ร้านค้าและรายการจำหน่าย',exact:true}).click();await expect(nav).not.toBeVisible();
 await page.getByRole('button',{name:'จัดทำ Affiliate Link',exact:true}).click();
 const panel=page.getByRole('region',{name:'จัดการ Affiliate'});
 await expect(panel.getByRole('link',{name:'ดูรายงานใน Shopee Affiliate Portal'})).toHaveAttribute('href','https://affiliate.shopee.co.th/');
 await expect(panel.getByRole('button',{name:'บันทึกข้อมูลจากรายงาน'})).toHaveCount(0);
 await expect(panel.getByLabel('รหัสคำสั่งซื้อจากผู้ให้บริการ')).toHaveCount(0);
 const select=panel.getByLabel('รายการจำหน่ายสำหรับตรวจสอบ');
 await expect(select.getByRole('option')).toHaveCount(3);
 await expect(select).toHaveValue('offer-1');
 await panel.getByLabel('ค้นหารายการจำหน่าย').fill('lamp');await expect(select.getByRole('option')).toHaveCount(2);
 await select.selectOption('offer-1');await expect(panel.getByText('รายการนี้มี Affiliate Link ฉบับร่างสำหรับบัญชีที่เลือกแล้ว ไม่ต้องสร้างซ้ำ')).toBeVisible();
 await expect(panel.getByRole('button',{name:'บันทึกลิงก์ฉบับร่าง'})).toBeDisabled();
 await panel.getByLabel('ค้นหาลิงก์ส่วนกลาง').fill('missing');await expect(panel.getByText('ไม่พบลิงก์ตามคำค้น')).toBeVisible();
 await panel.getByLabel('ค้นหาลิงก์ส่วนกลาง').fill('Blue');await expect(panel.getByText('แสดง 1 จาก 1 รายการที่โหลด')).toBeVisible();
 expect(actions.filter(x=>x!=='list'&&x!=='pushStatus')).toEqual([]);
 await panel.getByRole('button',{name:'ความต้องการสินค้า',exact:true}).click();
 const demand=panel.getByRole('region',{name:'โอกาสจากความต้องการสินค้า'});
 await expect(demand.getByText(/ผู้บันทึก 5–9/)).toBeVisible();
 await expect(demand.getByText(/ยังขาดทางเลือกที่เข้าเงื่อนไข/)).toBeVisible();
 await panel.getByRole('button',{name:'สินค้าเปรียบเทียบ',exact:true}).click();
 const groupsPanel=panel.getByRole('region',{name:'จัดกลุ่มสินค้าเปรียบเทียบ'});
 await groupsPanel.getByLabel('ชื่อกลุ่ม').fill('Fixture group');
 await groupsPanel.getByLabel('เกณฑ์เปรียบเทียบ').fill('Same reviewed dimensions');
 await groupsPanel.getByLabel('รุ่นรถสำหรับกลุ่ม').selectOption('variant-1');
 await groupsPanel.getByRole('button',{name:'สร้างกลุ่มเปรียบเทียบ'}).click();
 await groupsPanel.getByLabel('สินค้าในกลุ่ม').selectOption('offer-1');
 await groupsPanel.getByLabel('หลักฐานที่ตรวจสอบแล้ว').selectOption('evidence-1');
 await groupsPanel.getByLabel('ยี่ห้อ').fill('Fixture brand');await groupsPanel.getByLabel('คุณสมบัติที่ตรวจสอบได้').fill('Same dimensions');
 await groupsPanel.getByRole('button',{name:'บันทึกสินค้าเปรียบเทียบฉบับร่าง'}).click();
 await expect(groupsPanel.getByText(/ยังไม่เปิดแสดง/)).toBeVisible();
 page.once('dialog',d=>d.accept());await groupsPanel.getByRole('button',{name:'รับรองสินค้าในกลุ่ม'}).click();
 await expect(groupsPanel.getByText(/รับรองกลุ่มแล้ว/)).toBeVisible();
 expect(groups[0].variantId).toBe('variant-1');
 await groupsPanel.getByText('หมวดหมู่สินค้ากลาง (แยกจากหมวดส่วนตัว)',{exact:true}).click();await groupsPanel.getByLabel('ชื่อหมวดกลาง').fill('Fixture central');await groupsPanel.getByRole('button',{name:'สร้างหมวดกลาง'}).click();await expect(groupsPanel.getByLabel('หมวดหลัก').getByRole('option',{name:'Fixture central'})).toBeAttached();
 await groupsPanel.getByLabel('หมวดกลางของกลุ่ม').selectOption({label:'Fixture central'});await expect.poll(()=>groups[0].centralCategoryId).toBe(centralCategories[0].id);
 expect(actions.filter(x=>x!=='list'&&x!=='pushStatus')).toEqual(['comparisonGroupCreate','comparisonMemberDraft','comparisonMemberReview','centralCategoryCreate','centralGroupCategory']);
});


test('A11 pinned missing-link task switches safely and submits only the selected product',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['custom:line'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'workspace-fixture',providers:['custom:line']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({json:{status:'ready',role:'OWNER',members:[]}}));
 await page.route('**/api/catalog/curated',r=>r.fulfill({json:{status:'ready',items:[],categories:[],truncated:false}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));

 const first={taskKey:'a'.repeat(64),accountId:'account-1',channelRef:'fixture-channel',sellerId:'123',itemId:'456',variantId:'789',listingUrl:'https://shopee.co.th/product/123/456',status:'MISSING'};
 const second={...first,taskKey:'b'.repeat(64),itemId:'457',listingUrl:'https://shopee.co.th/product/123/457'};
 let tasks=[first,second];let submitted:any=null;
 await page.route('**/api/admin/affiliate',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='taskDraft'){submitted=p;tasks=tasks.map(t=>t.taskKey===p.taskKey?{...t,status:'UNDER_REVIEW'}:t);}
  return r.fulfill({json:{status:'ready',accounts:[{id:'account-1',externalAccountRef:'fixture',status:'ACTIVE',channelAuthorizationStatus:'VERIFIED'}],offers:[],links:[],observations:[],activationEnabled:false,payoutEnabled:false,queueEnabled:true,c01UnlinkedCount:2,c01Offset:0,c01UnlinkedRows:[{status:'NEEDS_REVIEW',originalUrl:'https://s.shopee.co.th/fixture_private?utm_source=scc'},{status:'NEEDS_REVIEW',originalUrl:'https://evil.example/fixture_unsafe'}],publicQueueAvailable:true,missingCount:tasks.filter(t=>t.status==='MISSING').length,tasks}});
 });
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated',session_id:'10000000-0000-4000-8000-000000000001'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'custom:line'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });

 await page.goto('/admin');const menu=page.getByRole('button',{name:'เมนู',exact:true});const nav=page.locator('#platform-navigation');await expect(page.getByText('เจ้าของแพลตฟอร์ม',{exact:true})).toBeVisible();if(await menu.isVisible())await menu.click();await nav.getByRole('button',{name:'จัดการ Affiliate Link',exact:true}).click();
 await page.getByRole('button',{name:'ความต้องการสินค้า',exact:true}).click();
 const urgent=page.getByRole('region',{name:'งาน Affiliate เร่งด่วน'});
 const sourceUrl='https://s.shopee.co.th/fixture_private?utm_source=scc';
 const sourceLink=urgent.getByRole('link',{name:'เปิดลิงก์เดิมเพื่อตรวจสินค้า'});
 await expect(urgent.getByText(sourceUrl,{exact:false})).toBeVisible();
 await expect(urgent.getByText('https://evil.example/fixture_unsafe',{exact:false})).toBeVisible();
 await expect(urgent.locator('a[href="https://evil.example/fixture_unsafe"]')).toHaveCount(0);
 await expect(sourceLink).toHaveAttribute('href',sourceUrl);
 await expect(sourceLink).toHaveAttribute('target','_blank');
 await expect(sourceLink).toHaveAttribute('rel','noopener noreferrer nofollow');
 const queue=page.getByRole('region',{name:'รายการรอสร้าง Affiliate Link'});
 await expect(queue.getByRole('heading',{name:'รอสร้าง Affiliate Link 2'})).toBeVisible();
 await queue.getByRole('button',{name:'จัดการสินค้า 456'}).click();
 const form=queue.getByRole('form',{name:'สร้างลิงก์สำหรับรายการที่เลือก'});
 await page.evaluate(()=>Object.defineProperty(navigator,'clipboard',{configurable:true,value:{writeText:async()=>{}}}));
 await form.getByRole('button',{name:'คัดลอกลิงก์ต้นฉบับ'}).click();await expect(form.getByRole('button',{name:'คัดลอกแล้ว ✓'})).toBeVisible();
 await expect(form.getByLabel('วาง Affiliate Link ที่สร้างแล้ว')).toHaveAttribute('rows','3');
 await expect(form.getByRole('link',{name:'สร้างลิงก์ใน Shopee Portal'})).toHaveAttribute('target','_blank');
 await expect(form.getByRole('link',{name:'ตรวจสินค้าต้นทาง'})).toHaveAttribute('href',first.listingUrl);
 await form.getByLabel('วาง Affiliate Link ที่สร้างแล้ว').fill('https://s.shopee.co.th/fixture_wrong');
 await queue.getByRole('button',{name:'จัดการสินค้า 457'}).click();
 await expect(form.getByLabel('วาง Affiliate Link ที่สร้างแล้ว')).toHaveValue('');
 await expect(form.getByRole('link',{name:'ตรวจสินค้าต้นทาง'})).toHaveAttribute('href',second.listingUrl);
 await form.getByLabel('ชื่อสินค้าจากหน้าร้าน').fill('Synthetic product');
 await form.getByLabel('ชื่อร้านค้าจากหน้าร้าน').fill('Synthetic store');
 await form.getByLabel('วาง Affiliate Link ที่สร้างแล้ว').fill('https://s.shopee.co.th/fixture_right');
 const save=form.getByRole('button',{name:'บันทึก Affiliate Link สำหรับรายการนี้'});
 await expect(save).toBeDisabled();
 await form.getByRole('checkbox').check();await save.click();
 await expect(queue.getByRole('heading',{name:'รอสร้าง Affiliate Link 1'})).toBeVisible();
 await expect(queue.getByText(/รอตรวจสอบลิงก์/)).toBeVisible();
 expect(submitted.taskKey).toBe(second.taskKey);expect(submitted.providerUrl).toBe('https://s.shopee.co.th/fixture_right');expect(submitted.confirmed).toBe(true);
 await expect(form).toHaveCount(0);
});


test('C01 saved URL card copies, pastes, saves a non-routable draft and checks format without opening it',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['custom:line'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'workspace-fixture',providers:['custom:line']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({json:{status:'ready',role:'OWNER',members:[]}}));
 await page.route('**/api/catalog/curated',r=>r.fulfill({json:{status:'ready',items:[],categories:[],truncated:false}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 const sourceUrl='https://shopee.co.th/product/10001/20002';
 const affiliateUrl='https://s.shopee.co.th/affiliate_fixture';
 let submitted:any=null,savedUrl:string|null=null,linked=false,ambiguousAccount=false;
 const testAccountId='00000000-0000-4000-8000-000000000009';
 const rows=()=>[...(linked?[]:[{status:'MISSING',originalUrl:sourceUrl,listingUrl:sourceUrl,sellerId:'10001',itemId:'20002',draftAffiliateUrl:savedUrl}]),{status:'NEEDS_REVIEW',originalUrl:'https://evil.example/private_fixture',draftAffiliateUrl:null}];
 await page.route('**/api/admin/affiliate',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='c01SavedUrlDraft'){submitted=p;savedUrl=String(p.affiliateUrl);}
  if(p.action==='publicListing'){submitted=p;linked=true;}
  return r.fulfill({json:{status:'ready',accounts:[{id:testAccountId,externalAccountRef:'fixture',status:'DRAFT',channelAuthorizationStatus:'UNVERIFIED'},...(ambiguousAccount?[{id:'00000000-0000-4000-8000-000000000010',externalAccountRef:'second fixture',status:'DRAFT',channelAuthorizationStatus:'UNVERIFIED'}]:[])],offers:[],links:[],observations:[],activationEnabled:false,payoutEnabled:false,queueEnabled:false,c01UnlinkedCount:rows().length,c01Offset:0,c01UnlinkedRows:rows(),publicQueueAvailable:true}});
 });
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated',session_id:'10000000-0000-4000-8000-000000000001'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'custom:line'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 await page.goto('/admin');
 const menu=page.getByRole('button',{name:'เมนู',exact:true}),nav=page.locator('#platform-navigation');
 await expect(page.getByText('เจ้าของแพลตฟอร์ม',{exact:true})).toBeVisible();
 if(await nav.isVisible())await nav.getByRole('button',{name:'จัดการ Affiliate Link',exact:true}).click();
 else{await menu.click();await nav.getByRole('button',{name:'จัดการ Affiliate Link',exact:true}).click();}
 const urgent=page.getByRole('region',{name:'งาน Affiliate เร่งด่วน'}),card=urgent.locator('article').filter({hasText:sourceUrl});
 await expect(card.getByText(sourceUrl,{exact:false})).toBeVisible();
 await page.evaluate((value)=>Object.defineProperty(navigator,'clipboard',{configurable:true,value:{writeText:async()=>{},readText:async()=>value}}),affiliateUrl);
 await card.getByRole('button',{name:'คัดลอกลิงก์ต้นฉบับ'}).click();
 await expect(card.getByRole('button',{name:'คัดลอกแล้ว ✓'})).toBeVisible();
 const input=card.getByLabel('Affiliate Link ใหม่');
 await card.getByRole('button',{name:'วาง',exact:true}).click();
 await expect(input).toHaveValue(affiliateUrl);
 const save=card.getByRole('button',{name:'บันทึก',exact:true}),testLink=card.getByRole('button',{name:'ทดสอบลิงก์ใหม่'});
 const [saveTop,testTop]=await Promise.all([save.evaluate(el=>Math.round(el.getBoundingClientRect().top)),testLink.evaluate(el=>Math.round(el.getBoundingClientRect().top))]);
 expect(saveTop).toBe(testTop);
 await save.click();
 await expect(card.getByText(/บันทึกเป็นฉบับร่างแล้ว/)).toBeVisible();
 expect(submitted).toMatchObject({action:'c01SavedUrlDraft',sourceUrl,affiliateUrl});
 await testLink.click();
 await expect(card.getByText('รูปแบบลิงก์ผ่าน — ไม่ได้เปิด URL หรือสร้างคลิก Affiliate')).toBeVisible();
 await expect(page).toHaveURL(/\/admin$/);
 const unsafeCard=urgent.locator('article').filter({hasText:'https://evil.example/private_fixture'});
 await expect(unsafeCard.getByText('https://evil.example/private_fixture',{exact:false})).toBeVisible();
 await expect(unsafeCard.locator('a[href="https://evil.example/private_fixture"]')).toHaveCount(0);
 await expect(unsafeCard.getByRole('checkbox')).toHaveCount(0);
 await expect(card.getByLabel('บัญชีสำหรับรายการสาธารณะ')).toHaveCount(0);
 await expect(card.getByLabel('ชื่อสินค้าสาธารณะ')).toHaveCount(0);
 await expect(card.getByLabel('ชื่อร้านค้าสาธารณะ')).toHaveCount(0);
 await expect(card.getByRole('button',{name:'ตรวจและผูกลิงก์'})).toHaveCount(0);
 const confirmation=card.getByRole('checkbox',{name:/ตรวจแล้วว่าลิงก์มาจากบัญชี fixture/});
 const reload=page.getByRole('button',{name:'โหลดข้อมูล Affiliate ใหม่'});
 ambiguousAccount=true;
 await reload.click();
 await expect(card.getByText(/ยังไม่มีบัญชี Affiliate ส่วนกลางที่ระบุได้เพียงบัญชีเดียว/)).toBeVisible();
 await expect(confirmation).toHaveCount(0);
 await expect(save).toBeDisabled();
 ambiguousAccount=false;
 await reload.click();
 await expect(confirmation).toBeVisible();
 await expect(save).toBeDisabled();
 await confirmation.check();
 await expect(save).toBeEnabled();
 const replacementUrl='https://s.shopee.co.th/affiliate_replacement';
 await input.fill(replacementUrl);
 await expect(confirmation).not.toBeChecked();
 await confirmation.check();
 await expect(card.getByText(/บันทึกและผูกลิงก์ส่วนกลางเป็นฉบับร่างในครั้งเดียว/)).toBeVisible();
 await save.click();
 await expect(card).toHaveCount(0);
 expect(submitted).toEqual({
  action:'publicListing',requestId:expect.any(String),accountId:testAccountId,
  sellerId:'10001',itemId:'20002',variantId:'SINGLE_VERIFIED',publicTitle:'สินค้า Shopee #20002 (ยังไม่ระบุชื่อ)',
  sellerName:'ร้าน Shopee #10001 (ยังไม่ระบุชื่อ)',providerUrl:replacementUrl,confirmed:true,
 });
 await expect(page).toHaveURL(/\/admin$/);
});
