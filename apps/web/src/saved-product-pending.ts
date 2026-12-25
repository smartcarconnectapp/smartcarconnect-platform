// Shared, in-memory only. Keep the account boundary available even before the lazy UI is loaded.
type PendingPayload=Record<string,unknown>;
let retained:{accountId:string;payload:PendingPayload}|null=null;
export function getSavedProductPending(accountId:string):PendingPayload|null{
 return retained?.accountId===accountId?retained.payload:null;
}
export function retainSavedProductPending(accountId:string,payload:PendingPayload){
 retained={accountId,payload};
}
export function clearSavedProductPending(accountId?:string){
 if(accountId===undefined||retained?.accountId===accountId)retained=null;
}
