import {createServer} from 'node:http';
import type {DatabaseHealth} from './database.js';
export function createApi(db:{health:()=>Promise<DatabaseHealth>},revision:string) {
 return createServer(async(req,res)=>{
  res.setHeader('Content-Type','application/json; charset=utf-8');
  res.setHeader('Cache-Control','no-store');
  res.setHeader('X-Content-Type-Options','nosniff');
  const send=(code:number,data:unknown)=>{res.writeHead(code);res.end(JSON.stringify(data));};
  if(req.method!=='GET')return send(405,{error:'method_not_allowed'});
  const path=req.url?.split('?')[0];
  if(path==='/api/health/live')return send(200,{status:'live',service:'smartcarconnect-api',revision});
  if(path==='/api/health/ready'){
    const result=await db.health().catch(()=>({status:'unavailable'} as const));
    return send(result.status==='ready'?200:503,{status:result.status,service:'smartcarconnect-api',revision});
  }
  return send(404,{error:'not_found'});
 });
}
