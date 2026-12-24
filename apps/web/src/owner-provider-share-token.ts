export const sharePrefix='#scc-provider-share=',storageKey='scc.owner-provider-share.v1';
export const sharePattern=/^[0-9a-f]{64}$/;
let pending:string|null=null;
if(window.location.pathname==='/'&&window.location.hash.startsWith(sharePrefix)){
 const token=window.location.hash.slice(sharePrefix.length);history.replaceState(history.state,'',window.location.pathname+window.location.search);
 if(sharePattern.test(token)){pending=token;try{sessionStorage.setItem(storageKey,JSON.stringify({token,until:Date.now()+172800000}));}catch{/* no storage */}}
 else try{sessionStorage.removeItem(storageKey);}catch{/* no storage */}
}else if(window.location.pathname==='/'){try{const saved=JSON.parse(sessionStorage.getItem(storageKey)??'null');if(saved?.until>Date.now()&&typeof saved.token==='string'&&sharePattern.test(saved.token))pending=saved.token;}catch{/* malformed storage */}}
export const hasOwnerProviderShare=()=>pending!==null;
export const getOwnerProviderShare=()=>pending;
export function clearOwnerProviderShare(){pending=null;try{sessionStorage.removeItem(storageKey);}catch{/* no storage */}}
