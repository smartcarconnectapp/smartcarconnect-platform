import {test,expect} from '@playwright/test';
test.use({serviceWorkers:'block'});
test.skip(process.env.VITE_SCC_COMPANY_GRANT_GPS_ENABLED!=='true'||process.env.VITE_SCC_COMPANY_DRIVER_LINKS_ENABLED!=='true'||process.env.VITE_SCC_HOME_SHARE_ENABLED!=='true','Requires the new company grant and sharing flags');
test('accepted per-car grant appears on driver home without company membership or location read',async({page,isMobile,baseURL})=>{
 const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
 const account=id(10),organizationId=id(11),vehicleId=id(13),periodId=id(14),invitationId=id(15),deviceId=id(16);
 const grant={invitationId,organizationId,organizationName:'บริษัททดสอบ',vehicleId,periodId,vehicleName:'รถทดสอบ',state:'ACTIVE',endsAt:null};
 let reads=0,commands=0,grants=[grant];const reqs:Record<string,unknown>[]=[];
 await page.route('**/api/**',r=>r.fulfill({status:404,json:{status:'unavailable'}}));
 if(isMobile)await page.route('https://smartcarconnect.vercel.app/**',async r=>{
  const u=new URL(r.request().url());if(u.pathname.startsWith('/api/'))return r.fallback();
  return r.fulfill({response:await r.fetch({url:new URL(u.pathname+u.search,baseURL).href})});
 });
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:'https://dlgqnjsyseshrsetdvte.supabase.co',publishableKey:'sb_publishable_fixture_only',providers:['google'],manualLinking:false}}));
 await page.route('https://dlgqnjsyseshrsetdvte.supabase.co/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:account,providers:['google']}}));
 await page.addInitScript(id=>{
  const exp=Math.floor(Date.now()/1000)+3600,jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 },account);
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/partners/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[]}}));
 await page.route('**/api/fleet/workspace',r=>{
  const p=r.request().postDataJSON();
  if(p.action==='workspaces')return r.fulfill({json:{status:'ready',workspaces:[]}});
  if(p.action==='company-driver-mine')return r.fulfill({json:{status:'ready',items:grants}});
  if(p.action==='company-driver-close'){expect(p).toMatchObject({organizationId,invitationId});grants=[];return r.fulfill({json:{status:'ready'}});}
  return r.fulfill({status:403,json:{status:'denied'}});
 });
 await page.route('**/api/vehicles/*owner-location',r=>{reads++;return r.fulfill({status:403,json:{status:'denied'}});});
 await page.route('**/api/vehicles/owner-position-history',r=>{reads++;return r.fulfill({status:403,json:{status:'denied'}});});
 await page.route('**/api/b09/home-share/context',r=>{reqs.push(r.request().postDataJSON());return r.fulfill({json:{status:'ready',recipient:'บริษัททดสอบ',deviceId,audienceOwnerId:null,sharingState:'stopped'}});});
 await page.route('**/api/b09/home-share/issue',r=>{commands++;return r.fulfill({status:403,json:{status:'denied'}});});
 await page.goto(isMobile?'https://smartcarconnect.vercel.app/':'/');
 const region=page.getByRole('region',{name:'รถบริษัทที่ได้รับสิทธิ์ขับ'});
 await expect(region.getByText('รถทดสอบ',{exact:true})).toBeVisible();
 await expect(region.getByRole('button',{name:'ตำแหน่งรถ',exact:true})).toHaveCount(0);
 await expect(region.getByRole('img')).toHaveCount(0);
 expect(reads).toBe(0);
 if(isMobile){await expect(region.getByRole('switch',{name:'แชร์ตำแหน่ง รถทดสอบ'})).toBeVisible();expect(reqs[0]).toMatchObject({kind:'COMPANY',scopeId:organizationId,vehicleId,periodId});}
 else await expect(region.getByRole('switch')).toHaveCount(0);
 expect(commands).toBe(0);
 await region.locator('summary').click();page.once('dialog',d=>void d.accept());await region.getByRole('button',{name:'ยกเลิกสิทธิ์ขับของฉัน'}).click();await expect(region).toHaveCount(0);
});
