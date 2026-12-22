// Select only the four approved, closed-migration RPCs. Never fall back after denial.
const routes={
 b09_company_phone_location_for_vehicle:'b09_company_phone_location_grant_compatible',
 b09_company_driver_location_for_vehicle:'b09_company_driver_status_grant_compatible',
 b09_company_owner_location:'b09_company_owner_location_grant_compatible',
 owner_position_history:'owner_position_history_grant_compatible',
} as const;
export function companyGrantGpsQuery<T>(q:(text:string,args:unknown[])=>T,enabled:boolean){
 return (text:string,args:unknown[]):T=>{
  if(!enabled)return q(text,args);
  const marker=Object.keys(routes).find(name=>text.startsWith('SELECT scc.'+name+'(')) as keyof typeof routes|undefined;
  if(!marker||(marker==='owner_position_history'&&args[5]!=='COMPANY'))return q(text,args);
  return q(text.replace('SELECT scc.'+marker+'(','SELECT scc.'+routes[marker]+'('),args);
 };
}