export const prefix='#scc-owner-invite=',storageKey='scc.provider-owner-invite.v1';
export const pattern=/^[0-9a-f]{64}$/;
let pending:string|null=null;
if(window.location.pathname==='/'&&window.location.hash.startsWith(prefix)){
 const token=window.location.hash.slice(prefix.length);history.replaceState(history.state,'',window.location.pathname+window.location.search);
 if(pattern.test(token)){pending=token;try{sessionStorage.setItem(storageKey,JSON.stringify({token,until:Date.now()+172800000}));}catch{/* no storage */}}
 else try{sessionStorage.removeItem(storageKey);}catch{/* no storage */}
}else if(window.location.pathname==='/'){try{const saved=JSON.parse(sessionStorage.getItem(storageKey)??'null');if(saved?.until>Date.now()&&typeof saved.token==='string'&&pattern.test(saved.token))pending=saved.token;}catch{/* malformed storage */}}
export const hasProviderOwnerInvitation=()=>pending!==null;
export const getPendingProviderOwnerInvitation=()=>pending;
export function clearPending(){pending=null;try{sessionStorage.removeItem(storageKey);}catch{/* no storage */}}
