import {useState,useEffect,useContext} from 'react';
import {Button} from './components/ui/button';
import {NavigationContext} from './navigation';
import type {GarageAccess} from './identity';
export type Role='OWNER'|'ADMIN'|'STAFF';
type Member={accountId:string;role:'ADMIN'|'STAFF';assignmentId:string;active:boolean};
export type Team={status:'ready';role:Role;members:Member[]};
export const roleName={OWNER:'เจ้าของแพลตฟอร์ม',ADMIN:'ผู้ดูแลสินค้า',STAFF:'พนักงานจัดทำฉบับร่าง'};
export async function readTeam(access:GarageAccess,payload:Record<string,unknown>,signal?:AbortSignal){return fetch('/api/admin/team',{method:'POST',headers:{Authorization:'Bearer '+access.token,'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store',signal});}
export function isTeam(d:unknown):d is Team{if(!d||typeof d!=='object')return false;const v=d as Team;return v.status==='ready'&&['OWNER','ADMIN','STAFF'].includes(v.role)&&Array.isArray(v.members);}
export async function discoverWorkspaceRole(access:GarageAccess,signal:AbortSignal):Promise<Role|null>{
 const r=await readTeam(access,{action:'access'},signal);
 if(r.status===403)return null;
 if(!r.ok)throw Error('role unavailable');
 const d:unknown=await r.json();if(!isTeam(d))throw Error('role response invalid');
 return d.role;
}
export function AdminEntryShortcut({access}:{access:GarageAccess}){
 const [allowedToken,setAllowedToken]=useState<string|null>(null);const {canLeave}=useContext(NavigationContext);
 useEffect(()=>{let active=true;const ctrl=new AbortController();setAllowedToken(null);void readTeam(access,{action:'access'},ctrl.signal).then(async r=>{if(!r.ok)return;const d=await r.json();if(active&&isTeam(d))setAllowedToken(access.token);}).catch(()=>{});return()=>{active=false;ctrl.abort();};},[access.token]);
 if(allowedToken!==access.token)return null;
 return <section className="rounded-xl border border-border bg-surface p-4"><h2 className="font-semibold">จัดการแพลตฟอร์ม</h2><Button onClick={()=>{if(canLeave())window.location.assign('/admin');}}>เข้าสู่ระบบหลังบ้าน</Button></section>;
}
