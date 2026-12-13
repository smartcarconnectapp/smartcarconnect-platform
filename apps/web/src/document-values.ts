// Only explicitly labelled, unambiguous values. No inferred expiry, total, or payment status.
export type DocumentField='amount'|'quantity'|'unitPrice'|'expiresOn'|'effectiveFrom'|'paidOn';
export type DocumentValues=Partial<Record<DocumentField,string>>;
export type DocumentSuggestion={values:DocumentValues;source:Partial<Record<DocumentField,string>>};
const labels:Record<DocumentField,RegExp>={
 amount:/^(?:ยอด(?:เงิน)?สุทธิ|ยอดรวมสุทธิ|รวมทั้งสิ้น|จำนวนเงินรวม|ยอดชำระ|ยอดจ่ายจริง|grand\s+total|net\s+(?:total|amount)|total\s+paid|amount\s+paid)\s*[:：]?\s*/i,
 quantity:/^(?:ปริมาณ(?:น้ำมัน|เชื้อเพลิง|พลังงาน)?|จำนวนลิตร|litres?|liters?|quantity)\s*[:：]?\s*/i,
 unitPrice:/^(?:ราคา(?:ต่อ)?ลิตร|ราคาต่อหน่วย|ราคาต่อ\s*kwh|price\s+per\s+(?:litre|liter|kwh)|unit\s+price)\s*[:：]?\s*/i,
 expiresOn:/^(?:วัน(?:ที่)?หมดอายุ|วันสิ้นสุด(?:ความคุ้มครอง)?|expiry\s+date|expiration\s+date|valid\s+until)\s*[:：]?\s*/i,
 effectiveFrom:/^(?:วัน(?:ที่)?เริ่ม(?:มีผล|คุ้มครอง)|effective\s+date|valid\s+from)\s*[:：]?\s*/i,
 paidOn:/^(?:วัน(?:ที่)?ชำระ(?:เงิน)?|วัน(?:ที่)?จ่าย(?:จริง)?|payment\s+date|paid\s+on)\s*[:：]?\s*/i,
};
const digits=(s:string)=>s.replace(/[๐-๙]/g,c=>String(c.charCodeAt(0)-0x0e50));
export function validDocumentValue(field:DocumentField,value:string):boolean{
 if(field==='expiresOn'||field==='effectiveFrom'||field==='paidOn'){
  if(!/^\d{4}-\d{2}-\d{2}$/.test(value))return false;
  const y=Number(value.slice(0,4));if(y<1900||y>2199)return false;
  const d=new Date(value+'T00:00:00Z');return Number.isFinite(d.valueOf())&&d.toISOString().slice(0,10)===value;
 }
 return /^\d{1,9}(?:\.\d{1,3})?$/.test(value)&&Number(value)>0&&(field!=='amount'||/^\d{1,9}(?:\.\d{1,2})?$/.test(value));
}
function normalize(field:DocumentField,raw:string):string|null{
 const s=digits(raw).trim();
 if(field==='expiresOn'||field==='effectiveFrom'||field==='paidOn'){
  let y:number,m:number,d:number;const iso=s.match(/^(\d{4})-(\d{2})-(\d{2})$/),thai=s.match(/^(\d{1,2})[\/.-](\d{1,2})[\/.-](\d{4})$/);
  if(iso){y=Number(iso[1]);m=Number(iso[2]);d=Number(iso[3]);}else if(thai){d=Number(thai[1]);m=Number(thai[2]);y=Number(thai[3]);}else return null;
  if(y>=2443&&y<=2742)y-=543;
  const v=String(y).padStart(4,'0')+'-'+String(m).padStart(2,'0')+'-'+String(d).padStart(2,'0');return validDocumentValue(field,v)?v:null;
 }
 const token=s.match(/^(?:฿\s*)?(\d{1,9}(?:\.\d{1,3})?|\d{1,3}(?:,\d{3}){1,2}(?:\.\d{1,3})?)\s*(?:บาท|THB|฿|ลิตร|L|kWh|บาท\/ลิตร|THB\/L|บาท\/หน่วย)?$/i);
 if(!token)return null;const v=token[1].replace(/,/g,'');return validDocumentValue(field,v)?v:null;
}
export function suggestDocument(text:string,confidence:number|null,fields:readonly DocumentField[]):DocumentSuggestion{
 const values:DocumentValues={},source:DocumentSuggestion['source']={};
 if(confidence===null||!Number.isFinite(confidence)||confidence<70||confidence>100)return {values,source};
 const lines=text.slice(0,12000).split(/\r?\n/).map(l=>l.trim()).filter(Boolean);
 for(const field of fields){
  const found=lines.filter(l=>labels[field].test(l));
  if(found.length!==1)continue;
  const v=normalize(field,found[0].replace(labels[field],''));
  if(v!==null){values[field]=v;source[field]=found[0].slice(0,160);}
 }
 return {values,source};
}
