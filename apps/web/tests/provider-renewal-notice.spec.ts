import {test,expect,type Page} from '@playwright/test';
const origin='https://dlgqnjsyseshrsetdvte.supabase.co';
const provider='80000000-0000-4000-8000-000000000881',link='81000000-0000-4000-8000-000000000881',id='82000000-0000-4000-8000-000000000881';
const acceptedAt='2026-12-24T05:00:00Z',ackAt='2026-12-24T05:01:00Z';
test('provider sends once, owner explicitly acknowledges and provider refresh shows confirmed',async({page,browser})=>{
 let sent=false,acked=false,sendCount=0,ackCount=0;
 const notices=()=>({ready:true,tax:sent?{outcome:'accepted',acceptedAt,acknowledgedAt:acked?ackAt:null}:null,compulsory:sent?{outcome:'accepted',acceptedAt,acknowledgedAt:acked?ackAt:null}:null,insurance:null});
 async function setup(p:Page,who:'provider'|'owner'){
  await p.addInitScript(({who,origin})=>{const uid='00000000-0000-4000-8000-000000000001',exp=Math.floor(Date.now()/1000)+3600;const jwt=btoa(JSON.stringify({alg:'HS256',typ:'JWT'})).replace(/=/g,'')+'.'+btoa(JSON.stringify({sub:uid,exp,role:'authenticated'})).replace(/=/g,'')+'.fixture';localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:jwt,refresh_token:'fixture-only',token_type:'bearer',expires_at:exp,expires_in:3600,user:{id:uid,aud:'authenticated',role:'authenticated',app_metadata:{provider:who==='owner'?'custom:line':'google'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));},{who,origin});
  await p.route('**/api/identity/config',r=>r.fulfill({json:{url:origin,publishableKey:'sb_publishable_fixture_only',providers:['google','custom:line'],manualLinking:true}}));
  await p.route(origin+'/**',r=>r.abort());
  await p.route('**/api/identity/session',r=>r.fulfill({json:{status:'active',accountId:who,providers:[who==='owner'?'custom:line':'google']}}));
  await p.route('**/api/admin/team',r=>r.fulfill({status:403,json:{error:'team_denied'}}));
  await p.route('**/api/garage',r=>r.fulfill({json:{status:'ready',garageId:'garage-fixture',selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}}));
  await p.route('**/api/family',r=>r.fulfill({json:{status:'ready',incoming:[],outgoing:[],shared:[]}}));
  await p.route('**/api/fleet/workspace',r=>r.fulfill({json:{status:'ready',workspaces:[],items:[],eligibleGarages:[]}}));
  await p.route('**/api/health/ready',r=>r.fulfill({json:{status:'ready',revision:'fixture'}}));
  await p.route('**/api/partners/workspace',r=>{const b=r.request().postDataJSON();if(b.action==='workspaces')return r.fulfill({json:{status:'ready',workspaces:who==='provider'?[{id:provider,name:'ร้านจำลอง'}]:[]}});return r.fulfill({json:{status:'ready',today:'2026-12-24',rows:who==='provider'?[{key:'L:'+link,id:link,kind:'LINK',state:'ACTIVE',vehicleName:'รถทดสอบแจ้งเตือน',ownerName:'ลูกค้าทดสอบ',tax:'2027-01-25',compulsory:'2027-01-25',insurance:null,followups:{tax:null,compulsory:null,insurance:null},renewalNotices:notices()}]:[],next:null}});});
  await p.route('**/api/partners/renewal-notices',r=>{const b=r.request().postDataJSON();switch(b.action){
   case 'send':expect(who).toBe('provider');expect(b).toEqual({action:'send',providerId:provider,key:'L:'+link,documentType:'TAX_AND_COMPULSORY',expiresOn:'2027-01-25'});sendCount++;sent=true;return r.fulfill({json:{status:'ready',notices:notices()}});
   case 'status':return r.fulfill({json:{status:'ready',registered:true,publicKey:'A'.repeat(87)}});
   case 'inbox':return r.fulfill({json:{status:'ready',events:sent&&who==='owner'?[{id,providerName:'ร้านจำลอง',vehicleName:'รถทดสอบแจ้งเตือน',types:['ROAD_TAX','COMPULSORY_INSURANCE'],expiresOn:'2027-01-25',requestedAt:acceptedAt,acknowledgedAt:acked?ackAt:null}]:[]}});
   case 'ack':expect(who).toBe('owner');expect(b.id).toBe(id);ackCount++;acked=true;return r.fulfill({json:{status:'ready',id,acknowledgedAt:ackAt}});
   default:return r.fulfill({status:400,json:{status:'invalid'}});
  }});
 }
 await setup(page,'provider');await page.goto('/');await page.getByRole('button',{name:'รถลูกค้า',exact:true}).click();
 const action=page.getByRole('button',{name:'ภาษี + พ.ร.บ. แจ้งเตือน รถทดสอบแจ้งเตือน',exact:true});
 await expect(action).toBeVisible();await action.click();await expect(page.getByText('ส่งแล้ว · รอรับทราบ',{exact:true}).filter({visible:true})).toBeVisible();expect(sendCount).toBe(1);await expect(action).toHaveCount(0);
 // Different isolated account/context; opening a notification is not an acknowledgement.
 const ctx=await browser.newContext({viewport:page.viewportSize()??{width:390,height:844},serviceWorkers:'block'});
 try{const owner=await ctx.newPage();await setup(owner,'owner');await owner.goto('/#scc-renewal-alerts');
  const inbox=owner.getByRole('region',{name:'แจ้งเตือนต่ออายุรถ'});await expect(inbox.getByText('รถทดสอบแจ้งเตือน',{exact:true})).toBeVisible();expect(ackCount).toBe(0);
  await inbox.getByRole('button',{name:'รับทราบ',exact:true}).click();await expect(inbox.getByText(/รับทราบแล้ว/)).toBeVisible();expect(ackCount).toBe(1);await expect(inbox.getByRole('button',{name:'รับทราบ',exact:true})).toHaveCount(0);
  await page.getByRole('button',{name:'อัปเดตสถานะแจ้งเตือน'}).click();await expect(page.getByText(/✓ รับทราบแล้ว/).filter({visible:true})).toBeVisible();expect(sendCount).toBe(1);await page.screenshot({path:test.info().outputPath('provider-ack.png')});
 }finally{await ctx.close();}
});
