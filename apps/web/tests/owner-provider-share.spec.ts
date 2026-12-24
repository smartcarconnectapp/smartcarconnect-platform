import {test,expect,type Page} from '@playwright/test';
const origin='https://dlgqnjsyseshrsetdvte.supabase.co',provider='80000000-0000-4000-8000-000000000891',other='80000000-0000-4000-8000-000000000892',vehicle='82000000-0000-4000-8000-000000000891',token='b'.repeat(64),link='/#scc-provider-share='+token;
async function signIn(page:Page,account:string){await page.addInitScript(({account})=>{const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:account==='provider'?'google':'custom:line'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));},{account});}
async function setup(page:Page,account:string){
 const calls:Record<string,unknown>[]=[];let opened=false,claimed=false;
 await page.route('**/api/partners/renewal-notices',r=>r.fulfill({status:404,json:{status:'unavailable'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true}}));
 await page.route(origin+'/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:account,providers:[account==='provider'?'google':'custom:line']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:null,vehicles:account==='owner'?[{id:vehicle,periodId:'period-fixture',nickname:'รถ M89 จำลอง',status:'ACTIVE'}]:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/garage/vehicles/select',r=>r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:vehicle,vehicles:[{id:vehicle,periodId:'period-fixture',nickname:'รถ M89 จำลอง',status:'ACTIVE'}],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/usage/list',r=>r.fulfill({json:{status:'ready',records:[]}}));
 await page.route('**/api/maintenance/list',r=>r.fulfill({json:{status:'ready',records:[]}}));
 await page.route('**/api/family',r=>r.fulfill({json:{status:'ready',incoming:[],outgoing:[],shared:[]}}));
 await page.route('**/api/fleet/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[],items:[],eligibleGarages:[]}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route('**/api/partners/workspace',r=>{const b=r.request().postDataJSON();calls.push(b);if(b.action==='workspaces')return r.fulfill({json:{status:'ready',workspaces:account==='provider'?[{id:provider,name:'ตรอ. จำลอง'},{id:other,name:'ร้านอื่น'}]:[]}});return r.fulfill({json:{status:'ready',today:'2026-12-24',rows:claimed?[{key:'L:'+vehicle,id:vehicle,kind:'LINK',state:'ACTIVE',vehicleName:'รถ M89 จำลอง',ownerName:'เจ้าของจำลอง',tax:null,compulsory:null,insurance:null,followups:{}}]:[],next:null}});});
 await page.route('**/api/partners/intake',r=>r.fulfill({json:{status:'ready',intakes:[]}}));
 await page.route('**/api/partners/links',r=>{const b=r.request().postDataJSON();calls.push(b);switch(b.action){
 case 'list':return r.fulfill({json:{status:'ready',links:[],people:[]}});
 case 'providerShareStatus':return r.fulfill({json:{status:'ready',open:opened}});
 case 'providerShareIssue':opened=true;return r.fulfill({json:{status:'ready',open:true,token}});
 case 'providerShareRevoke':opened=false;return r.fulfill({json:{status:'ready',open:false}});
 case 'providerSharePreview':return r.fulfill({json:{status:'ready',state:'OPEN',providers:account==='provider'?[{id:provider,name:'ตรอ. จำลอง'},{id:other,name:'ร้านอื่น'}]:[]}});
 case 'providerShareClaim':claimed=true;return r.fulfill({json:{status:'ready',state:'CLAIMED',providerId:provider,providerName:'ตรอ. จำลอง',vehicleName:'รถ M89 จำลอง'}});
 default:return r.fulfill({status:400,json:{status:'invalid'}});}});
 return calls;
}
test('owner uses vehicle connections to create and share one link then revoke',async({page})=>{
 const calls=await setup(page,'owner');await signIn(page,'owner');await page.addInitScript(()=>Object.defineProperty(navigator,'share',{configurable:true,value:async(data:ShareData)=>sessionStorage.setItem('m89-shared',data.url??'')}));
 await page.goto('/');await page.getByText('รถ M89 จำลอง',{exact:true}).click();const visible=page.getByRole("button",{name:"เชื่อมโยงรถ",exact:true});await expect(visible).toBeVisible();await expect(page.getByRole("button",{name:"ผู้ที่เชื่อมโยงกับรถ",exact:true})).toHaveCount(0);await visible.click();
 await page.getByRole('button',{name:'เชิญสถานบริการผ่าน LINE'}).click();const box=page.getByRole('region',{name:'เชิญสถานบริการผ่าน LINE'});
 page.once('dialog',d=>void d.accept());await box.getByRole('button',{name:'สร้างลิงก์',exact:true}).click();
 await box.getByRole('button',{name:'แชร์ลิงก์ทาง LINE'}).click();await expect.poll(()=>page.evaluate(()=>sessionStorage.getItem('m89-shared'))).toBe(new URL(link,page.url()).href);
 expect(calls.filter(x=>x.action==='providerShareIssue')).toEqual([{action:'providerShareIssue',vehicleId:vehicle}]);
 page.once('dialog',d=>void d.accept());await box.getByRole('button',{name:'ปิดลิงก์',exact:true}).click();await expect(box.getByRole('button',{name:'สร้างลิงก์',exact:true})).toBeVisible();
});
test('recipient signs in, chooses provider, explicitly confirms and finds existing vehicle even with unknown expiry',async({page})=>{
 const calls=await setup(page,'provider');await page.goto(link);const box=page.getByRole('region',{name:'คำเชิญจากเจ้าของรถ'});await expect(box).toBeVisible();expect(new URL(page.url()).hash).toBe('');
 await signIn(page,'provider');await page.reload();const confirm=box.getByRole('button',{name:'ยืนยันรับสิทธิ์'});await expect(confirm).toBeDisabled();await box.getByLabel('สถานบริการที่รับสิทธิ์').selectOption(provider);await expect(confirm).toBeEnabled();expect(calls.some(x=>x.action==='providerShareClaim')).toBe(false);
 await confirm.click();await expect(page.getByText('รถ M89 จำลอง',{exact:true}).filter({visible:true})).toBeVisible();expect(calls.filter(x=>x.action==='providerShareClaim')).toEqual([{action:'providerShareClaim',token,providerId:provider}]);expect(calls.some(x=>x.action==='customerRows'&&x.due==='ALL'&&x.query==='รถ M89 จำลอง')).toBe(true);expect(await page.evaluate(()=>sessionStorage.getItem('scc.owner-provider-share.v1'))).toBeNull();
});
