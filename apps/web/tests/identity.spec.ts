import {test,expect} from '@playwright/test';
test('identity panel never claims provider login when configuration is missing',async({page,context})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,contentType:'application/json',body:'{"error":"identity_unconfigured"}'}));
 await page.goto('/');
 await expect(page.getByRole('heading',{name:'บัญชี SmartCarConnect'})).toBeVisible();
 await expect(page.getByText('ระบบสมาชิกยังไม่พร้อม กรุณาลองใหม่')).toBeVisible();
 for(const name of ['Google','LINE','Facebook'])await expect(page.getByRole('button',{name:'เข้าสู่ระบบด้วย '+name})).toBeDisabled();
 await expect(page.getByText(/สำรวจแอปแบบผู้เยี่ยมชม/)).toBeVisible();
 await context.setOffline(true);
 await expect(page.getByText(/ออฟไลน์ — สำรวจหน้าแอปได้/)).toBeVisible();
});

test('OAuth conflict feedback is visible from query and fragment redirects',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,contentType:'application/json',body:'{}'}));
 for(const suffix of ['?error_code=identity_already_exists','#error=server_error&error_description=Identity+is+already+linked+to+another+user']){
  await page.goto('/'+suffix);
  await expect(page.getByText(/ไม่สามารถเชื่อมบัญชีได้ เนื่องจากช่องทางนี้เชื่อมกับบัญชี SmartCarConnect อยู่แล้ว/)).toBeVisible();
  await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).toHaveCount(0);
 }
});
test('OAuth error descriptions are not reflected into the page',async({page})=>{
 await page.route('**/api/identity/config',r=>r.fulfill({status:503,contentType:'application/json',body:'{}'}));
 await page.goto('/?error=server_error&error_description=PRIVATE_PROVIDER_ERROR');
 await expect(page.getByText('การยืนยันตัวตนไม่สำเร็จ กรุณาลองใหม่')).toBeVisible();
 await expect(page.getByText('PRIVATE_PROVIDER_ERROR')).toHaveCount(0);
});

test('verified session keeps account controls out of home and accessible in profile',async({page,context})=>{
 // Isolated UI fixture: no real OAuth credentials or live account writes.
 await page.route('**/api/identity/config',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify({url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true})}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify({status:'active',accountId:'fixture',providers:['facebook']})}));
 await page.addInitScript(()=>{
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 });
 await page.route('**/api/garage',r=>r.fulfill({status:200,contentType:'application/json',body:JSON.stringify({status:'ready',garageId:null,selectedVehicleId:null,vehicles:[]})}));
 await page.setViewportSize({width:390,height:844});
 const verified=page.waitForResponse(r=>r.url().endsWith('/api/identity/session')&&r.status()===200);
 await page.goto('/');await verified;
 await expect(page.getByRole('heading',{name:'ยังไม่มีรถในโรงรถ'})).toBeVisible();
 await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).toHaveCount(0);
 await expect(page.getByRole('button',{name:'เข้าสู่ระบบด้วย Google'})).toHaveCount(0);
 await page.getByRole('button',{name:'โปรไฟล์',exact:true}).click();
 await expect(page.getByRole('heading',{name:'โปรไฟล์ของฉัน'})).toBeVisible();
 await expect(page.getByText('บัญชีที่เชื่อมต่อ: Facebook')).toBeVisible();
 await expect(page.getByRole('button',{name:'เชื่อมบัญชี LINE'})).toBeVisible();
 await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).toBeVisible();
 await expect(page.getByRole('button',{name:'ขอรับข้อมูลบัญชี'})).toBeVisible();
 await expect(page.getByRole('heading',{name:'ยังไม่มีรถในโรงรถ'})).toHaveCount(0);
 await page.getByRole('button',{name:'กลับหน้าหลัก'}).click();
 await expect(page.getByRole('heading',{name:'ยังไม่มีรถในโรงรถ'})).toBeVisible();
 await expect(page.getByRole('button',{name:'เชื่อมบัญชี LINE'})).toHaveCount(0);
 await page.reload();
 await expect(page.getByRole('heading',{name:'ยังไม่มีรถในโรงรถ'})).toBeVisible();
 await page.getByRole('button',{name:'โปรไฟล์',exact:true}).click();
 await expect(page.getByText('บัญชีที่เชื่อมต่อ: Facebook')).toBeVisible();
 await context.setOffline(true);
 await expect(page.getByText(/ออฟไลน์ — สำรวจหน้าแอปได้/)).toBeVisible();
 await expect(page.getByRole('button',{name:'ออกจากระบบทุกอุปกรณ์'})).toHaveCount(0);
});
