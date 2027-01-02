import type {VehicleLocationScope} from './vehicle-location-model';

// Keep invalidation local to this page. Do not broadcast tokens, IDs or points.
type Listener = (scope:VehicleLocationScope,token:string)=>void;
const listeners=new Set<Listener>();

export function onHistoryDenied(scope:VehicleLocationScope,token:string,clear:()=>void){
 const listener:Listener=(other,session)=>{
  if(session===token&&other.kind===scope.kind&&other.scopeId===scope.scopeId&&
     other.vehicleId===scope.vehicleId&&other.periodId===scope.periodId)clear();
 };
 listeners.add(listener);
 return ()=>{listeners.delete(listener);};
}

export async function locationRequest(scope:VehicleLocationScope,token:string,path:string,init:RequestInit){
 const response=await fetch(path,init);
 if(!init.signal?.aborted&&(response.status===401||response.status===403)){
  for(const listener of listeners)listener(scope,token);
 }
 return response;
}
