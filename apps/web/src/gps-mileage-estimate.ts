/** Derived from recorded share distance only; never a real odometer observation. */
export type GpsMileageEstimate={status:'ready';baselineRecordId:string;baselineKm:number;estimatedKm:number;recordedDistanceKm:number;missingRounds:number;asOf:string};
export function validGpsEstimate(value:unknown,actual:{id?:string;valueKm:number}|null|undefined):GpsMileageEstimate|null{
 if(!actual?.id||!value||typeof value!=='object')return null;
 const e=value as Partial<GpsMileageEstimate>;
 if(e.status!=='ready'||e.baselineRecordId!==actual.id||e.baselineKm!==actual.valueKm||
  typeof e.estimatedKm!=='number'||!Number.isSafeInteger(e.estimatedKm)||e.estimatedKm<actual.valueKm||
  typeof e.recordedDistanceKm!=='number'||!Number.isFinite(e.recordedDistanceKm)||e.recordedDistanceKm<0||
  typeof e.missingRounds!=='number'||!Number.isSafeInteger(e.missingRounds)||e.missingRounds<0||
  typeof e.asOf!=='string'||!Number.isFinite(Date.parse(e.asOf)))return null;
 return e as GpsMileageEstimate;
}