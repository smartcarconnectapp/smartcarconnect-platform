type Body=Record<string,unknown>;
// Older clients and personal claims retain their behavior. Gate the sensitive
// company target at the server before calling the SQL layer, not just in UI.
export const blockedCompanyIntake=(enabled:boolean,body:Body)=>!enabled&&body.action==='claim'&&
 (Object.hasOwn(body,'companyId')||Object.hasOwn(body,'periodId'));
export function projectCompanyIntake<T extends Body>(enabled:boolean,action:unknown,result:T,
 scope?:{companyId:string;vehicleId:string;periodId:string;intakeId:string}){
 if(action!=='inbox')return result;
 const {companyVehicles,companyVehiclesHasMore:_,...gateClosed}=result;
 if(!enabled||!scope)return gateClosed;
 const matching=Array.isArray(companyVehicles)?companyVehicles.filter((v:unknown)=>{
  if(!v||typeof v!=='object')return false;
  const x=v as Body;return x.id===scope.vehicleId&&x.companyId===scope.companyId&&x.periodId===scope.periodId;
 }):[];
 return {...gateClosed,companyVehicles:matching.map(v=>({...v,intakeId:scope.intakeId})),companyVehiclesHasMore:false};
}
