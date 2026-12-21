
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import https from 'node:https';
import {once} from 'node:events';
import {randomBytes} from 'node:crypto';
import {createRoadRouterGateway} from '../../apps/api/dist/osrm-gateway.js';
import {createRouteSuggester,ROUTER_PATH} from '../../apps/api/dist/route-suggestion.js';
const key=randomBytes(32).toString('base64url');
const cert=readFileSync(process.env.SCC_VERIFY_CERT);
const tlsKey=readFileSync(process.env.SCC_VERIFY_KEY);
const native='http://127.0.0.1:5000';
const gateway=createRoadRouterGateway(key);
const serve=gateway.listeners('request')[0];
const front=https.createServer({cert,key:tlsKey},serve);
front.listen(0,'127.0.0.1');
await once(front,'listening');
const href='https://127.0.0.1:'+front.address().port+ROUTER_PATH;
const headers={authorization:'Bearer '+key,'content-type':'application/json'};
try{
 const nearest=async coords=>{
  const res=await fetch(native+'/nearest/v1/driving/'+coords.join(',')+'?number=1',{signal:AbortSignal.timeout(2000)});
  const p=await res.json();
  assert.equal(p.code,'Ok');return p.waypoints[0].location.slice().reverse();
 };
 // Public city coordinates, not a customer trip.
 const anchors=await Promise.all([[100.124,15.7013],[100.142,15.7112],[100.127,15.6647]].map(nearest));
 const post=(payload,h,uri=href)=>fetch(uri,{method:'POST',headers:h,body:JSON.stringify(payload),signal:AbortSignal.timeout(6000)});
 const noAuth=await post({anchors},{'content-type':'application/json'});
 assert.equal(noAuth.status,401);assert.equal(noAuth.headers.get('cache-control'),'no-store');
 assert.equal((await post({anchors},{...headers,authorization:'Bearer '+randomBytes(32).toString('base64url')})).status,401);
 assert.equal((await post({anchors:[[120,0],[15,100]]},headers)).status,400);
 assert.equal((await post({anchors},headers,href+'?fallback=public')).status,404);
 const enabled={SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED:'true',SCC_OWNER_ROUTE_ROUTER:'osrm-hosted',
  SCC_OWNER_ROUTE_ROUTER_URL:href,SCC_OWNER_ROUTE_ROUTER_KEY:key};
 assert.equal(createRouteSuggester({...enabled,SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED:'false'},fetch,'history'),undefined);
 assert.equal(createRouteSuggester({...enabled,SCC_OWNER_ROUTE_ROUTER_URL:href.replace('https','http')},fetch,'history'),undefined);
 const suggest=createRouteSuggester(enabled,fetch,'history');
 assert.ok(suggest);
 const start=performance.now();
 const line=await suggest(anchors);
 const milliseconds=Math.round(performance.now()-start);
 assert.ok(line?.length>=3);
 assert.equal(await suggest([[0,0],[0.2,0.2]]),null);
 console.log(JSON.stringify({httpsProtected:true,anonymous:401,wrongKey:401,badCoordinates:400,badPath:404,
   authorizedRoadVertices:line.length,milliseconds,invalidProviderRejected:true,offNetworkFallback:false}));
}finally{front.closeAllConnections();await new Promise(done=>front.close(done));}
