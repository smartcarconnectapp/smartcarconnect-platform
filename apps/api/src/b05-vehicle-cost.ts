/** B05 read-only reconciliation. Inputs come from canonical, separately authorized projections. */
type Window={fromMs:number;toMs:number};
type Scope=Window&{garageId:string;vehicleId:string;periodId:string};
type Expense=Scope&{cashByCurrency:readonly {currency:string;minorUnits:number;entryCount:number}[];complete:boolean};
type Measure=Scope&{meters:number;coveredMs:number;blockedMs:number;source:'verified_odometer'|'phone_estimate';quality:'usable'|'unresolved'};
const valid=(w:Window)=>Number.isSafeInteger(w.fromMs)&&Number.isSafeInteger(w.toMs)&&w.fromMs<w.toMs;
const same=(a:Scope,b:Scope)=>a.garageId===b.garageId&&a.vehicleId===b.vehicleId&&a.periodId===b.periodId&&
 a.fromMs===b.fromMs&&a.toMs===b.toMs;
function measurement(reference:Scope,m:Measure|null,source:Measure['source']){
 if(!m||m.source!==source||!same(reference,m)||m.quality!=='usable'||!Number.isFinite(m.meters)||m.meters<0||
 !Number.isSafeInteger(m.coveredMs)||!Number.isSafeInteger(m.blockedMs)||m.coveredMs<=0||m.blockedMs<0||
 m.coveredMs+m.blockedMs>reference.toMs-reference.fromMs)return null;
 return {meters:m.meters,coveredMs:m.coveredMs,blockedMs:m.blockedMs,source,
  complete:m.blockedMs===0&&m.coveredMs===reference.toMs-reference.fromMs};
}
export function reconcileVehicleCost(scope:Scope,expense:Expense|null,odometer:Measure|null,gps:Measure|null){
 if(!valid(scope)||!scope.garageId||!scope.vehicleId||!scope.periodId)throw new RangeError('Invalid comparison scope');
 const observed=measurement(scope,odometer,'verified_odometer');
 const estimate=measurement(scope,gps,'phone_estimate');
 const entries:Expense['cashByCurrency'][number][]=[];
 if(expense?.complete&&same(scope,expense)){
  const used=new Set<string>();
  for(const row of expense.cashByCurrency){
   if(!/^[A-Z]{3}$/.test(row.currency)||used.has(row.currency)||!Number.isSafeInteger(row.minorUnits)||
      !Number.isSafeInteger(row.entryCount)||row.entryCount<=0){entries.length=0;break;}
   used.add(row.currency);entries.push({currency:row.currency,minorUnits:row.minorUnits,entryCount:row.entryCount});
  }
 }
 const denominator=observed?.complete?observed:estimate?.complete?estimate:null;
 // No FX conversions, no money fact from GPS, no mixing position distance with the odometer.
 // A zero/unknown denominator or incomplete cost coverage never produces a cost-per-km figure.
 const costPerKm=denominator&&denominator.meters>0?entries.map(e=>({
  currency:e.currency,minorUnitsPerKm:e.minorUnits/(denominator.meters/1000),basis:denominator.source
 })):[];
 return {cash:entries,observed,estimate,costPerKm,
  status:costPerKm.length>0?'comparable':'insufficient_comparable_coverage'} as const;
}
