import type {GarageAccess} from './identity';
const key='scc-personal-workspace-v1';
export function clearAdminReturn(){for(const storage of ['sessionStorage','localStorage'] as const){try{window[storage].removeItem('scc-admin-return');window[storage].removeItem('scc-admin-return-v2');}catch{}}}
export function clearWorkspaceChoice(){try{localStorage.removeItem(key);}catch{}}
export function workspaceSession(access:GarageAccess):string|null{
 // Only used to scope a navigation preference; identity and privileges are verified by API.
 try{const p=access.token.split('.')[1];if(!p)return null;const j=JSON.parse(atob(p.replace(/-/g,'+').replace(/_/g,'/')));return typeof j.session_id==='string'&&j.session_id.length<=128?JSON.stringify([access.accountId,j.session_id]):null;}catch{return null;}
}
export function personalChosen(access:GarageAccess){const session=workspaceSession(access);try{return !!session&&localStorage.getItem(key)===session;}catch{return false;}}
export function choosePersonal(access:GarageAccess){const session=workspaceSession(access);try{if(session)localStorage.setItem(key,session);else localStorage.removeItem(key);}catch{}}
