type Json=Record<string,unknown>;
type PersonalScope={ownerSubject:string;guestSubject:string;guestAccountId:string;vehicleId:string;periodId:string;scopeId:string;invitationId:string};
type CompanyScope={subject:string;companyId:string;vehicleId:string;periodId:string;intakeId:string};
const isUUID=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(v);
const same=(value:unknown,id:string)=>typeof value==='string'&&value.toLowerCase()===id;
const object=(v:unknown):v is Json=>!!v&&typeof v==='object'&&!Array.isArray(v);
const maxWindowMs=90*60_000;
function time(v:unknown){
 if(typeof v!=='string'||!/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(v))return NaN;
 const n=Date.parse(v);return Number.isFinite(n)&&new Date(n).toISOString()===v?n:NaN;
}
function ids<K extends string>(v:unknown,keys:readonly K[]):v is Record<K,string>{
 return object(v)&&Object.keys(v).length===keys.length&&keys.every(k=>isUUID(v[k]));
}
const personalKeys=['ownerSubject','guestSubject','guestAccountId','vehicleId','periodId','scopeId','invitationId'] as const;
const companyKeys=['subject','companyId','vehicleId','periodId','intakeId'] as const;
export function createInvitationPilot(env:NodeJS.ProcessEnv,clock=Date.now){
 let config:Json|undefined, personal:PersonalScope|undefined, company:CompanyScope|undefined;
 if(env.SCC_ENV==='dev'&&env.SCC_B09_INVITATION_PILOT&&env.SCC_B09_INVITATION_PILOT.length<=3200){
  try{const candidate=JSON.parse(env.SCC_B09_INVITATION_PILOT) as unknown;if(object(candidate))config=candidate;}catch{/* fail closed */}
 }
 const start=time(config?.startsAt),end=time(config?.endsAt);
 const active=()=>Number.isFinite(start)&&Number.isFinite(end)&&start<end&&end-start<=maxWindowMs&&clock()>=start&&clock()<end;
 const p=config?.personal,c=config?.company;
 if(ids(p,personalKeys)&&p.ownerSubject!==p.guestSubject)personal=p;
 if(ids(c,companyKeys))company=c;
 return {
  personal(subject:string){
   if(env.SCC_B09_PERSONAL_DRIVE_ENABLED!=='true'||!active()||!personal)return null;
   const own=same(subject,personal.ownerSubject);
   return own||same(subject,personal.guestSubject)?{scope:personal,owner:own,until:end}:null;
  },
  company(subject:string){
   return env.SCC_B09_COMPANY_INTAKE_ENABLED==='true'&&active()&&company&&same(subject,company.subject)?company:null;
  }
 };
}
export type InvitationPilot=ReturnType<typeof createInvitationPilot>;
export function permittedPersonal(p:NonNullable<ReturnType<InvitationPilot['personal']>>,action:string,b:Json){
 if(action==='list')return true;
 if(!same(b.invitationId,p.scope.invitationId))return false;
 if(action==='accept')return !p.owner;
 if(action==='revoke')return true;
 return action==='issue'&&p.owner&&same(b.inviteeId,p.scope.guestAccountId)&&same(b.vehicleId,p.scope.vehicleId)
  &&same(b.scopeId,p.scope.scopeId)&&same(b.periodId,p.scope.periodId)&&time(b.endsAt)<=p.until;
}
export function isExactCompanyClaim(p:CompanyScope,b:Json){
 return b.newVehicle===false&&same(b.companyId,p.companyId)&&same(b.periodId,p.periodId)&&same(b.vehicleId,p.vehicleId)&&same(b.intakeId,p.intakeId);
}
