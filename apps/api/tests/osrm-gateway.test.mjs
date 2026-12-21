import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {createRouteSuggester} from '../dist/route-suggestion.js';
import {createRoadRouterGateway} from '../dist/osrm-gateway.js';

const anchors=[[15.8542,99.9832],[15.7047,100.1372]];
const endpoint='https://router.example.test/v1/road-route';
const key='fixture_'.repeat(6);
const env={SCC_OWNER_ROUTE_WATCH_ENABLED:'true',SCC_OWNER_ROUTE_SUGGEST_ENABLED:'true',
 SCC_OWNER_ROUTE_ROUTER:'osrm-hosted',SCC_OWNER_ROUTE_ROUTER_URL:endpoint,SCC_OWNER_ROUTE_ROUTER_KEY:key};
const specimen={code:'Ok',waypoints:anchors.map(([lat,lng])=>({location:[lng,lat]})),routes:[
 {geometry:{type:'LineString',coordinates:[[99.9832,15.8542],[100.05,15.804],[100.12,15.78],[100.1372,15.7047]]}}
]};
async function atGateway(t,upstream){
 const server=createRoadRouterGateway(key,upstream);
 server.listen(0,'127.0.0.1');await once(server,'listening');
 t.after(()=>new Promise(resolve=>server.close(resolve)));
 return 'http://127.0.0.1:'+server.address().port+'/v1/road-route';
}
const decode=(url,init)=>{
 assert.equal(url,endpoint);assert.equal(init.method,'POST');assert.equal(init.headers.authorization,'Bearer '+key);
 assert.equal(init.redirect,'error');assert.deepEqual(JSON.parse(init.body),{anchors});
};
test('hosted routing defaults closed and requires exact HTTPS path and deployment key',()=>{
 for(const overrides of [
  {SCC_OWNER_ROUTE_WATCH_ENABLED:'false'},{SCC_OWNER_ROUTE_SUGGEST_ENABLED:'false'},
  {SCC_OWNER_ROUTE_ROUTER_URL:'http://router.example.test/v1/road-route'},
  {SCC_OWNER_ROUTE_ROUTER_URL:endpoint+'?coord=1'},
  {SCC_OWNER_ROUTE_ROUTER_URL:'https://user@router.example.test/v1/road-route'},
  {SCC_OWNER_ROUTE_ROUTER_URL:'https://router.example.test/unapproved'},
  {SCC_OWNER_ROUTE_ROUTER_KEY:'short'}
 ])assert.equal(createRouteSuggester({...env,...overrides}),undefined);
});
test('authenticated POST, fixed local upstream, blocked invalid requests and bounded responses',async t=>{
 let hits=0,big=false;
 const url=await atGateway(t,async target=>{
  hits++;assert.equal(new URL(target).origin,'http://127.0.0.1:5000');assert.match(target,/99\.983200,15\.854200/);
  return big?new Response('x'.repeat(1_500_001)):Response.json(specimen);
 });
 const send=(target,auth,body)=>fetch(target,{method:'POST',headers:{authorization:auth,'content-type':'application/json'},body:JSON.stringify(body)});
 assert.equal((await send(url,'Bearer wrong',{anchors})).status,401);
 assert.equal((await send(url+'?anchors=irrelevant','Bearer '+key,{anchors})).status,404);
 assert.equal((await send(url,'Bearer '+key,{anchors,url:'http://example.test'})).status,400);
 assert.equal((await send(url,'Bearer '+key,{anchors:[[90,99],[15,100]]})).status,400);
 assert.equal((await send(url,'Bearer '+key,{anchors,pad:'x'.repeat(8192)})).status,413);
 assert.equal(hits,0);
 const router=createRouteSuggester(env,async (dst,init)=>{decode(dst,init);return fetch(url,init);});
 const line=await router(anchors);
 assert.ok(line.length>=4);assert.equal(hits,1);
 big=true;assert.equal(await router(anchors),null);assert.equal(hits,2);
});
test('candidate gateway returns a curved route from the local real Thai OSRM graph',
 {skip:process.env.SCC_TEST_REAL_OSRM!=='true'},async t=>{
 const url=await atGateway(t,fetch);
 const snapped=await Promise.all([[15.7013,100.124],[15.9300,99.9810]].map(async ([lat,lng])=>{
  const response=await fetch('http://127.0.0.1:5000/nearest/v1/driving/'+lng+','+lat+'?number=1');
  const nearest=await response.json();
  assert.equal(nearest.code,'Ok');
  assert.ok(nearest.waypoints[0].distance<5000);
  const [x,y]=nearest.waypoints[0].location;return [y,x];
 }));
 const line=await createRouteSuggester(env,async(dst,init)=>{
  assert.equal(dst,endpoint);assert.deepEqual(JSON.parse(init.body),{anchors:snapped});
  return fetch(url,init);
 })(snapped);
 assert.ok(line?.length>10&&line.length<=384);
 console.log('LOCAL_THAI_OSRM_GATEWAY_POINTS='+line.length);
});
