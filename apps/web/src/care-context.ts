// Search vocabulary only; never a fitment or maintenance recommendation.
export type CareContext={accountId:string;vehicleId:string;periodId:string;vehicleName:string;taskCode:string;taskName:string};
const taskSearch:Record<string,{terms:string[];category:string|null}>={
 ENGINE_OIL:{terms:['น้ำมันเครื่อง','กรองน้ำมันเครื่อง','กรองน้ำมัน','engine oil','oil filter'],category:'ENGINE_OIL'},
 OIL_FILTER:{terms:['กรองน้ำมันเครื่อง','กรองน้ำมัน','oil filter'],category:'OIL_FILTER'},
 AIR_FILTER:{terms:['กรองอากาศ','air filter'],category:'AIR_FILTER'},
 BRAKE_SERVICE:{terms:['ผ้าเบรก','ผ้าเบรค','brake pad'],category:'BRAKE_PAD'},
 BATTERY_REPLACEMENT:{terms:['แบตเตอรี่','แบตเตอรี','battery'],category:'BATTERY'},
 TIRE_ROTATION:{terms:['ยางรถ','ยางรถยนต์','tire','tyre'],category:null}
};
export const careSearch=(code:string)=>Object.prototype.hasOwnProperty.call(taskSearch,code)?taskSearch[code]:null;
const norm=(s:string|null|undefined)=>(s??'').normalize('NFC').toLocaleLowerCase('th-TH');
export function matchesCare(context:CareContext,item:{vehiclePeriodId?:string|null;title:string|null;category:string|null}){
 const search=careSearch(context.taskCode);
 return !!search&&item.vehiclePeriodId===context.periodId&&search.terms.some(term=>[item.title,item.category].some(x=>norm(x).includes(norm(term))));
}
