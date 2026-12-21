import test from 'node:test';
import assert from 'node:assert/strict';
import {MAX_ROUTE_SHAPE_POINTS,compactRoad,createRouteSuggester,parsePlanAnchors,parseTripAnchors} from '../dist/route-suggestion.js';
import {handleOwnerRouteWatch} from '../dist/owner-route-watch.js';

const anchors=[[15.700,100.100],[15.722,100.129]];
const env={SCC_OWNER_ROUTE_WATCH_ENABLED:'true',SCC_OWNER_ROUTE_SUGGEST_ENABLED:'true',SCC_OWNER_ROUTE_ROUTER:'osrm-loopback'};
const curved=[[100.1,15.7],[100.11,15.712],[100.123,15.714],[100.129,15.722]];
const data={code:'Ok',waypoints:anchors.map(x=>({location:x.slice().reverse()})),routes:[{geometry:{type:'LineString',coordinates:curved}}]};
test('loopback OSRM keeps road bends and does not fall back to a direct line',async()=>{
 let urls=[];
 const router=createRouteSuggester(env,async(url,options)=>{urls.push(url);assert.equal(options.redirect,'error');return Response.json(data);});
 assert.equal(createRouteSuggester({...env,SCC_OWNER_ROUTE_ROUTER:'https://public-router.example'}),undefined);
 assert.equal(createRouteSuggester({...env,SCC_OWNER_ROUTE_WATCH_ENABLED:'false'}),undefined);
 const line=await router(anchors);
 assert.deepEqual(line,curved.map(([lng,lat])=>[lat,lng]));
 assert.equal(urls.length,1);
 assert.equal(new URL(urls[0]).origin,'http://127.0.0.1:5000');
 assert.match(urls[0],/100\.100000,15\.700000;100\.129000,15\.722000/);
 assert.equal(await createRouteSuggester(env,async()=>Response.json({...data,code:'NoRoute'}))(anchors),null);
 assert.equal(await createRouteSuggester(env,async()=>Response.json({...data,waypoints:[{location:[110,18]},data.waypoints[1]]}))(anchors),null);
 assert.equal(parsePlanAnchors([[15.700,100.100],[15.700,100.100]]),null);
});
test('large shapes preserve the canonical bounds rather than saving an unreliable straight line',()=>{
 const straight=compactRoad([[15.7,100.1],[15.7,100.3]]);
 assert.ok(straight.length>=4);
 assert.ok(straight.slice(1).every((p,i)=>Math.abs(p[1]-straight[i][1])<=.1));
 const dense=n=>Array.from({length:n},(_,i)=>[i%2?15.71:15.70,Number((100.1+i*.0002).toFixed(6))]);
 assert.deepEqual(compactRoad(dense(MAX_ROUTE_SHAPE_POINTS)),dense(MAX_ROUTE_SHAPE_POINTS));
 assert.equal(compactRoad(dense(MAX_ROUTE_SHAPE_POINTS+1)),null);
 assert.equal(parsePlanAnchors(dense(8)),null);
});
const start=Date.parse('2026-12-20T12:00:00Z');
const at=(n)=>new Date(start+n*60000).toISOString();
const range={startedAt:at(0),endedAt:at(14)};
const history=[{at:at(1),lat:15.700,lng:100.100,accuracy:8},{at:at(6),lat:15.712,lng:100.104,accuracy:9},{at:at(11),lat:15.722,lng:100.129,accuracy:10}];
test('a completed trip needs reliable, continuous evidence across the selected period',()=>{
 assert.equal(parseTripAnchors(history,range).length,3);
 assert.equal(parseTripAnchors(history.map((p,i)=>i===1?{...p,accuracy:75}:p),range),null);
 assert.equal(parseTripAnchors(history,{...range,endedAt:at(30)}),null);
 assert.equal(parseTripAnchors(history,{...range,endedAt:null}),null);
});
test('trip data comes from the exact authorized owner reader and previews never write',async()=>{
 const id='10000000-0000-0000-0000-000000000001';
 const scope={kind:'PERSONAL',vehicleId:id,periodId:id,scopeId:id};
 let status,body,allowed=true,calls=[],routeVisits=0;
 const req={method:'POST',url:'/api/vehicles/owner-route-watch',headers:{authorization:'Bearer fixture'}};
 const res={setHeader(){},writeHead(x){status=x},end(x){body=JSON.parse(x)}};
 const identity={verify:async()=>({kind:'verified',subject:id,sessionId:id})};
 let revokeDuringRoute=false;
 let isTripEnded=true;
 const store=async(_sub,_sid,got,input)=>{
  assert.deepEqual(got,scope);calls.push(input.action);return allowed?{status:'ready',scope,revision:3,history,trips:[{id,...range,endedAt:isTripEnded?range.endedAt:null}]}:{status:'denied'};
 };
 const router=async p=>{routeVisits++;assert.equal(p.length,3);if(revokeDuringRoute)allowed=false;return anchors;};
 const call=(details,engine=router)=>handleOwnerRouteWatch(req,res,identity,store,async()=>({scope,details}),engine);
 await call({action:'suggest',tripId:id},null);assert.equal(status,404);assert.equal(routeVisits,0);
 await call({action:'suggest',tripId:id,history});assert.equal(status,400);assert.equal(routeVisits,0);
 allowed=false;await call({action:'suggest',tripId:id});assert.equal(status,403);assert.equal(routeVisits,0);
 allowed=true;isTripEnded=false;await call({action:'suggest',tripId:id});assert.equal(status,422);assert.equal(routeVisits,0);
 isTripEnded=true;await call({action:'suggest',tripId:id});assert.equal(status,200);assert.deepEqual(body.route,anchors);assert.equal(body.history,undefined);
 revokeDuringRoute=true;await call({action:'suggest',tripId:id});assert.equal(status,403);assert.deepEqual(body,{status:'denied'});
 assert.ok(calls.every(c=>c==='history'));
});
