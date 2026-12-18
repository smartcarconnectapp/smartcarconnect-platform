/** B06 aggregate: actors and evidence references must already be authorized by the persistence boundary. */
type Role='owner'|'assigned_driver';
type EventKind='explanation'|'request_clarification'|'corrected'|'resolved'|'reopened';
type Label='normal_exception'|'insufficient_evidence'|'record_corrected'|'clarification_needed'|'new_evidence'|'other';
export type FairReview={version:number;status:'open'|'awaiting_context'|'resolved';lastActionMs:number;latestLabel:Label|null};
export type ReviewIntent={expectedVersion:number;kind:EventKind;label:Label;note?:string};
const labels:Record<EventKind,readonly Label[]>={
 explanation:['normal_exception','insufficient_evidence','other'],
 request_clarification:['clarification_needed','insufficient_evidence'],
 corrected:['record_corrected'],
 resolved:['normal_exception','insufficient_evidence','record_corrected','other'],
 reopened:['clarification_needed','new_evidence','other']
};
export function planFairReview(state:FairReview,role:Role,intent:ReviewIntent,authoritativeTimeMs:number){
 const reject=(error:'invalid'|'denied'|'conflict')=>({status:error} as const);
 if(!Number.isSafeInteger(authoritativeTimeMs)||authoritativeTimeMs<state.lastActionMs||
    !Number.isSafeInteger(state.version)||state.version<0||state.version>=2147483647||
    !Number.isSafeInteger(intent.expectedVersion)||intent.expectedVersion<0||
    !Object.hasOwn(labels,intent.kind)||!labels[intent.kind].includes(intent.label))return reject('invalid');
 if(intent.expectedVersion!==state.version)return reject('conflict');
 if(role!=='owner'&&!(role==='assigned_driver'&&intent.kind==='explanation'))return reject('denied');
 const note=intent.note?.trim().normalize('NFC')??null;
 if(note!==null&&(!note||[...note].length>500||/[\u0000-\u0008\u000B-\u001F\u007F\u202A-\u202E\u2066-\u2069]/.test(note)))
  return reject('invalid');
 if(intent.kind==='reopened'?state.status!=='resolved':state.status==='resolved')return reject('conflict');
 if(intent.kind==='corrected'&&!note)return reject('invalid');
 const status=intent.kind==='resolved'?'resolved':intent.kind==='request_clarification'?'awaiting_context':'open';
 const version=state.version+1;
 // No finding-of-fault or automated punitive transition. Append; do not rewrite source evidence.
 return {status:'ready',next:{version,status,lastActionMs:authoritativeTimeMs,latestLabel:intent.label},
  append:{version,actorRole:role,kind:intent.kind,label:intent.label,note,atMs:authoritativeTimeMs}} as const;
}
