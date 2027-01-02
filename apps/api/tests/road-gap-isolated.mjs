// Synthetic, isolated only. Use the real PostgreSQL adapter and an injected map response.
import {Client} from 'pg';
import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';
import {roadGapReview} from '../dist/road-gap.js';
import {createRouteSuggester} from '../dist/route-suggestion.js';

const port=Number(process.env.SCC_FIXTURE_PORT),tag=process.env.SCC_FIXTURE_PROOF;
assert(port>1024&&port!==5432&&port<=65535&&/^[a-f0-9]{32}$/.test(tag??''));
const db=new Client({host:'127.0.0.1',database:'scc',user:'scc',port,ssl:false,connectionTimeoutMillis:4000});
const file=name=>readFile(new URL('../../../qualification/personal-location/'+name,import.meta.url),'utf8');
await db.connect();
try{
 const q=(sql,args)=>db.query(sql,args);
 const json=async(sql,args)=>(await q('select '+sql+' as val',args)).rows[0].val;
 assert(await json("inet_server_addr()='127.0.0.1'::inet AND current_user='scc' AND current_database()='scc' AND current_setting('scc.synthetic',true)=$1",[tag]));
 await q("BEGIN; SET LOCAL statement_timeout='6s'; SET LOCAL ROLE scc_migration_login");
 await q(await file('gps-offline.candidate.sql'));
 await q(await file('road-gap.candidate.sql'));
 await q('RESET ROLE');
 const fixture=await file('road-gap.test.sql');
 const from=fixture.indexOf('DO $test$'),to=fixture.indexOf(' SELECT count(*) INTO n0');
 assert(from>0&&to>from);
 await q(fixture.slice(from,to)+` PERFORM set_config('scc.road_test',jsonb_build_array(subj,sess,v,p,oid)::text,true);
 END $test$;`);
 const scope=await json("current_setting('scc.road_test')::jsonb");
 const observe=()=>json('scc.gps_current_mileage_v2($1,$2,$3,$4,$5)',scope);
 await q('GRANT EXECUTE ON FUNCTION scc.gps_current_mileage_v2(uuid,uuid,uuid,uuid,uuid),scc.road_gap_review_v1(uuid,uuid,uuid,uuid,uuid,text,bigint) TO scc_app_login; SET LOCAL ROLE scc_app_login');
 assert.equal((await observe()).estimatedKm,100006);
 let calls=0;
 const route=createRouteSuggester({SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED:'true',SCC_OWNER_ROUTE_ROUTER:'osrm-loopback'},
 async url=>{
  calls++;
  assert.match(String(url),/127\.0\.0\.1/);
  return new Response(JSON.stringify({code:'Ok',routes:[{geometry:{type:'LineString',coordinates:[[100,15.01],[100.014,15.01],[100.014,15.055],[100,15.055]]}}],waypoints:[{location:[100,15.01]},{location:[100,15.055]}]}),{headers:{'content-type':'application/json'}});
 },'history');
 const run=roadGapReview(q,route);
 assert.equal(await run([scope[0],scope[0],...scope.slice(2)]),false);
 assert.equal(calls,0);
 assert.equal(await run(scope),true);
 assert.equal((await observe()).estimatedKm,100009);
 assert.equal(await run(scope),false);assert.equal(calls,1);
 assert.equal((await observe()).estimatedKm,100009);
 await q('RESET ROLE');
 assert.equal(await json('(SELECT count(*)::int FROM scc."OdometerRecord" WHERE "vehicleId"=$1)',[scope[2]]),1);
 console.log('RC25 + restricted owner + injected private road response: 100006 -> 100009, repeat 100009, wrong session denied PASS');
}finally{await db.query('ROLLBACK').finally(()=>db.end());}
