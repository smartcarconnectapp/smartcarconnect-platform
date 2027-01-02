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
 if(p.action==='comparisonMemberDraft')members.push({id:p.requestId,groupId:p.groupId,offerId:p.offerId,evidenceId:p.evidenceId,brand:p.brand,specification:p.specification,active:false,digest:'a'.repeat(64),expiresAt:new Date(Date.now()+86400000).toISOString()});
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


test('#138 hides old public tasks even when older responses still contain them',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['custom:line'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'workspace-fixture',providers:['custom:line']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({json:{status:'ready',role:'OWNER',members:[]}}));
 await page.route('**/api/catalog/curated',r=>r.fulfill({json:{status:'ready',items:[],categories:[],truncated:false}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));

 const first={taskKey:'a'.repeat(64),accountId:'account-1',channelRef:'fixture-channel',sellerId:'123',itemId:'456',variantId:'789',listingUrl:'https://shopee.co.th/product/123/456',status:'MISSING'};
 const second={...first,taskKey:'b'.repeat(64),itemId:'457',listingUrl:'https://shopee.co.th/product/123/457'};
 const tasks=[first,second];const actions:string[]=[];
 await page.route('**/api/admin/affiliate',r=>{
  const p=r.request().postDataJSON();
  actions.push(String(p.action));
  return r.fulfill({json:{status:'ready',accounts:[{id:'account-1',externalAccountRef:'fixture',status:'ACTIVE',channelAuthorizationStatus:'VERIFIED'}],offers:[],links:[],observations:[],activationEnabled:false,payoutEnabled:false,queueEnabled:true,bindingQueue:{waiting:2,passed:55,offset:0,rows:[{sourceUrl:'https://s.shopee.co.th/fixture_private?utm_source=scc',affiliateUrl:null,testedAt:null},{sourceUrl:'https://evil.example/fixture_unsafe',affiliateUrl:null,testedAt:null},{sourceUrl:'https://s.shopee.co.th/already_linked_fixture',affiliateUrl:'https://s.shopee.co.th/affiliate_existing',testedAt:'2026-12-18T07:00:00Z'}]},c01UnlinkedCount:2,c01Offset:0,c01UnlinkedRows:[{status:'NEEDS_REVIEW',originalUrl:'https://s.shopee.co.th/fixture_private?utm_source=scc'},{status:'NEEDS_REVIEW',originalUrl:'https://evil.example/fixture_unsafe'}],publicQueueAvailable:true,missingCount:tasks.filter(t=>t.status==='MISSING').length,tasks}});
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
 const sourceLink=urgent.getByRole('link',{name:'เปิดลิงก์ต้นฉบับ'});
 await expect(urgent.getByText(sourceUrl,{exact:false})).toBeVisible();
 await expect(urgent.getByText('https://evil.example/fixture_unsafe',{exact:false})).toBeVisible();
 await expect(urgent.locator('a[href="https://evil.example/fixture_unsafe"]')).toHaveCount(0);
 await expect(urgent.locator('article')).toHaveCount(2);
 await expect(urgent.getByText('https://s.shopee.co.th/already_linked_fixture',{exact:false})).toHaveCount(0);
 await expect(urgent.getByRole('button',{name:'หน้าถัดไป'})).toHaveCount(0);
 await expect(sourceLink).toHaveAttribute('href',sourceUrl);
 await expect(sourceLink).toHaveAttribute('target','_blank');
 await expect(sourceLink).toHaveAttribute('rel','noopener noreferrer nofollow');
 await expect(page.getByRole('region',{name:'รายการรอสร้าง Affiliate Link'})).toHaveCount(0);
 await expect(page.getByRole('button',{name:'จัดการสินค้า 456'})).toHaveCount(0);
 await expect(urgent.getByRole('button',{name:'เพิ่มรายการสาธารณะ'})).toHaveCount(0);
 expect(actions).not.toContain('taskDraft');
});

test('C01 only saves after a successful test opens the product; edits and failed tests clear Save',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['custom:line'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'workspace-fixture',providers:['custom:line']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({json:{status:'ready',role:'OWNER',members:[]}}));
 await page.route('**/api/catalog/curated',r=>r.fulfill({json:{status:'ready',items:[],categories:[],truncated:false}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 const sourceUrl='https://th.shp.ee/fixture_private?fromSource=copy_link';
 const originalAffiliate='https://s.shopee.co.th/affiliate_fixture';
 const replacement='https://s.shopee.co.th/affiliate_replacement';
 const product='https://shopee.co.th/product/10001/20002?utm_medium=affiliates&utm_source=an_123&uls_trackid=fixture_track';
 let saved=originalAffiliate,passed=false,tested:any=null,lastSave:any=null,failTest=true;
 await page.context().route('https://s.shopee.co.th/**',r=>r.fulfill({status:302,headers:{location:product}}));
 await page.context().route('https://shopee.co.th/**',r=>r.fulfill({contentType:'text/html',body:'<title>Fixture product</title><h1>Shopee product fixture</h1>'}));
 await page.route('**/api/admin/affiliate',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='c01TestSavedLink'){
   if(failTest)return r.fulfill({status:422,json:{error:'affiliate_link_test_failed'}});
   tested=p;
   return r.fulfill({json:{status:'ready',testId:p.requestId}});
  }
  if(p.action==='c01SaveTestedLink'){
   if(!tested||p.requestId!==tested.requestId||p.affiliateUrl!==tested.affiliateUrl)return r.fulfill({status:409,json:{error:'affiliate_binding_failed'}});
   lastSave=p;saved=p.affiliateUrl;passed=true;
  }
  return r.fulfill({json:{status:'ready',accounts:[],offers:[],links:[],observations:[],activationEnabled:false,payoutEnabled:false,bindingQueue:{offset:0,waiting:passed?0:1,passed:passed?1:0,rows:[{sourceUrl,affiliateUrl:saved,testedAt:passed?'2026-12-18T07:00:00Z':null}]}}});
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
 const card=page.getByRole('region',{name:'งาน Affiliate เร่งด่วน'}).locator('article').filter({hasText:sourceUrl});
 const field=card.getByRole('textbox',{name:/Affiliate Link/});
 const save=card.getByRole('button',{name:'บันทึก',exact:true});
 const testLink=card.getByRole('button',{name:'ทดสอบลิงก์ใหม่'});
 await expect(field).toHaveValue(originalAffiliate);
 await expect(save).toBeDisabled();
 await testLink.click();
 await expect(card.getByRole('status').filter({hasText:'ทดสอบไม่ผ่าน'})).toBeVisible();
 await expect(save).toBeDisabled();
 expect(lastSave).toBeNull();
 failTest=false;
 const firstPopup=page.waitForEvent('popup');
 await testLink.click();
 const first=await firstPopup;
 await expect(first).toHaveURL(product);
 await first.close();
 await expect(save).toBeEnabled();
 expect(lastSave).toBeNull();
 await field.fill(replacement);
 await expect(save).toBeDisabled();
 const secondPopup=page.waitForEvent('popup');
 await testLink.click();
 const second=await secondPopup;
 await expect(second).toHaveURL(product);
 await second.close();
 await expect(save).toBeEnabled();
 await save.click();
 await expect(card).toHaveCount(0);
 await expect(page.getByText('ไม่มีรายการที่รอผูก Affiliate Link',{exact:true})).toBeVisible();
 await expect(page.getByText('บันทึกและผูก Affiliate Link เรียบร้อยแล้ว',{exact:true})).toBeVisible();
 expect(lastSave).toEqual({action:'c01SaveTestedLink',requestId:tested.requestId,sourceUrl,affiliateUrl:replacement});
 await page.reload();
 await expect(page.getByText('เจ้าของแพลตฟอร์ม',{exact:true})).toBeVisible();
 if(await nav.isVisible())await nav.getByRole('button',{name:'จัดการ Affiliate Link',exact:true}).click();
 else{await menu.click();await nav.getByRole('button',{name:'จัดการ Affiliate Link',exact:true}).click();}
 await expect(card).toHaveCount(0);
 await expect(page.getByText('ไม่มีรายการที่รอผูก Affiliate Link',{exact:true})).toBeVisible();
});

test('#138 sends an incomplete-link notice only for the chosen bookmark',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['custom:line'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'workspace-fixture',providers:['custom:line']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({json:{status:'ready',role:'OWNER',members:[]}}));
 await page.route('**/api/catalog/curated',r=>r.fulfill({json:{status:'ready',items:[],categories:[],truncated:false}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 const sourceUrl='https://th.shp.ee/fixture_repair',id='90000000-0000-4000-8000-000000000001';
 let reported=false;
 await page.route('**/api/admin/affiliate',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='c01ReportIncomplete'){expect(p).toEqual({action:'c01ReportIncomplete',id,sourceUrl});reported=true;}
  return r.fulfill({json:{status:'ready',accounts:[],offers:[],links:[],observations:[],activationEnabled:false,payoutEnabled:false,bindingQueue:{offset:0,waiting:reported?0:1,passed:0,reported:reported?1:0,rows:[{id,sourceUrl,affiliateUrl:null,testedAt:null,linkIncomplete:reported}]}}});
 });
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated',session_id:'10000000-0000-4000-8000-000000000001'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'custom:line'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 await page.goto('/admin');
 const menu=page.getByRole('button',{name:'เมนู',exact:true}),nav=page.locator('#platform-navigation');
 await expect(page.getByText('เจ้าของแพลตฟอร์ม',{exact:true})).toBeVisible();
 if(!await nav.isVisible())await menu.click();
 await nav.getByRole('button',{name:'จัดการ Affiliate Link',exact:true}).click();
 const card=page.getByRole('region',{name:'งาน Affiliate เร่งด่วน'}).locator('article').filter({hasText:sourceUrl});
 page.once('dialog',d=>d.dismiss());
 await card.getByRole('button',{name:'แจ้งลิงก์ไม่สมบูรณ์'}).click();
 expect(reported).toBe(false);
 page.once('dialog',d=>d.accept());
 await card.getByRole('button',{name:'แจ้งลิงก์ไม่สมบูรณ์'}).click();
 await expect(card.getByText('แจ้งแล้ว: ลิงก์ไม่สมบูรณ์ · รอผู้ใช้แก้ไข')).toBeVisible();
 await expect(card.getByRole('button',{name:'ทดสอบลิงก์ใหม่'})).toHaveCount(0);
 expect(reported).toBe(true);
});
