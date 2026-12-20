/** Preflight only: plans candidate IDs, never exports or deletes. Inputs are loaded server-side. */
type Observation={id:string;garageId:string;ownershipPeriodId:string;occurredAtMs:number;expiresAtMs:number;hold:boolean};
type Approval={garageId:string;periodId:string;kind:'archive_then_review'|'purge_review';authorizedAtMs:number;endsAtMs:number;
 approvedByOwner:boolean;policyVersion:string;currentPolicyVersion:string};
type ArchiveReceipt={garageId:string;periodId:string;policyVersion:string;rowIds:readonly string[];verifiedIntegrity:boolean};
export function planGpsRetention(input:{garageId:string;periodId:string;nowMs:number;retentionMs:number;
 observations:readonly Observation[];approval:Approval|null;archive?:ArchiveReceipt}){
 const deny=(reason:string)=>({status:'blocked',reason,candidateIds:[],deletionEnabled:false} as const);
 const {garageId,periodId,nowMs,retentionMs,observations,approval}=input;
 if(!garageId||!periodId||!Number.isSafeInteger(nowMs)||!Number.isSafeInteger(retentionMs)||retentionMs<1||
    retentionMs>31*86400000||observations.length>1000)return deny('invalid_scope');
 if(!approval||!approval.approvedByOwner||approval.garageId!==garageId||approval.periodId!==periodId||
    !approval.policyVersion||approval.policyVersion!==approval.currentPolicyVersion||
    !Number.isSafeInteger(approval.authorizedAtMs)||!Number.isSafeInteger(approval.endsAtMs)||
    !(approval.authorizedAtMs<=nowMs&&nowMs<approval.endsAtMs)||
    !['archive_then_review','purge_review'].includes(approval.kind))return deny('approval_missing_or_stale');
 const keys=new Set<string>();
 const eligible=[];
 for(const x of observations){
  if(!x.id||keys.has(x.id)||x.garageId!==garageId||x.ownershipPeriodId!==periodId||
     !Number.isSafeInteger(x.occurredAtMs)||!Number.isSafeInteger(x.expiresAtMs)||x.occurredAtMs>x.expiresAtMs||
     x.occurredAtMs>nowMs||typeof x.hold!=='boolean')return deny('conflicting_or_unscoped_rows');
  keys.add(x.id);
  if(!x.hold&&x.expiresAtMs<=nowMs&&nowMs-x.occurredAtMs>=retentionMs)eligible.push(x.id);
 }
 if(!eligible.length)return {status:'no_eligible_rows',candidateIds:[],deletionEnabled:false} as const;
 // This function can propose an archive verification step, not command external export or a purge.
 if(approval.kind==='archive_then_review'){
  const a=input.archive, archived=new Set(a?.rowIds??[]);
  if(!a?.verifiedIntegrity||a.garageId!==garageId||a.periodId!==periodId||a.policyVersion!==approval.policyVersion||
     a.rowIds.length!==archived.size||archived.size!==eligible.length||eligible.some(id=>!archived.has(id)))
   return {status:'archive_not_verified',candidateIds:eligible,deletionEnabled:false} as const;
 }
 return {status:'awaiting_separate_mutation_authorization',candidateIds:eligible,deletionEnabled:false} as const;
}
