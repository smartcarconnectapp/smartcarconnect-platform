import {strict as a} from 'node:assert';
import {test} from 'node:test';
import {matchingTrial,readLocation,isStale} from '../src/b09-location-model.ts';
const u=(n)=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const now=Date.parse('2026-12-19T00:17:00Z');
const expires='2026-12-19T00:35:00Z';
const garage={kind:'PERSONAL',scopeId:u(4),vehicleId:u(1),periodId:u(2)};
const fleet={kind:'COMPANY',organizationId:u(5),fleetUseId:u(6),vehicleId:u(1),periodId:u(2)};
const common={trialId:u(3),vehicleId:u(1),periodId:u(2),endsAt:expires};
const row={...common,scopeKind:'COMPANY',organizationId:u(5),fleetUseId:u(6)};
test('same physical car is not authorized across context, companies, linkage or period',()=>{
 a.equal(matchingTrial([row],fleet,now),u(3));
 a.equal(matchingTrial([row],garage,now),null);
 a.equal(matchingTrial([row],{...fleet,organizationId:u(7)},now),null);
 a.equal(matchingTrial([row],{...fleet,periodId:u(7)},now),null);
 a.equal(matchingTrial([row],{...fleet,fleetUseId:undefined},now),null);
 a.equal(matchingTrial([row],{...fleet,fleetUseId:u(8)},now),null);
 a.equal(matchingTrial([{...common,scopeKind:'PERSONAL',scopeId:u(4)}],garage,now),u(3));
});
test('no fallback to names for legacy response; ambiguous or expired never selected',()=>{
 a.equal(matchingTrial([{...row,scope:'บริษัท',organizationId:undefined}],fleet,now),null);
 a.equal(matchingTrial([{...row,endsAt:'2026-12-19T00:10:00Z'}],fleet,now),null);
 a.throws(()=>matchingTrial([row,row],fleet,now),/Ambiguous/);
});
const point={occurredAt:'2026-12-19T00:12:00Z',latitude:13.75,longitude:100.5,accuracyMeters:12};
test('never infer live share or installation eligibility from point freshness',()=>{
 const old=readLocation({status:'ready',latest:point},now);
 a.equal(old.state,'unknown');a.equal(old.apkAvailable,false);a.equal(old.phoneLinked,undefined);
 a.equal(isStale(old.point,now),false);
 a.equal(isStale(old.point,now+2*60_000+1),true);
 const stopped=readLocation({status:'ready',latest:point,sharingState:'stopped',apkAvailable:true,phoneLinked:true},now);
 a.equal(stopped.state,'stopped');a.equal(stopped.apkAvailable,true);a.equal(stopped.phoneLinked,true);
});
test('deny/error and out-of-range points never become coordinates',()=>{
 a.equal(readLocation({status:'ready',latest:null,sharingState:'not_started'},now).point,null);
 for(const invalid of [{...point,latitude:91},{...point,longitude:'100'},{...point,accuracyMeters:-1},{...point,occurredAt:'junk'},{...point,occurredAt:expires}])
   a.throws(()=>readLocation({status:'ready',latest:invalid},now),/Invalid location point/);
 a.throws(()=>readLocation({status:'denied',latest:point},now),/Invalid location response/);
});
