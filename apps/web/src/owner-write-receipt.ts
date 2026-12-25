// Only an opaque request UUID under a digest of the admitted ownership scope.
// Never persist the draft, amounts, mileage, dates, credentials or raw account/vehicle IDs.
export type OwnerReceiptScope={accountId:string;vehicleId:string;periodId:string;kind:'odometer'|'energy'|'expense'|'service'};
const prefix='scc:owner-write-receipt:v1:';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export async function ownerReceiptKey(scope:OwnerReceiptScope|null){
 if(!scope)return null;
 try{const bytes=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify([scope.accountId,scope.vehicleId,scope.periodId,scope.kind])));return prefix+Array.from(new Uint8Array(bytes),b=>b.toString(16).padStart(2,'0')).join('');}catch{return null;}
}
export function readOwnerReceipt(key:string|null,store?:Pick<Storage,'getItem'>):string|null{
 if(!key)return null;
 try{store??=localStorage;const value=store.getItem(key);return value&&uuid.test(value)?value:null;}catch{return null;}
}
export function reserveOwnerReceipt(key:string|null,id:string,store?:Pick<Storage,'getItem'|'setItem'>):'saved'|'conflict'|'unavailable'{
 if(!key||!uuid.test(id))return 'unavailable';
 try{store??=localStorage;const old=store.getItem(key);if(old&&old!==id)return 'conflict';store.setItem(key,id);return store.getItem(key)===id?'saved':'conflict';}catch{return 'unavailable';}
}
export function clearOwnerReceipt(key:string|null,id:string,store?:Pick<Storage,'getItem'|'removeItem'>){
 if(!key)return;
 try{store??=localStorage;if(store.getItem(key)===id)store.removeItem(key);}catch{/* never erase a different receipt */}
}
export function hasReceiptRow(id:string,rows:readonly unknown[]){
 return rows.some(row=>!!row&&typeof row==='object'&&'id' in row&&row.id===id);
}
