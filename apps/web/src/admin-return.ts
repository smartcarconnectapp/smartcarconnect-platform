// Navigation intent only; never an authorization credential.
const key='scc-admin-return-v2',legacy='scc-admin-return';
export function clearAdminReturn(){for(const storage of ['sessionStorage','localStorage'] as const){try{window[storage].removeItem(key);window[storage].removeItem(legacy);}catch{}}}
export function beginAdminReturn(){clearAdminReturn();const value=String(Date.now()+10*60*1000);for(const storage of ['sessionStorage','localStorage'] as const){try{window[storage].setItem(key,value);}catch{}}}
export function hasAdminReturn(callback:boolean){const now=Date.now();for(const storage of (callback?['sessionStorage','localStorage']:['sessionStorage']) as ('sessionStorage'|'localStorage')[]){try{const value=Number(window[storage].getItem(key));if(value>now&&value<=now+10*60*1000)return true;}catch{}}return false;}
export function isOAuthReturn(){const u=new URL(window.location.href);const p=u.searchParams,h=new URLSearchParams(u.hash.slice(1));return p.has('code')&&!p.has('error')&&!p.has('error_code')&&!h.has('error')&&!h.has('error_code');}
