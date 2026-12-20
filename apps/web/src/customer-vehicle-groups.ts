// A display label only. It never grants access, proves identity or changes ownership.
// The server's already-authorized portfolio remains the sole data source.
export function groupCustomerVehicles<T extends {customerGroup?:string|null}>(items:readonly T[]){
 const groups=new Map<string|null,T[]>();
 for(const row of items){
  const label=typeof row.customerGroup==='string'?row.customerGroup.trim()||null:null;
  const group=groups.get(label);
  if(group)group.push(row);else groups.set(label,[row]);
 }
 return [...groups].sort(([a],[b])=>a===null?1:b===null?-1:a.localeCompare(b,'th')).map(([label,items])=>({label,items}));
}
