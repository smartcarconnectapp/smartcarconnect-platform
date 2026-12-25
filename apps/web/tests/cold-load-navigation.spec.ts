import {test,expect} from '@playwright/test';
test.use({serviceWorkers:'block'});
test.skip(process.env.VITE_SCC_ANDROID_EMPLOYEE_INVITATIONS_ENABLED!=='true','Requires personal invitation fixture');
const owner='00000000-0000-4000-8000-000000000111';
const invitation={invitationId:'00000000-0000-4000-8000-000000000112',vehicleId:'00000000-0000-4000-8000-000000000113',periodId:'00000000-0000-4000-8000-000000000114',vehicle:'รถจำลอง',direction:'incoming',accepted:false,startsAt:'2026-12-24T00:00:00.000Z',endsAt:'2026-12-30T00:00:00.000Z'};
async function setup(page:import('@playwright/test').Page){
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{status:'unavailable'}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:true}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:owner,providers:['google']}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/partners/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[]}}));
 await page.route('**/api/fleet/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[],items:[],eligibleGarages:[]}}));
 await page.route('**/api/saved-products',r=>r.fulfill({json:{status:'ready',items:[],categories:[],ownedVehicles:[]}}));
 await page.addInitScript((id)=>{const exp=Math.floor(Date.now()/1000)+3600;const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));},owner);
}
test('background invitation read is not mistaken for an unsaved write when opening saved products',async({page})=>{
 await setup(page);
 let release!:()=>void;const held=new Promise<void>(r=>{release=r;});let reads=0;
 await page.route('**/api/b09/personal-drive',async r=>{expect(r.request().postDataJSON()).toEqual({action:'list'});reads++;await held;await r.fulfill({json:{status:'ready',invitations:[]}}).catch(()=>{});});
 const request=page.waitForRequest(r=>r.url().endsWith('/api/b09/personal-drive'));
 await page.goto('/');await request;
 try{await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();await expect(page.getByRole('heading',{name:'สินค้าที่บันทึก',exact:true})).toBeVisible({timeout:5000});expect(reads).toBeGreaterThan(0);}
 finally{release();}
});
test('explicit invitation accept still guards navigation until write returns',async({page})=>{
 await setup(page);
 let release!:()=>void;const held=new Promise<void>(r=>{release=r;});let accepted=false;
 await page.route('**/api/b09/personal-drive',async r=>{const b=r.request().postDataJSON();if(b.action==='accept'){await held;accepted=true;await r.fulfill({json:{status:'ready'}});return;}expect(b.action).toBe('list');await r.fulfill({json:{status:'ready',invitations:[{...invitation,accepted}]}});});
 await page.goto('/');
 await page.getByRole('button',{name:'ดูคำเชิญขับรถ'}).click();
 const request=page.waitForRequest(r=>r.url().endsWith('/api/b09/personal-drive')&&r.postDataJSON().action==='accept');
 await page.getByRole('button',{name:'ตอบรับคำเชิญ',exact:true}).click();await request;
 try{await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();await expect(page.getByRole('alert').filter({hasText:'กรุณาบันทึก ตรวจสอบรายการเดิม หรือยกเลิกก่อนออกจากหน้านี้'})).toBeVisible();await expect(page.getByRole('heading',{name:'สินค้าที่บันทึก',exact:true})).toHaveCount(0);}
 finally{release();}
 await expect(page.getByText('ตอบรับสิทธิ์ขับรถแล้ว',{exact:true})).toBeVisible();
 await page.getByRole('button',{name:'สินค้าที่บันทึก',exact:true}).click();
 await expect(page.getByRole('heading',{name:'สินค้าที่บันทึก',exact:true})).toBeVisible();
});