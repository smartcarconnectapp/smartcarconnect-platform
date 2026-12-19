export function toggleIntakeReadScope(current:readonly string[]|undefined,defaults:readonly string[],allowed:readonly string[],category:string,checked:boolean){
 const next=[...new Set((current??defaults).filter(id=>allowed.includes(id)&&id!==category))];
 if(checked&&allowed.includes(category))next.push(category);
 return next;
}
