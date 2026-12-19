import { useId, useState } from 'react';
import { MapPin, Minus, Plus } from 'lucide-react';
import { region } from './b09-map-region';
import { type LocationPoint } from './b09-location-model';

const widths = [14, 8, 3, 1] as const;
const cities: [name:string,lng:number,lat:number][] = [
  ['กรุงเทพฯ',100.5018,13.7563],['เชียงใหม่',98.9853,18.7883],['เชียงราย',99.8325,19.9105],
  ['ขอนแก่น',102.835,16.432],['อุบลราชธานี',104.858,15.244],['นครราชสีมา',102.0977,14.9799],
  ['พิษณุโลก',100.2659,16.8211],['สุราษฎร์ธานี',99.3334,9.1382],['ภูเก็ต',98.3923,7.8804],
  ['หาดใหญ่',100.4747,7.0084],['พัทยา',100.8825,12.9236],
];
const n=(x:number)=>Number(x.toFixed(2));

/** All map artwork is bundled. Vehicle coordinates never leave the app to draw this map. */
export function B09OwnerLiveMap({point, fresh, demo=false}:{point:LocationPoint;fresh:boolean;demo?:boolean}) {
  const [zoom,setZoom]=useState(1);
  const clip=useId();
  const W=480,H=300;
  const xScale=W/widths[zoom];
  const yScale=xScale/Math.max(0.15, Math.cos(point.latitude*Math.PI/180));
  const x=(lng:number)=>n(W/2+(lng-point.longitude)*xScale);
  const y=(lat:number)=>n(H/2-(lat-point.latitude)*yScale);
  const radius=Math.max(2,n(point.accuracyMeters/111320*yScale));
  const accent=fresh?'#047857':'#a16207';
  const scaleKm=n((85/xScale)*111.32*Math.cos(point.latitude*Math.PI/180));
  const controls='inline-flex size-10 items-center justify-center rounded-lg border border-border bg-surface text-action-ink enabled:hover:bg-accent disabled:opacity-40';
  return <figure className="space-y-2">
    <div className="flex flex-wrap items-center justify-between gap-2">
      <p className="inline-flex items-center gap-2 text-sm font-semibold">
        <MapPin size={16} aria-hidden="true"/> แผนที่ตำแหน่งรถ
      </p>
      <span className={'rounded-full px-2 py-1 text-xs font-semibold '+(fresh?'bg-emerald-100 text-emerald-900':'bg-amber-100 text-amber-950')}>
        {demo?'พิกัดจำลอง':fresh?'กำลังได้รับตำแหน่ง':'พิกัดล่าสุด · ยังไม่อัปเดต'}
      </span>
    </div>
    <div className="relative overflow-hidden rounded-xl border border-border bg-sky-50">
      <svg viewBox="0 0 480 300" className="block h-auto w-full" role="img" aria-label="แผนที่ภาพรวม จุดกึ่งกลางแสดงพิกัดที่โทรศัพท์ส่งล่าสุด">
        <defs>
          <clipPath id={clip}><rect width={W} height={H}/></clipPath>
        </defs>
        <rect width={W} height={H} fill="#e0f2fe"/>
        <g clipPath={'url(#'+clip+')'}>
          {region.map(([name,polygons])=><path key={name} fill={name==='ไทย'?'#d1fae5':'#f1f5e9'} stroke="#94a99a" strokeWidth={0.8} fillRule="evenodd"
            d={polygons.flatMap(p=>p.map(r=>r.map(([lng,lat],i)=>(i?'L':'M')+x(lng)+','+y(lat)).join(' ')+' Z')).join(' ')}/>)}
          {cities.filter(([,lng,lat])=>x(lng)>=8&&x(lng)<W-12&&y(lat)>=12&&y(lat)<H-8).map(([name,lng,lat])=>
            <g key={name} transform={'translate('+x(lng)+' '+y(lat)+')'}>
              <circle r={2.5} fill="#475569"/><text x={5} y={-5} fontSize={11} fill="#334155"
                stroke="#fff" strokeWidth={2} paintOrder="stroke">{name}</text>
            </g>)}
          <circle cx={W/2} cy={H/2} r={radius} fill={accent} opacity={0.20}/>
          <circle cx={W/2} cy={H/2} r={9} fill={accent} stroke="white" strokeWidth={3} data-testid="owner-map-pin"/>
          <circle cx={W/2} cy={H/2} r={2} fill="white"/>
        </g>
        <path d="M16 265v5h85v-5" fill="none" stroke="#334155" strokeWidth="1.4"/>
        <text x={16} y={287} fontSize={12} fill="#334155" stroke="#fff" strokeWidth={2} paintOrder="stroke">
          ประมาณ {new Intl.NumberFormat('th-TH',{maximumFractionDigits:1}).format(scaleKm)} กม.
        </text>
      </svg>
      <div className="absolute right-2 top-2 flex gap-1">
        <button type="button" className={controls} aria-label="ซูมออก" disabled={zoom===0}
          onClick={()=>setZoom(z=>Math.max(0,z-1))}><Minus size={16} aria-hidden="true"/></button>
        <button type="button" className={controls} aria-label="ซูมเข้า" disabled={zoom===widths.length-1}
          onClick={()=>setZoom(z=>Math.min(widths.length-1,z+1))}><Plus size={16} aria-hidden="true"/></button>
      </div>
    </div>
    <figcaption className="text-xs text-muted-foreground">
      {demo?'แผนที่ภาพรวมสำหรับทดสอบสิทธิ์ ไม่เชื่อมต่อ GPS (Natural Earth)':'หมุดอัปเดตอัตโนมัติเมื่อได้รับพิกัดใหม่ ระยะส่งปกติประมาณ 5 นาที • แผนที่ภาพรวมไม่มีรายละเอียดถนน (Natural Earth)'}
    </figcaption>
  </figure>;
}
