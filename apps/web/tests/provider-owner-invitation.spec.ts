import {test,expect,type Page} from '@playwright/test';
const origin='https://dlgqnjsyseshrsetdvte.supabase.co',provider='80000000-0000-4000-8000-000000000871',intake='81000000-0000-4000-8000-000000000871',existing='82000000-0000-4000-8000-000000000871',token='a'.repeat(64),link='/#scc-owner-invite='+token;
async function signInFixture(page:Page,account:string){await page.addInitScript(({account})=>{const id='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:id,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id,aud:'authenticated',role:'authenticated',app_metadata:{provider:account==='provider'?'google':'custom:line'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));},{account});}
async function setup(page:Page,account:string,hasExisting=false){
 const calls:Record<string,unknown>[]=[];let issued=false,claimed=false,closed=false;
 await page.route('**/api/partners/renewal-notices',r=>r.fulfill({status:404,json:{status:'unavailable'}}));
 await page.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line','facebook'],manualLinking:true}}));
 await page.route(origin+'/**',r=>r.abort());
 await page.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:account,providers:[account==='provider'?'google':'custom:line']}}));
 await page.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
 await page.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:null,vehicles:hasExisting||claimed?[{id:hasExisting?existing:intake,periodId:'period-fixture',nickname:hasExisting?'รถเดิมของฉัน':'M87 รถใหม่',status:'ACTIVE'}]:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
 await page.route('**/api/usage/list',r=>r.fulfill({json:{status:'ready',records:[]}}));
 await page.route('**/api/maintenance/list',r=>r.fulfill({json:{status:'ready',records:[]}}));
 await page.route('**/api/family',r=>r.fulfill({json:{status:'ready',incoming:[],outgoing:[],shared:[]}}));
 await page.route('**/api/fleet/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[],items:[],eligibleGarages:[]}}));
 await page.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
 await page.route('**/api/partners/workspace',r=>{const p=r.request().postDataJSON();if(p.action==='workspaces')return r.fulfill({json:{status:'ready',workspaces:account==='provider'?[{id:provider,name:'ร้านจำลอง'}]:[]}});return r.fulfill({json:{status:'ready',today:'2026-12-23',rows:account==='provider'?[{key:'I:'+intake,id:intake,kind:'INTAKE',state:issued&&!closed?'INVITED':'DRAFT',vehicleName:'M87 รถใหม่',ownerName:'ลูกค้า',tax:'2027-01-21',compulsory:'2027-01-21',insurance:null,followups:{tax:null,compulsory:null,insurance:null}}]:[],next:null}});});
 await page.route('**/api/partners/intake',r=>{const p=r.request().postDataJSON();calls.push(p);const expiresAt='2026-12-25T00:00:00Z';switch(p.action){
 case 'list':return r.fulfill({json:{status:'ready',intakes:[{id:intake,state:'DRAFT',vehicleName:'M87 รถใหม่',ownerName:'ลูกค้า',taxExpiresOn:'2027-01-21',compulsoryExpiresOn:'2027-01-21'}]}});
 case 'ownerLinkStatus':return r.fulfill({json:{status:'ready',open:issued&&!closed,expiresAt}});
 case 'ownerLinkIssue':issued=true;closed=false;return r.fulfill({json:{status:'ready',open:true,token,expiresAt}});
 case 'ownerLinkRevoke':closed=true;return r.fulfill({json:{status:'ready',open:false}});
 case 'ownerLinkPreview':return r.fulfill({json:{status:'ready',state:claimed?'CLAIMED':'OPEN',providerName:'ร้านจำลอง',vehicleName:'M87 รถใหม่',taxExpiresOn:'2027-01-21',compulsoryExpiresOn:'2027-01-21',serviceCount:0,owned:hasExisting?[{id:existing,title:'รถเดิมของฉัน'}]:[],ownedHasMore:false,companyVehicles:[]}});
 case 'ownerLinkClaim':claimed=true;return r.fulfill({json:{status:'ready',state:'CLAIMED'}});
 default:return r.fulfill({json:{status:'ready',intakes:[]}});}});
 return calls;
}
test('service provider creates one private owner link, shares manually and revokes without deleting car',async({page})=>{
 const calls=await setup(page,'provider');await page.addInitScript(()=>{Object.defineProperty(navigator,'share',{configurable:true,value:async(data:ShareData)=>{sessionStorage.setItem('fixture-shared-url',data.url??'');}});});await signInFixture(page,'provider');await page.goto('/');await page.getByRole('button',{name:'รถลูกค้า',exact:true}).click();await page.getByRole('button',{name:'M87 รถใหม่',exact:true}).click();
 const section=page.getByRole('region',{name:'เชิญเจ้าของรถผ่าน LINE'});await section.getByRole('button',{name:'สร้างลิงก์เชิญเจ้าของรถ',exact:true}).click();
 await expect(section.getByRole('button',{name:'แชร์ลิงก์ทาง LINE'})).toBeVisible();await section.getByRole('button',{name:'แชร์ลิงก์ทาง LINE'}).click();await expect.poll(()=>page.evaluate(()=>sessionStorage.getItem('fixture-shared-url'))).toBe(new URL(link,page.url()).href);await expect(section.getByRole('button',{name:'คัดลอกลิงก์'})).toBeVisible();await section.screenshot({path:test.info().outputPath('invite-link.png')});
 expect(calls.filter(p=>p.action==='ownerLinkIssue')).toEqual([{action:'ownerLinkIssue',intakeId:intake}]);
 await page.getByRole('button',{name:'กลับรายการรถลูกค้า'}).click();await expect(page.getByText('ลูกค้า · รอเจ้าของยืนยัน',{exact:true}).or(page.getByText('รอเจ้าของยืนยัน',{exact:true})).filter({visible:true})).toBeVisible();
 await page.getByRole('button',{name:'M87 รถใหม่',exact:true}).click();await expect(section.getByRole('button',{name:'สร้างลิงก์ใหม่'})).toBeVisible();
 page.once('dialog',d=>void d.accept());await section.getByRole('button',{name:'ปิดลิงก์'}).click();await expect(section.getByRole('button',{name:'สร้างลิงก์เชิญเจ้าของรถ',exact:true})).toBeVisible();
 expect(calls.some(p=>p.action==='cancel')).toBe(false);expect(calls.some(p=>p.action==='ownerLinkRevoke')).toBe(true);
});
test('guest link survives simulated LINE sign-in and confirms new car only by explicit action',async({page})=>{
 const calls=await setup(page,'owner');await page.goto(link);
 await expect(page.getByRole('region',{name:'คำเชิญรับข้อมูลรถ'})).toBeVisible();await expect(page.getByRole('button',{name:'เข้าสู่ระบบด้วย LINE',exact:true})).toBeEnabled();
 const login=page.getByRole('region',{name:'บัญชี SmartCarConnect'});await expect(login.getByRole('button').first()).toHaveText('เข้าสู่ระบบด้วย LINE');
 expect(new URL(page.url()).hash).toBe('');expect(calls.some(x=>x.action==='ownerLinkClaim')).toBe(false);
 await signInFixture(page,'owner');await page.reload();
 const entry=page.getByRole('region',{name:'คำเชิญรับข้อมูลรถ'});await expect(entry.getByText('ร้านจำลอง',{exact:false})).toBeVisible();await expect(entry.getByText('M87 รถใหม่',{exact:true})).toBeVisible();
 await expect(entry.getByRole('button',{name:'ยืนยันรับข้อมูลรถ'})).toBeEnabled();await entry.screenshot({path:test.info().outputPath('owner-confirm.png')});expect(calls.some(x=>x.action==='ownerLinkClaim')).toBe(false);
 await entry.getByRole('button',{name:'ยืนยันรับข้อมูลรถ'}).click();await expect(page.getByText('ยืนยันรับข้อมูลรถสำเร็จ',{exact:true})).toBeVisible();
 const claims=calls.filter(x=>x.action==='ownerLinkClaim');expect(claims).toHaveLength(1);expect(claims[0]).toMatchObject({token,newVehicle:true,vehicleId:null,importDates:true,categories:['BASIC','COMPLIANCE']});
 expect(await page.evaluate(()=>sessionStorage.getItem('scc.provider-owner-invite.v1'))).toBeNull();
});
test('existing owner explicitly selects owned car, no silent duplicate or imported dates',async({page})=>{
 const calls=await setup(page,'owner',true);await signInFixture(page,'owner');await page.goto(link);
 const box=page.getByRole('region',{name:'คำเชิญรับข้อมูลรถ'}),confirm=box.getByRole('button',{name:'ยืนยันรับข้อมูลรถ'});
 await expect(confirm).toBeDisabled();await box.getByLabel('เลือกรถของคุณ').selectOption(existing);await expect(confirm).toBeEnabled();
 await confirm.click();await expect(page.getByText('ยืนยันรับข้อมูลรถสำเร็จ',{exact:true})).toBeVisible();expect(calls.filter(x=>x.action==='ownerLinkClaim')[0]).toMatchObject({newVehicle:false,vehicleId:existing,importDates:false,categories:['BASIC','COMPLIANCE']});
});
