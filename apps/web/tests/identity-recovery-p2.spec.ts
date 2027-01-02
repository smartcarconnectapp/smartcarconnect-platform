import {test,expect,type Page} from '@playwright/test';
const origin='https://dlgqnjsyseshrsetdvte.supabase.co';
const account='fixture-account-one';
async function setup(page:Page,initialStatus=200){
 let status=initialStatus,admittedAccount=account,admissions=0,providerLinks=0,localLogout=0;
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true}}));
 await page.route('**/api/identity/session',r=>{admissions++;return r.fulfill({status,json:status===200?{status:'active',accountId:admittedAccount,providers:['facebook']}:{error:'identity_unavailable'}});});
 await page.route(origin+'/**',r=>{
  const u=new URL(r.request().url());
  if(u.pathname.includes('/identities/authorize')){providerLinks++;return r.fulfill({status:400,json:{message:'fixture stop before OAuth'}});}
  if(u.pathname.endsWith('/logout')){expect(u.searchParams.get('scope')).toBe('local');localLogout++;return r.fulfill({status:204,body:''});}
  return r.abort();
 });
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/identity/requests/status',r=>r.fulfill({json:{status:'ready',exports:[],deletions:[],moreExports:false,moreDeletions:false}}));
 await page.addInitScript(()=>{
  if(sessionStorage.getItem('fixture-initialized'))return;sessionStorage.setItem('fixture-initialized','1');
  const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{full_name:'Fixture private profile'},created_at:'2026-01-01T00:00:00Z'}}));
 });
 return {get admissions(){return admissions;},get providerLinks(){return providerLinks;},get localLogout(){return localLogout;},setStatus(v:number){status=v;},setAccount(v:string){admittedAccount=v;}};
}
async function profile(page:Page){
 await page.locator('header').getByRole('button',{name:'เพิ่มเติม',exact:true}).click();
 await page.getByRole('button',{name:'โปรไฟล์และบัญชีของฉัน',exact:true}).click();
 await expect(page.getByText('บัญชีที่เชื่อมต่อ: Facebook')).toBeVisible();
}
test('return to foreground revalidates and removes private access after revoked session',async({page})=>{
 const f=await setup(page);await page.goto('/');await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toBeVisible();await profile(page);
 await expect(page.getByText('Fixture private profile')).toBeVisible();const before=f.admissions;f.setStatus(401);
 await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
 await expect.poll(()=>f.admissions).toBeGreaterThan(before);await expect(page.getByText('Fixture private profile')).toHaveCount(0);
 await expect(page.getByRole('button',{name:'เชื่อมบัญชี LINE'})).toHaveCount(0);
});
test('account link refuses a changed admission and can initiate only the same account flow',async({page})=>{
 const f=await setup(page);await page.goto('/');await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toBeVisible();await profile(page);
 const link=page.getByRole('button',{name:'เชื่อมบัญชี Google'});
 const before=f.admissions;f.setAccount('other-fixture-account');await link.click();
 await expect(page.getByText('ยังไม่สามารถเริ่มการยืนยันตัวตนได้ กรุณาลองใหม่')).toBeVisible();expect(f.admissions).toBeGreaterThan(before);expect(f.providerLinks).toBe(0);
 f.setAccount(account);await link.click();await expect.poll(()=>f.providerLinks).toBe(1);
});
test('unavailable identity has explicit local recovery without deleting or signing out other devices',async({page})=>{
 const f=await setup(page,503);await page.goto('/');await expect(page.getByText('ระบบสมาชิกยังไม่พร้อม กรุณาลองใหม่')).toBeVisible();
 const recovery=page.getByRole('button',{name:'ออกจากบัญชีบนเครื่องนี้เพื่อเข้าสู่ระบบใหม่'});await expect(recovery).toBeVisible();
 page.once('dialog',d=>d.accept());await recovery.click();await expect.poll(()=>f.localLogout).toBe(1);
 await expect(page.getByRole('button',{name:'เข้าสู่ระบบด้วย Google'})).toBeEnabled();await expect(recovery).toHaveCount(0);
 await expect(page.getByText(/ข้อมูลรถและสิทธิ์ยังอยู่กับบัญชีเดิม/)).toBeVisible();
});

test('verified account switch requires confirmation, clears private profile and opens Google chooser',async({page})=>{
 const f=await setup(page);let authorization:URL|null=null;
 await page.route(origin+'/auth/v1/authorize**',r=>{authorization=new URL(r.request().url());return r.fulfill({status:200,contentType:'text/html',body:'<h1>OAuth chooser fixture</h1>'});});
 await page.goto('/');await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toBeVisible();await profile(page);
 const change=page.getByRole('button',{name:'สลับบัญชี'});page.once('dialog',d=>d.dismiss());await change.click();expect(f.localLogout).toBe(0);await expect(page.getByText('Fixture private profile')).toBeVisible();
 page.once('dialog',d=>d.accept());await change.click();await expect.poll(()=>f.localLogout).toBe(1);await expect(page.getByText('Fixture private profile')).toHaveCount(0);
 await page.getByRole('button',{name:'เข้าสู่ระบบด้วย Google'}).click();await expect.poll(()=>authorization?.searchParams.get('prompt')).toBe('select_account');
});

test('auto reconnect after transient session failure without refreshing or repeating writes',async({page})=>{
 const f=await setup(page,503);
 let navs=0,writes=0;
 page.on('framenavigated',frame=>{if(frame===page.mainFrame())navs++;});
 page.on('request',req=>{if(req.method()==='POST'&&req.postData()?.includes('"action":"record"'))writes++;});
 await page.goto('/');
 await expect.poll(()=>f.admissions).toBeGreaterThan(0);
 const before=navs;
 f.setStatus(200);
 await expect(page.getByRole('heading',{name:'ยังไม่มีรถส่วนตัวของคุณ'})).toBeVisible({timeout:12000});
 expect(f.admissions).toBeGreaterThan(1);expect(navs).toBe(before);expect(writes).toBe(0);expect(f.localLogout).toBe(0);
});
test('no automatic session replay after a definitive rejection',async({page})=>{
 const f=await setup(page,401);
 await page.goto('/');
 await expect.poll(()=>f.admissions).toBeGreaterThan(0);
 await page.waitForTimeout(450);
 const n=f.admissions;f.setStatus(200);
 await page.waitForTimeout(3000);
 expect(f.admissions).toBe(n);
 await expect(page.getByText('Fixture private profile')).toHaveCount(0);
});
