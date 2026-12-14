import {ClipboardPlus,LoaderCircle} from 'lucide-react';

type Props={
 onCapture:()=>void;
 disabled?:boolean;
 reading?:boolean;
};

/** Presentation only: the existing saved-product owner handles trusted-click
 * clipboard access, account checks, save/retry and fallback. */
export function QuickProductSaveAction({onCapture,disabled=false,reading=false}:Props){
 return <button type="button"
  disabled={disabled||reading}
  aria-busy={reading}
  aria-label={reading?'กำลังอ่านลิงก์สินค้า':'บันทึกสินค้าจากลิงก์ที่คัดลอก'}
  onClick={onCapture}
  className="flex min-w-0 flex-1 flex-col items-center justify-center gap-1 rounded-xl px-1 py-1 text-xs font-semibold leading-tight text-action-ink focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-deep disabled:opacity-60">
  <span aria-hidden="true" className="grid size-14 shrink-0 place-items-center rounded-full bg-primary text-primary-foreground shadow-sm">
   {reading?<LoaderCircle size={26} className="motion-safe:animate-spin"/>:<ClipboardPlus size={26}/>}
  </span>
  <span>{reading?'กำลังอ่านลิงก์…':'บันทึกสินค้า'}</span>
 </button>;
}
