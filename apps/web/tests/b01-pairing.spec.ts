import {expect,test} from '@playwright/test';

test('B01 verifies an owner-issued phone code using the existing driver session without asking for secrets',async({page})=>{
 const ref='dlgqnjsyseshrsetdvte',userId='00000000-0000-4000-8000-000000000101';
 const ticket='b01p.00000000-0000-4000-8000-000000000102.00000000-0000-4000-8000-000000000103.'+'a'.repeat(43);
 const deviceDigest='c'.repeat(64);
 const calls:unknown[]=[];
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://'+ref+'.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:false}}));
 await page.route('https://'+ref+'.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:'driver-fixture',providers:['google']}}));
 await page.route('**/api/b01/android/redeem',r=>{
  expect(r.request().headers().authorization).toMatch(/^Bearer /);
  calls.push(r.request().postDataJSON());
  return r.fulfill({json:{status:'ready',validUntil:'2026-12-30T00:00:00.000Z'}});
 });
 await page.addInitScript(({ref,userId})=>{
  const exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:userId,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-'+ref+'-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id:userId,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 },{ref,userId});
 await page.goto('/#b01-pair?'+new URLSearchParams({ticket,deviceDigest}));
 await expect(page.getByRole('heading',{name:'ยืนยันโทรศัพท์สำหรับ GPS เวลางาน'})).toBeVisible();
 await expect.poll(()=>page.evaluate(()=>location.hash)).toBe('');
 const button=page.getByRole('button',{name:'ยืนยันโทรศัพท์',exact:true});
 await expect(button).toBeDisabled();
 expect(calls).toHaveLength(0);
 await page.getByRole('checkbox',{name:'ยินยอมให้เก็บตำแหน่งเฉพาะเมื่อเริ่มงานและระบบยืนยันเวลางาน สามารถหยุดได้จากแอป'}).check();
 await button.click();
 await expect(page.getByText('ยืนยันแล้ว กลับไปที่แอป Android',{exact:false})).toBeVisible();
 expect(calls).toEqual([{ticket,deviceDigest,acceptWorkLocationConsent:true}]);
 expect(await page.evaluate(()=>JSON.stringify(localStorage)+JSON.stringify(sessionStorage))).not.toContain(ticket);
});
