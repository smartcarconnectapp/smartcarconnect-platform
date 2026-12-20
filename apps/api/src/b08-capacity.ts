/** B08 transparent estimates; measured bytes and workload inputs are deliberately separate. */
type Scenario={vehicles:number;hoursPerDay:number;intervalSeconds:number;daysPerMonth:number;retentionDays:number;
 bytesPerObservation:number;bytesPerRequest:number;retryPercent:number};
type Quota={databaseBytes:number|null;monthlyIngressBytes:number|null};
export function estimateTelemetry(s:Scenario,q:Quota){
 if(![s.vehicles,s.hoursPerDay,s.intervalSeconds,s.daysPerMonth,s.retentionDays,s.bytesPerObservation,s.bytesPerRequest,s.retryPercent]
  .every(Number.isFinite)||!Number.isInteger(s.vehicles)||s.vehicles<0||s.hoursPerDay<0||s.hoursPerDay>24||
  s.intervalSeconds<=0||!Number.isInteger(s.daysPerMonth)||s.daysPerMonth<1||s.daysPerMonth>31||
  s.retentionDays<0||s.bytesPerObservation<=0||s.bytesPerRequest<=0||s.retryPercent<0||s.retryPercent>100||
  ![q.databaseBytes,q.monthlyIngressBytes].every(x=>x===null||(Number.isSafeInteger(x)&&x>=0)))
  throw new RangeError('Invalid sizing inputs');
 const pointsPerVehicleDay=Math.ceil(s.hoursPerDay*3600/s.intervalSeconds);
 const pointsPerDay=pointsPerVehicleDay*s.vehicles,pointsPerMonth=pointsPerDay*s.daysPerMonth;
 const requestsPerMonth=Math.ceil(pointsPerMonth*(1+s.retryPercent/100));
 const storageBytes=Math.ceil(pointsPerDay*s.retentionDays*s.bytesPerObservation);
 const ingressBytes=Math.ceil(requestsPerMonth*s.bytesPerRequest);
 if(![pointsPerMonth,requestsPerMonth,storageBytes,ingressBytes].every(Number.isSafeInteger))throw new RangeError('Sizing range exceeded');
 const limit=(usage:number,quota:number|null)=>quota===null?'unknown':usage>quota?'over':'within_scenario';
 return {pointsPerVehicleDay,pointsPerDay,pointsPerMonth,requestsPerMonth,storageBytes,ingressBytes,
  storageLimit:limit(storageBytes,q.databaseBytes),ingressLimit:limit(ingressBytes,q.monthlyIngressBytes)};
}
