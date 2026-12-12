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
