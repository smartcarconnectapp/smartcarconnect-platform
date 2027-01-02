import {test,expect} from '@playwright/test';

test('member sees two affiliate-readiness row highlights and can report a broken eligible link with explicit consent only',async({page})=>{
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'stewardship-member-fixture',providers:['google']}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000101',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 const base={scope:'UNCLASSIFIED',revision:1,category:'ดูแลรถ',purchaseCount:0,lastPurchase:null,clickCount:0};
 const rows=[
  {...base,id:'00000000-0000-4000-8000-000000000111',title:'Oil filter with eligible Affiliate Link',createdAt:'2026-12-15T00:00:00Z',vehiclePeriodId:null,url:'https://shopee.co.th/product/123/456',affiliateAvailable:true},
  {...base,id:'00000000-0000-4000-8000-000000000112',title:'Brake pad without Affiliate Link',createdAt:'2026-12-14T00:00:00Z',vehiclePeriodId:null,url:'https://shopee.co.th/product/123/457',affiliateAvailable:false}
 ];
 const calls:any[]=[];let reportPayload:any=null;
 // A popup's initial navigation must be intercepted at context scope, not page scope.
 await page.context().route('https://s.shopee.co.th/fixture-affiliate',r=>r.fulfill({status:200,contentType:'text/html',body:'fixture destination'}));
 await page.route('**/api/saved-products',async r=>{
  const payload=r.request().postDataJSON();calls.push(payload);
  if(payload.action==='reportLink'){
   reportPayload=payload;
   return r.fulfill({json:{status:'ready',items:rows,categories:[],reportRecorded:true,reportAlreadyOpen:false}});
  }
  if(payload.action==='click'){
   return r.fulfill({json:{status:'ready',items:rows,reorder:{originalUrl:rows[0].url,effectiveUrl:'https://s.shopee.co.th/fixture-affiliate',source:'AFFILIATE',disclosure:'แพลตฟอร์มอาจได้รับค่าคอมมิชชันจากลิงก์นี้'}}});
  }
  await r.fulfill({json:{status:'ready',items:rows,categories:[]}});
 });
 await page.goto('/');
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 const panel=page.getByRole('region',{name:'สินค้าที่บันทึก',exact:true});
 const eligible=panel.locator('article').filter({hasText:'Oil filter with eligible Affiliate Link'});
 const ineligible=panel.locator('article').filter({hasText:'Brake pad without Affiliate Link'});
 await expect(eligible).toHaveClass(/bg-accent/);
 await expect(ineligible).toHaveClass(/bg-slate-50/);
 await expect(eligible.getByText('รายงานปัญหาลิงก์',{exact:true})).toHaveCount(0);
 await expect(ineligible.getByText('รายงานปัญหาลิงก์',{exact:true})).toHaveCount(0);
 const popupPromise=page.waitForEvent('popup');
 await eligible.getByRole('link',{name:'ซื้อซ้ำผ่าน Affiliate Oil filter with eligible Affiliate Link',exact:true}).click();
 const popup=await popupPromise;
 // The popup first opens about:blank while the server resolves the current link.
 // Require the exact resolved destination and fixture response before closing it.
 await expect(popup).toHaveURL('https://s.shopee.co.th/fixture-affiliate');
 await expect(popup.locator('body')).toHaveText('fixture destination');
 await popup.close();
 await expect(eligible.getByText('รายงานปัญหาลิงก์',{exact:true})).toBeVisible();
 await eligible.getByText('รายงานปัญหาลิงก์',{exact:true}).click();
 const consent=eligible.getByRole('checkbox');
 const submit=eligible.getByRole('button',{name:'ส่งรายงานปัญหา',exact:true});
 await expect(submit).toBeDisabled();
 await consent.check();
 await submit.click();
 await expect(panel.getByText('ส่งรายงานปัญหาลิงก์แล้ว ทีมงานจะตรวจสอบ',{exact:true})).toBeVisible();
 expect(reportPayload).toMatchObject({action:'reportLink',id:'00000000-0000-4000-8000-000000000111',consent:true});
 expect(Object.keys(reportPayload).sort()).toEqual(['action','consent','id','requestId']);
 expect(String(reportPayload.requestId)).toMatch(/^[0-9a-f-]{36}$/i);
 expect(JSON.stringify(reportPayload)).not.toContain('shopee.co.th');
 expect(calls.filter(x=>x.action==='reportLink')).toHaveLength(1);
});

test('platform Owner can acknowledge or retire a reported link without member or private-order details',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['custom:line'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'stewardship-owner-fixture',providers:['custom:line']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({json:{status:'ready',role:'OWNER',members:[]}}));
 await page.route('**/api/catalog/curated',r=>r.fulfill({json:{status:'ready',items:[],categories:[],truncated:false}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/admin/member-overview',r=>r.fulfill({json:{status:'ready',counts:{registered:8,enabled:8,newToday:2,new7d:8,new30d:8,activeVehicles:4,withPersonalVehicle:null,withCareRecord:null,withSavedProduct:null},asOf:'2026-12-15T00:00:00Z',minimumCohort:5}}));
 let linkReports=[
  {linkId:'00000000-0000-4000-8000-000000000211',title:'Synthetic oil filter',sellerName:'Synthetic seller',sellerId:'123',itemId:'456',variantId:'single',listingUrl:'https://shopee.co.th/product/123/456',affiliateUrl:'https://s.shopee.co.th/synthetic-affiliate-link',reportedAt:'2026-12-15T01:00:00.000Z'},
  {linkId:'00000000-0000-4000-8000-000000000212',title:'Synthetic brake pad',sellerName:'Second seller',sellerId:'124',itemId:'457',variantId:'front',listingUrl:'https://shopee.co.th/product/124/457',affiliateUrl:'https://s.shopee.co.th/synthetic-second-affiliate-link',reportedAt:'2026-12-15T01:05:00.000Z'}
 ];
 const actions:string[]=[];const reportDecisions:any[]=[];
 await page.route('**/api/admin/affiliate',async r=>{
  const payload=r.request().postDataJSON();actions.push(String(payload.action));
  if(payload.action==='retireLink'){
   reportDecisions.push(payload);
   linkReports=linkReports.filter(x=>x.linkId!==payload.linkId);
  }
  await r.fulfill({json:{status:'ready',accounts:[{id:'account-1',externalAccountRef:'fixture',status:'DRAFT',channelAuthorizationStatus:'UNVERIFIED'}],offers:[],links:[],observations:[],activationEnabled:false,payoutEnabled:false,queueEnabled:true,missingCount:0,tasks:[],linkReports}});
 });
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated',session_id:'10000000-0000-4000-8000-000000000001'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'custom:line'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 await page.goto('/admin');
 await expect(page.getByRole('region',{name:'ภาพรวมแพลตฟอร์ม'}).getByText('บัญชีที่ลงทะเบียน')).toBeVisible();
 await page.setViewportSize({width:390,height:844});
 const menu=page.getByRole('button',{name:'เมนู',exact:true});
 const nav=page.getByRole('navigation',{name:'เมนูหลังบ้าน'});
 if(await menu.isVisible())await menu.click();
 await nav.getByRole('button',{name:'จัดการ Affiliate Link',exact:true}).click();
 const panel=page.getByRole('region',{name:'จัดการ Affiliate'});
 await expect(panel.getByRole('button',{name:'ความต้องการสินค้า',exact:true})).toBeVisible();
 await panel.getByRole('button',{name:'ความต้องการสินค้า',exact:true}).click();
 const queue=panel.getByRole('region',{name:'รายงาน Affiliate Link'});
 const firstReport=queue.locator('article').filter({hasText:'Synthetic oil filter · Synthetic seller'});
 const secondReport=queue.locator('article').filter({hasText:'Synthetic brake pad · Second seller'});
 await expect(firstReport).toBeVisible();await expect(secondReport).toBeVisible();
 await expect(firstReport.getByRole('link',{name:'เปิด Affiliate Link'})).toHaveAttribute('href','https://s.shopee.co.th/synthetic-affiliate-link');
 await expect(firstReport.getByRole('link',{name:'เปิดสินค้าต้นฉบับ'})).toHaveAttribute('href','https://shopee.co.th/product/123/456');
 await expect(firstReport.getByText(/รายงานเป็นสัญญาณให้ตรวจสอบ/)).toBeVisible();
 await expect(queue.getByText(/00000000-0000-4000-8000-000000000001/)).toHaveCount(0);
 await page.once('dialog',dialog=>dialog.accept());
 await firstReport.getByRole('button',{name:'ปิดรายงาน (คงสถานะลิงก์)',exact:true}).click();
 await expect(firstReport).toHaveCount(0);await expect(secondReport).toBeVisible();
 await expect(page.getByText('ปิดรายงานหลังตรวจสอบแล้ว — ไม่ได้เปลี่ยนสถานะลิงก์',{exact:true})).toBeVisible();
 await page.once('dialog',dialog=>dialog.accept());
 await secondReport.getByRole('button',{name:'ระงับลิงก์ในแอป',exact:true}).click();
 await expect(secondReport).toHaveCount(0);
 await expect(queue.getByText('ยังไม่มีรายงานที่รอตรวจสอบ',{exact:true})).toBeVisible();
 await expect(page.getByText('ระงับลิงก์ใน SmartCarConnect แล้ว — ไม่ได้ยกเลิกลิงก์ใน Shopee Portal',{exact:true})).toBeVisible();
 expect(actions).toContain('list');
 expect(actions.filter(x=>x==='retireLink')).toHaveLength(2);
 expect(reportDecisions.map(x=>({linkId:x.linkId,decision:x.decision,confirmed:x.confirmed,expectedReportedAt:x.expectedReportedAt}))).toEqual([
  {linkId:'00000000-0000-4000-8000-000000000211',decision:'ACKNOWLEDGE',confirmed:true,expectedReportedAt:'2026-12-15T01:00:00.000Z'},
  {linkId:'00000000-0000-4000-8000-000000000212',decision:'RETIRE',confirmed:true,expectedReportedAt:'2026-12-15T01:05:00.000Z'}
 ]);
 expect(reportDecisions.every(x=>Object.keys(x).sort().join(',')==='action,confirmed,decision,expectedReportedAt,linkId,requestId')).toBe(true);
});
