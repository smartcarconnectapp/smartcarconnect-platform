import {test,expect} from '@playwright/test';
test.use({serviceWorkers:'block'});

for(const direct of [false,true])test('an '+(direct?'directly confirmed':'owner approved')+' driver finds the authorized vehicle on home without the invitation link',async({page,isMobile,baseURL})=>{
 const withSwitch=isMobile&&process.env.VITE_SCC_HOME_SHARE_ENABLED==='true';
 if(withSwitch)await page.addInitScript(installed=>{Object.defineProperty(navigator,'getInstalledRelatedApps',{value:async()=>installed?[{platform:'play',id:'app.smartcarconnect.releasebridge',version:'0.1.0-rc14'}]:[]});},direct);
 if(withSwitch)await page.route('https://smartcarconnect.vercel.app/**',async r=>{const u=new URL(r.request().url());if(u.pathname.startsWith('/api/'))return r.fallback();const response=await r.fetch({url:new URL(u.pathname+u.search,baseURL).href});return r.fulfill({response});});
 const id='00000000-0000-4000-8000-000000000002';
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{status:'unavailable'}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['facebook'],manualLinking:false}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:id,providers:['facebook']}}));
 await page.addInitScript(({owner})=>{
  const exp=Math.floor(Date.now()/1000)+3600;
  const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:owner,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id:owner,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 },{owner:id});
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 const invitation={invitationId:'30000000-0000-4000-8000-000000000134',vehicleId:'20000000-0000-4000-8000-000000000134',periodId:'10000000-0000-4000-8000-000000000134',vehicle:'Mitsubishi Tritron'};
 let admitted=false,confirmed=false;
 let ownerDetailCalls=0,ownerMapCalls=0,shareIssues=0;
 const audience='40000000-0000-4000-8000-000000000134';
 const scope={kind:'PERSONAL_GUEST',vehicleId:invitation.vehicleId,periodId:invitation.periodId,scopeId:invitation.invitationId};
 await page.route('**/api/b09/home-share/context',r=>{expect(r.request().postDataJSON()).toEqual(scope);return r.fulfill({json:{status:'ready',recipient:'เจ้าของรถ · บัญชีลงท้าย 00000134',audienceOwnerId:audience,deviceId:null,sharingState:'unavailable'}});});
 await page.route('**/api/b09/home-share/issue',r=>{shareIssues++;return r.fulfill({status:403,json:{status:'denied'}});});
 await page.route('**/api/vehicles/*owner-location',r=>{ownerMapCalls++;return r.fulfill({status:403,json:{status:'denied'}});});
 await page.route('**/api/vehicles/personal-owner-guest-location',r=>{ownerMapCalls++;return r.fulfill({status:403,json:{status:'denied'}});});
 await page.route('**/api/vehicles/owner-position-history',r=>{ownerMapCalls++;return r.fulfill({status:403,json:{status:'denied'}});});

 await page.route('**/api/garage/vehicles/**',r=>{ownerDetailCalls++;return r.fulfill({status:403,json:{status:'denied'}});});
 await page.route('**/api/vehicles/android-app',r=>{
  expect(r.request().headers().authorization).toMatch(/^Bearer /);
  const body=r.request().postDataJSON();
  if(body.action==='check'){expect(body).toEqual({action:'check',...scope});return r.fulfill({json:{status:'ready',release:'rc14'}});}
  expect(body).toEqual({action:'list-invited'});
  return r.fulfill({json:{status:'ready',vehicles:admitted?[invitation,{...invitation,invitationId:'30000000-0000-4000-8000-000000000135'},{...invitation,vehicleId:'invalid',vehicle:'NOT AUTHORIZED'}]:[]}});
 });
 await page.route('**/api/vehicles/driver-invitation-links',r=>{const body=r.request().postDataJSON();if(body.action==='link-request'){expect(confirmed).toBe(false);confirmed=true;if(direct)admitted=true;}else expect(body.action).toBe('link-preview');return r.fulfill({json:{status:'ready',state:admitted?'approved':confirmed?'pending':'new',days:1,...(direct&&!confirmed?{direct:true}:{}),...(admitted?{...invitation,endsAt:null}:{})}});});
 await page.goto((withSwitch?'https://smartcarconnect.vercel.app':'')+'/#scc-drive-invite=50000000-0000-4000-8000-000000000134');
 const invite=page.getByRole('region',{name:'คำเชิญขับรถ'});
 await expect(invite.getByText(/คุณได้รับคำเชิญให้ขับรถ 1 วัน/)).toBeVisible();
 await expect(invite.getByRole('button',{name:'ขอสิทธิ์ขับรถ'})).toHaveCount(0);
 await expect(invite.getByText(/การยืนยันจะไม่เปิดแชร์ตำแหน่ง/)).toBeVisible();
 await invite.getByRole('button',{name:'ยืนยันรับคำเชิญ',exact:true}).click();
 const region=page.getByRole('region',{name:'รถที่ได้รับสิทธิ์ขับ'});
 if(!direct){
  await expect(invite.getByText(/ยืนยันรับคำเชิญแล้ว รอเจ้าของรถยืนยันสิทธิ์/)).toBeVisible();
  await expect(page.getByText('ยังไม่มีรถส่วนตัวของคุณ')).toBeVisible();
  await expect(region).toHaveCount(0);
  admitted=true;
  await invite.getByRole('button',{name:'ตรวจสถานะ'}).click();
 }
 await expect(invite).toHaveCount(0);
 await expect(region.getByText('Mitsubishi Tritron',{exact:true})).toHaveCount(1);
 if(withSwitch){
  const toggle=region.getByRole('switch',{name:'แชร์ตำแหน่ง Mitsubishi Tritron'});
  await expect(toggle).toBeEnabled();await expect(toggle).not.toBeChecked();
  const a=await region.getByText('Mitsubishi Tritron',{exact:true}).boundingBox(),b=await toggle.boundingBox();
  expect(a&&b&&Math.abs((a.y+a.height/2)-(b.y+b.height/2))<3).toBeTruthy();
  await toggle.click();await expect(region.getByText(/แชร์ตำแหน่งรถคันนี้ให้ เจ้าของรถ · บัญชีลงท้าย/)).toBeVisible();
  await region.getByRole('button',{name:'ยืนยันและแชร์'}).click();
  await expect(region.getByRole('link',{name:'เชื่อมโทรศัพท์'})).toBeVisible();
  await expect(region.getByRole('button',{name:'ดาวน์โหลดแอปสำหรับ Android'}).filter({visible:true})).toHaveCount(0);
  if(direct){await expect(region.getByRole('button',{name:'ยังไม่มีแอป Android?'})).toHaveCount(0);}
  else{await region.getByRole('button',{name:'ยังไม่มีแอป Android?'}).click();await expect(region.getByRole('button',{name:'ดาวน์โหลดแอปสำหรับ Android'}).filter({visible:true})).toBeVisible();}
  expect(shareIssues).toBe(0);
  await region.getByRole('button',{name:'ปิด',exact:true}).click();
 }
 await expect(region.getByText('NOT AUTHORIZED')).toHaveCount(0);
 await region.locator('summary').click();
 await expect(region.getByText('คุณได้รับสิทธิ์ขับรถคันนี้ ไม่ได้เป็นเจ้าของรถ')).toBeVisible();
 if(withSwitch)await expect(region.getByRole('button',{name:'ดาวน์โหลดแอปสำหรับ Android'})).toHaveCount(0);
 await expect(region.getByText(/แก้ไขรถ|เลขไมล์|เลขทะเบียน/)).toHaveCount(0);
 await expect(region.getByRole('button',{name:'ตำแหน่งรถ',exact:true})).toHaveCount(0);
 expect(ownerDetailCalls).toBe(0);expect(ownerMapCalls).toBe(0);
 await page.reload();
 await expect(region.getByText('Mitsubishi Tritron',{exact:true})).toBeVisible();
 await expect(invite).toHaveCount(0);
 admitted=false;
 await page.evaluate(()=>window.dispatchEvent(new Event('scc:assigned-vehicle-refresh')));
 await expect(region).toHaveCount(0);
});
