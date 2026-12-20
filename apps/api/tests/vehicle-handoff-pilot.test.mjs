import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createHandoffOwnerStore,parseHandoffPilot} from '../dist/vehicle-handoff-owner.js';
const id=n=>'00000000-0000-0000-0000-00000000000'+n;
const [car,p,owner,accountant,s,foreignCar,foreignPeriod,token,other]=[1,2,3,4,5,6,7,8,9].map(id);
const create=()=>({SCC_VEHICLE_EVIDENCE_PILOT_ONLY:'true',SCC_VEHICLE_EVIDENCE_PILOT_VEHICLE:car,SCC_VEHICLE_EVIDENCE_PILOT_PERIOD:p,
 SCC_VEHICLE_EVIDENCE_PILOT_SUBJECTS:owner+','+accountant,
 SCC_VEHICLE_EVIDENCE_PILOT_UNTIL:new Date(Date.now()+3600000).toISOString().replace(/\.\d{3}Z$/,'Z')});
test('pilot config is explicit and never falls back on malformed scope',()=>{
 assert.equal(parseHandoffPilot({}),undefined);
 assert.equal(parseHandoffPilot({SCC_VEHICLE_EVIDENCE_PILOT_ONLY:'true'}),null);
 const cfg=create();
 assert.deepEqual([...parseHandoffPilot(cfg).subjects],[owner,accountant]);
 for(const o of [{...cfg,SCC_VEHICLE_EVIDENCE_PILOT_PERIOD:''},{...cfg,SCC_VEHICLE_EVIDENCE_PILOT_SUBJECTS:owner+','+owner},
   {...cfg,SCC_VEHICLE_EVIDENCE_PILOT_UNTIL:'2099-01-01T10:00:00Z'},{...cfg,SCC_VEHICLE_EVIDENCE_PILOT_UNTIL:'2026-02-30T01:00:00Z'}])
  assert.equal(parseHandoffPilot(o),null);
});
test('scoped M51 denies foreign identities and vehicles before database IO, including photo actions',async()=>{
 const calls=[];const q=async(sql,args)=>{calls.push({sql,args});return {rows:[{result:{status:'ready'}}]}};
 const pilot=parseHandoffPilot(create());
 const run=createHandoffOwnerStore(q,true,pilot);
 const upload={action:'photo-upload',vehicleId:car,periodId:p,jobId:token};
 assert.equal((await run(other,s,upload)).status,'denied');
 assert.equal((await run(owner,s,{...upload,vehicleId:foreignCar})).status,'denied');
 assert.equal((await run(owner,s,{...upload,periodId:foreignPeriod})).status,'denied');
 assert.equal((await run(other,s,{action:'account-request',token})).status,'denied');
 assert.equal((await run(owner,s,{action:'work-queue',after:foreignCar})).status,'denied');
 assert.equal((await createHandoffOwnerStore(q,true,{...pilot,until:0})(owner,s,upload)).status,'denied');
 assert.equal((await createHandoffOwnerStore(q,true,null)(owner,s,upload)).status,'disabled');
 assert.deepEqual(calls,[]);
 await run(accountant,s,{action:'account-request',token});
 assert.match(calls[0].sql,/vehicle_accountant_invite/);
 assert.deepEqual(calls[0].args,[accountant,s,'request',car,p,token,null]);
});
test('scoped work queue only returns the exact allowed vehicle and ownership period',async()=>{
 const q=async()=>({rows:[{result:{status:'ready',vehicles:[{vehicleId:foreignCar,periodId:foreignPeriod},{vehicleId:car,periodId:foreignPeriod},{vehicleId:car,periodId:p}]}}]});
 const run=createHandoffOwnerStore(q,true,parseHandoffPilot(create()));
 assert.deepEqual((await run(owner,s,{action:'work-queue'})).vehicles,[{vehicleId:car,periodId:p}]);
});
