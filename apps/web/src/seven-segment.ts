// Read a tightly selected, integer-only seven-segment display. No image leaves the browser.
export function readSevenSegment(gray:Uint8Array,width:number,height:number):string|null{
 if(width<16||height<16||width>1600||height>600||gray.length!==width*height||width/height<1.05)return null;
 const hist=new Uint32Array(256);let sum=0;
 for(const v of gray){hist[v]++;sum+=v;}
 const count=gray.length;let total=0,low=-1,high=-1;
 for(let i=0;i<256;i++){total+=hist[i];if(low<0&&total>=count*.05)low=i;if(high<0&&total>=count*.95)high=i;}
 if(high-low<35)return null;
 let best=-1,threshold=0,weight=0,darkSum=0;
 for(let i=0;i<255;i++){weight+=hist[i];darkSum+=i*hist[i];if(!weight||weight===count)continue;const d=darkSum/weight-(sum-darkSum)/(count-weight),score=weight*(count-weight)*d*d;if(score>best){best=score;threshold=i;}}
 const patterns:Record<string,string>={'1111110':'0','0110000':'1','1101101':'2','1111001':'3','0110011':'4','1011011':'5','1011111':'6','1110000':'7','1111111':'8','1111011':'9'};
 const zones=[[.2,.8,0,.20],[.72,1,.18,.46],[.72,1,.54,.82],[.2,.8,.8,1],[0,.28,.54,.82],[0,.28,.18,.46],[.2,.8,.40,.60]];
 const votes=new Map<string,number>();
 for(const invert of [false,true]){
  const mask=Uint8Array.from(gray,v=>Number(invert?v>threshold:v<=threshold));let ink=0;for(const v of mask)ink+=v;
  if(ink/count<.06||ink/count>.48)continue;
  // A small compact lower mark may be a decimal point; reject rather than omit it.
  let firstY=height,lastY=-1;for(let i=0;i<mask.length;i++)if(mask[i]){const y=Math.floor(i/width);firstY=Math.min(firstY,y);lastY=Math.max(lastY,y);}
  const span=lastY-firstY+1,seen=mask.slice(),stack=new Int32Array(mask.length);let punctuation=false;
  for(let i=0;i<seen.length&&!punctuation;i++)if(seen[i]){
   let size=0,n=0,l=width,r=-1,t=height,b=-1;seen[i]=0;stack[size++]=i;
   while(size){const j=stack[--size],y=Math.floor(j/width),x=j%width;n++;l=Math.min(l,x);r=Math.max(r,x);t=Math.min(t,y);b=Math.max(b,y);
    for(let dy=-1;dy<=1;dy++)for(let dx=-1;dx<=1;dx++){const nx=x+dx,ny=y+dy;if(nx<0||nx>=width||ny<0||ny>=height)continue;const k=ny*width+nx;if(seen[k]){seen[k]=0;stack[size++]=k;}}}
   const w=r-l+1,h=b-t+1;if(n>=6&&w>=2&&h>=2&&Math.max(w,h)<=span*.23&&n/(w*h)>=.45&&(t+b)/2>firstY+span*.68)punctuation=true;
  }
  if(punctuation)continue;
  for(const slope of [0,.08,.16,.24,-.08,-.16,-.24]){
   const pad=Math.ceil(height*.25)+2,W=width+pad*2,buf=new Uint8Array(W*height),cols=new Uint32Array(W);
   let top=height,bottom=-1;
   for(let y=0;y<height;y++){const dx=pad+Math.round(slope*(y-(height-1)/2));for(let x=0;x<width;x++)if(mask[y*width+x]){buf[y*W+x+dx]=1;cols[x+dx]++;top=Math.min(top,y);bottom=Math.max(bottom,y);}}
   const H=bottom-top+1;if(H<16||H<height*.55)continue;
   const runs:[number,number][]=[];let start=-1;for(let x=0;x<=W;x++){if(x<W&&cols[x]>=Math.max(2,H*.045)){if(start<0)start=x;}else if(start>=0){runs.push([start,x]);start=-1;}}
   if(runs.length<2||runs.length>9)continue;
   let covered=0;for(const [l,r] of runs)for(let x=l;x<r;x++)covered+=cols[x];if(covered<ink*.985)continue;
   let value='';
   for(const [l,r] of runs){
    let y0=height,y1=-1,n=0;for(let y=top;y<=bottom;y++)for(let x=l;x<r;x++)if(buf[y*W+x]){y0=Math.min(y0,y);y1=Math.max(y1,y);n++;}
    const h=y1-y0+1,w=r-l,ratio=w/h;if(h<H*.80||h<16||ratio>.95||ratio<.07){value='';break;}
    if(ratio<.27){if(n/(h*w)<.30||n/(h*w)>.92){value='';break;}value+='1';continue;}
    let bits='';for(const [x0,x1,a,b] of zones){let on=0,area=0;for(let y=y0+Math.floor(a*h);y<y0+Math.ceil(b*h);y++)for(let x=l+Math.floor(x0*w);x<l+Math.ceil(x1*w);x++){on+=buf[y*W+x];area++;}const fill=on/area;if(fill>=.30)bits+='1';else if(fill<=.16)bits+='0';else{bits='';break;}}
    const digit=patterns[bits];if(digit===undefined){value='';break;}value+=digit;
   }
   if(value.length===runs.length)votes.set(value,(votes.get(value)||0)+1);
  }
 }
 if(votes.size!==1)return null;
 const [value,n]=[...votes][0];return n>=2?value:null;
}

// Only trim a bright LCD band bounded by dark margins, not arbitrary digit bounding boxes.
export function readLcdRegion(gray:Uint8Array,width:number,height:number):string|null{
 if(width<16||height<16||width>1600||height>600||gray.length!==width*height)return null;
 const hist=new Uint32Array(256);for(const v of gray)hist[v]++;
 function quantile(q:number){let n=0;for(let i=0;i<256;i++){n+=hist[i];if(n>=gray.length*q)return i;}return 255;}
 const dark=quantile(.20),light=quantile(.85);
 if(light-dark<50)return readSevenSegment(gray,width,height);
 const threshold=(dark+light)/2;
 let top=height,bottom=-1;
 for(let y=0;y<height;y++){let n=0;for(let x=0;x<width;x++)if(gray[y*width+x]>threshold)n++;if(n>=width*.45){top=Math.min(top,y);bottom=Math.max(bottom,y);}}
 const span=bottom-top+1,margin=Math.max(2,Math.ceil(height*.035));
 if(top<margin||height-1-bottom<margin||span<height*.35||span<24)return readSevenSegment(gray,width,height);
 // Require dark top and bottom strips. A light-background printed image uses the ordinary path.
 for(const y of [0,1,height-2,height-1]){let n=0;for(let x=0;x<width;x++)if(gray[y*width+x]>threshold)n++;if(n>width*.10)return readSevenSegment(gray,width,height);}
 let left=width,right=-1;
 for(let x=0;x<width;x++){let n=0;for(let y=top;y<=bottom;y++)if(gray[y*width+x]>threshold)n++;if(n>=span*.35){left=Math.min(left,x);right=Math.max(right,x);}}
 if(right-left+1<width*.65)return null;
 const guesses=new Set<string>();let successes=0;
 for(const fraction of [.04,.055,.07]){
  const inset=Math.max(2,Math.round(span*fraction)),y0=top+inset,y1=bottom+1-inset;
  const x0=left>=margin?left+inset:0,x1=width-1-right>=margin?right+1-inset:width;
  const w=x1-x0,h=y1-y0;if(w<16||h<16)continue;
  const interior=new Uint8Array(w*h);for(let y=y0;y<y1;y++)interior.set(gray.subarray(y*width+x0,y*width+x1),(y-y0)*w);
  const value=readSevenSegment(interior,w,h);if(value!==null){guesses.add(value);successes++;}
 }
 return guesses.size===1&&successes>=2?[...guesses][0]:null;
}

// Recover a one-sided or partially included LCD bezel only after the existing reader abstains.
// Require a broad, nearly monotonic light transition and a bright separator. Never move
// an inset beyond that separator. Repeated identical integer pixel rectangles are not votes.
export function readLcdWithEdgeRecovery(gray:Uint8Array,w:number,h:number):string|null {
 if(w<16||h<24||w>1600||h>600||gray.length!==w*h)return null;
 const direct=readLcdRegion(gray,w,h);if(direct!==null)return direct;
 const hist=new Uint32Array(256);for(const v of gray)hist[v]++;
 const q=(f:number)=>{let n=0;for(let i=0;i<256;i++){n+=hist[i];if(n>=gray.length*f)return i;}return 255;};
 const dark=q(.2),light=q(.85);if(light-dark<50)return null;const th=(dark+light)/2;
 const rows=Array.from({length:h},(_,y)=>{let n=0;for(let x=0;x<w;x++)if(gray[y*w+x]>th)n++;return n/w;});
 function edge(c:number[]){const limit=Math.floor(h*.30);if(c[0]>=.85)return null;for(let n=1;n<=limit;n++){if(c[n]>=.92&&c[n+1]>=.92){if(c.slice(0,n).some((v,i)=>i>1&&v<c[i-1]-.12))return null;let end=n+1;while(end+1<h&&c[end+1]>=.92)end++;return {start:n,end};}}return null;}
 const top=edge(rows),bot=edge(rows.slice().reverse());if(!top&&!bot)return null;const vals=new Set<string>(),attempts=new Set<string>();let k=0;
 for(const fraction of [0,.015,.03,.045]){const inset=Math.round(h*fraction),t=top?Math.min(top.start+inset,top.end):0,b=bot?Math.min(bot.start+inset,bot.end):0;if(h-t-b<24)continue;const key=t+':'+b;if(attempts.has(key))continue;attempts.add(key);const s=readSevenSegment(gray.subarray(t*w,(h-b)*w),w,h-t-b);if(s){vals.add(s);k++;}}
 return vals.size===1&&k>=2?[...vals][0]:null;
}
