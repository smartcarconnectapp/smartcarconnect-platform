import assert from 'node:assert/strict';
import test from 'node:test';
import { handleHomeShareHandoff } from '../src/home-share-handoff.ts';
import { canDownloadAndroid,createAuthorizedCompanyAndroidDownload,handleOwnerAndroidDownload } from '../src/owner-android-download.ts';
import { createClosedGpsDurableDeviceStore } from '../src/b09-durable-device.ts';
const U=(n)=>`10000000-0000-4000-a000-${String(n).padStart(12,'0')}`;
const [pilot,subject,session,device,veh,per,org,id]=Array.from({length:8},(_,n)=>U(n+1));
const body={kind:'COMPANY',vehicleId:veh,periodId:per,scopeId:org};
const issue={...body,deviceId:device,action:'start',consent:true,audienceOwnerId:null};
const web={origin:'https://smartcarconnect.vercel.app',authorization:'Bearer verified'};
const handset={authorization:'Bearer sccad1.'+device+'.'+'a'.repeat(43)};
const who=(subject)=>({verify:async()=>({kind:'verified',subject,sessionId:session})});
async function request(action,headers,body,result,enabled=false,i=who(subject),pilotSetting=pilot,company=enabled){
 const called=[];let code,data;
 await handleHomeShareHandoff({method:'POST',headers},
   {writeHead(n){code=n},end(s){data=JSON.parse(s)}},action,i,
   async (sql,args)=>{called.push({sql,args});return {rows:[{result:typeof result==='function'?result(sql):result}]}},
   async()=>body,pilotSetting,enabled,company);
 return {code,data,called};
}
test('M72 keeps pilot-only defaults; company expansion additionally requires its own gates and authentication',async()=>{
 assert.equal((await request('context',web,body,null)).code,403);
 assert.equal((await request('context',web,body,null,false,who(subject),'')).code,404);
 let r=await request('issue',web,issue,id,true,who(subject),'',false);
 assert.equal(r.code,403);assert.deepEqual(r.called,[]);
 r=await request('issue',web,{...issue,action:'stop'},id,true);
 assert.equal(r.code,400);assert.deepEqual(r.called,[]);
 r=await request('issue',{...web,origin:'https://other.invalid'},issue,id,true);
 assert.equal(r.code,403);assert.deepEqual(r.called,[]);
 r=await request('issue',web,issue,id,true,{verify:async()=>({kind:'invalid'})});
 assert.equal(r.code,401);assert.deepEqual(r.called,[]);
});
test('non-pilot context/issues are exact company org and never fall back to privileged legacy path',async()=>{
 let r=await request('context',web,body,{status:'ready',recipient:'Owner',deviceId:device,audienceOwnerId:null,sharingState:'stopped',grant_id:id},true);
 assert.equal(r.code,200);assert.deepEqual(r.data,{status:'ready',recipient:'Owner',deviceId:device,audienceOwnerId:null,sharingState:'stopped'});
 assert.match(r.called[0].sql,/home_share_company_grant_context/);
 assert.deepEqual(r.called[0].args,[subject,session,veh,per,org]);
 r=await request('issue',web,issue,id,true);
 assert.equal(r.code,200);assert.deepEqual(r.data,{status:'ready',requestId:id});
 assert.deepEqual(r.called[0].args,[subject,session,device,veh,per,org,'start',true]);
 r=await request('issue',web,issue,null,true);
 assert.equal(r.code,403);assert.equal(r.called.length,1);assert.match(r.called[0].sql,/home_share_company_grant_issue/);
});
test('RC14 bearer claim retains exact opaque request body and response; no pilot needed for exact grant mode',async()=>{
 let r=await request('claim',handset,{requestId:id},{...body,action:'stop',audienceOwnerId:null,grantId:id},true,who(subject),'');
 assert.equal(r.code,200);assert.deepEqual(r.data,{status:'ready',command:{...body,action:'stop',audienceOwnerId:null}});
 assert.deepEqual(r.called[0].args.slice(0,2),[id,device]);assert.match(r.called[0].args[2],/^[a-f0-9]{64}$/);
 r=await request('claim',handset,{requestId:id},{...body,kind:'PERSONAL',action:'stop',audienceOwnerId:null},true);
 assert.equal(r.code,403);assert.equal(r.called.length,1);
 r=await request('claim',handset,{requestId:id},sql=>sql.includes('company_grant_claim')?null:{...body,action:'stop',audienceOwnerId:null},true);
 assert.equal(r.code,200);assert.equal(r.called.length,2);assert.match(r.called[1].sql,/scc.home_share_claim/);
 r=await request('claim',handset,{requestId:id},sql=>sql.includes('company_grant_claim')?null:{...body,action:'stop',audienceOwnerId:null},true,who(subject),'');
 assert.equal(r.code,403);assert.equal(r.called.length,2);
});
test('first-time durable issue/claim opts into M72 only with all specific gates',async()=>{
 const opts={SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED:'true',SCC_B09_COMPANY_DRIVER_ENROLLMENT_ENABLED:'true',
   SCC_B09_COMPANY_PHONE_LOCATION_ENABLED:'true',SCC_COMPANY_GRANT_GPS_ENABLED:'true',SCC_HOME_SHARE_AUTHORIZED_ACCOUNTS_ENABLED:'true'};
 for(const open of [false,true]){
  const called=[];
  const env={...opts,SCC_HOME_SHARE_AUTHORIZED_ACCOUNTS_ENABLED:open?'true':'false'};
  const created=createClosedGpsDurableDeviceStore(env,async(sql,args)=>{
    called.push([sql,args]);return {rows:[{result:/status/.test(sql)?'pending':/claim/.test(sql)?device:true}]};
  });
  assert.ok(created?.enrollment);
  assert.equal(await created.enrollment.issue(subject,session,{kind:'COMPANY',vehicle:veh,scope:org,period:per,fleetUse:null},id,'a'.repeat(64)),true);
  assert.equal(await created.enrollment.status(subject,session,id),'pending');
  assert.equal(await created.enrollment.claim(id,'a'.repeat(64),device,'b'.repeat(64)),true);
  assert.equal(called.every(([sql])=>sql.includes('b09_m72')),open);
  assert.deepEqual(called[0][1],[subject,session,veh,org,per,id,'a'.repeat(64)]);
 }
});

test('new company grant APK read uses the exact scope with no membership and does not change legacy routes',async()=>{
 const env={SCC_HOME_SHARE_AUTHORIZED_ACCOUNTS_ENABLED:'true',SCC_COMPANY_GRANT_GPS_ENABLED:'true',SCC_B09_COMPANY_PHONE_LOCATION_ENABLED:'true'};
 let seen;
 const read=async(sql,args)=>{seen=[sql,args];return {rows:[{result:args[4]===org}]};};
 for(const flag of Object.keys(env))assert.equal(createAuthorizedCompanyAndroidDownload(read,{...env,[flag]:'false'}),undefined);
 const grant=createAuthorizedCompanyAndroidDownload(read,env);
 assert.equal(await canDownloadAndroid(undefined,undefined,subject,session,body,undefined,grant),true);
 assert.match(seen[0],/company_grant_android_download/);
 assert.deepEqual(seen[1],[subject,session,veh,per,org]);
 assert.equal(await canDownloadAndroid(undefined,undefined,subject,session,{...body,scopeId:id},undefined,grant),false);
 seen=undefined;
 assert.equal(await canDownloadAndroid(undefined,undefined,subject,session,{...body,kind:'PERSONAL'},undefined,grant),false);
 assert.equal(seen,undefined);
});

test('grant-only download check is available for the RC14 and RC15 artifacts but not RC13',async()=>{
 const flags=['SCC_HOME_SHARE_AUTHORIZED_ACCOUNTS_ENABLED','SCC_COMPANY_GRANT_GPS_ENABLED','SCC_B09_COMPANY_PHONE_LOCATION_ENABLED'];
 const originals=flags.map(name=>process.env[name]);flags.forEach(name=>{process.env[name]='true';});
 let queries=0;
 try{
  for(const [bytes,expected] of [[49561,403],[53657,200],[53655,200]]){
   let code,data;
   await handleOwnerAndroidDownload({method:'POST',url:'/api/vehicles/android-app',headers:web},
    {setHeader(){},writeHead(n){code=n},end(s){data=JSON.parse(s)}},who(subject),undefined,undefined,
    Buffer.alloc(bytes),async()=>({...body,action:'check'}),undefined,async()=>{
      queries++;return {rows:[{result:true}]};
    });
   assert.equal(code,expected);
   if(expected===200)assert.deepEqual(data,{status:'ready',release:bytes===53655?'rc15':'rc14'});
  }
  assert.equal(queries,2);
 }finally{flags.forEach((name,i)=>{if(originals[i]===undefined)delete process.env[name];else process.env[name]=originals[i];});}
});

test('nonpilot personal and invited guest use the exact existing M69 admission independently of company flags',async()=>{
 const ownerId=U(19),guestInvite=U(23);
 for(const [personalKind,scopeId,audienceOwnerId] of [['PERSONAL',org,null],['PERSONAL_GUEST',guestInvite,ownerId]]){
  const scope={...body,kind:personalKind,scopeId};
  const intent={...issue,...scope,audienceOwnerId};
  let r=await request('context',web,scope,{status:'ready',recipient:'Owner',deviceId:device,audienceOwnerId,sharingState:'stopped'},true,who(subject),'',false);
  assert.equal(r.code,200);assert.match(r.called[0].sql,/scc.home_share_context/);
  assert.deepEqual(r.called[0].args,[subject,session,personalKind,veh,per,scopeId]);
  r=await request('issue',web,intent,id,true,who(subject),'',false);
  assert.equal(r.code,200);assert.match(r.called[0].sql,/scc.home_share_issue/);
  assert.deepEqual(r.called[0].args,[subject,session,device,personalKind,veh,per,scopeId,'start',audienceOwnerId,true]);
  r=await request('issue',web,intent,null,true,who(subject),'',false);
  assert.equal(r.code,403);assert.equal(r.called.length,1);
  r=await request('issue',web,{...intent,audienceOwnerId:audienceOwnerId?null:ownerId},id,true,who(subject),'',false);
  assert.equal(r.code,400);assert.deepEqual(r.called,[]);
  r=await request('claim',handset,{requestId:id},{...scope,action:'start',audienceOwnerId},true,who(subject),'',false);
  assert.equal(r.code,200);assert.match(r.called[0].sql,/scc.home_share_claim/);
  assert.deepEqual(r.data,{status:'ready',command:{...scope,action:'start',audienceOwnerId}});
  r=await request('context',web,scope,null,false,who(subject),pilot,false);
  assert.equal(r.code,403);assert.deepEqual(r.called,[]);
 }
});
