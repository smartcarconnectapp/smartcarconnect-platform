export type VehicleTarget={vehicleId:string;periodId:string};
// Re-open only the exact currently owned car. A stale request cannot select a
// different car or an earlier ownership period, even with the same vehicle id.
export function findExactOwnedVehicle<T extends {id:string;periodId:string;status:string}>(owned:readonly T[],target:VehicleTarget){
 return owned.find(v=>v.id===target.vehicleId&&v.periodId===target.periodId&&v.status==='ACTIVE');
}
