// One transient personal draft, in this JS realm only. Never write to browser storage.
type Scope={accountId:string;vehicleId:string;periodId:string;kind:'odometer'|'energy'|'expense'};
type Payload=Record<string,unknown>;
type Recovery={scope:Scope;draft:unknown;pending:Payload|null;view?:{month:string;yearMode:boolean;scope:'vehicle'|'all'};expires:number};
let slot:Recovery|null=null,epoch=0,timer:ReturnType<typeof setTimeout>|undefined,admittedAccount:string|null=null;
const ttl=15*60*1000;
const matches=(a:Scope,b:Scope)=>a.accountId===b.accountId&&a.vehicleId===b.vehicleId&&a.periodId===b.periodId&&a.kind===b.kind;
function expire(){slot=null;clearTimeout(timer);}
export function clearOwnerDraft(){expire();epoch++;}
export function admitOwnerDraftAccount(accountId:string){if(admittedAccount!==accountId){clearOwnerDraft();admittedAccount=accountId;}}
export function recoveryEpoch(){return epoch;}
// The slot may outlive the visible form during identity re-admission.
export function hasOwnerDraft(){if(slot&&slot.expires<=Date.now())expire();return slot!==null;}
export function readOwnerDraft<D>(scope:Scope|null){if(slot&&slot.expires<=Date.now())expire();if(scope&&slot&&slot.scope.accountId===scope.accountId&&slot.scope.vehicleId===scope.vehicleId&&slot.scope.periodId!==scope.periodId)expire();return scope&&slot&&matches(slot.scope,scope)?{draft:slot.draft as D,pending:slot.pending,view:slot.view}:null;}
export function discardOwnerDraft(scope:Scope|null){if(scope&&slot&&matches(slot.scope,scope))expire();}
export function keepOwnerDraft(scope:Scope|null,admission:number,draft:unknown,pending:Payload|null,view?:Recovery['view']){
 if(!scope||scope.accountId!==admittedAccount||admission!==epoch||!draft)return;
 clearTimeout(timer);slot={scope:{...scope},draft:structuredClone(draft),pending:pending?structuredClone(pending):null,view:view?{...view}:undefined,expires:Date.now()+ttl};
 timer=setTimeout(expire,ttl);
}
