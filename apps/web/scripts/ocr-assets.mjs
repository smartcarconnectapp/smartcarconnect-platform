import {copyFileSync,mkdirSync,readdirSync,readFileSync} from 'node:fs';
import {join} from 'node:path';
const out='public/ocr/v1';
mkdirSync(join(out,'core'),{recursive:true});mkdirSync(join(out,'lang'),{recursive:true});
const packages={'tesseract.js':'6.0.1','tesseract.js-core':'6.1.2','@tesseract.js-data/eng':'1.0.0','@tesseract.js-data/tha':'1.0.0'};
for(const [name,version] of Object.entries(packages)){
 const p=join('node_modules',name);
 if(JSON.parse(readFileSync(join(p,'package.json'),'utf8')).version!==version)throw Error('OCR dependency pin mismatch: '+name);
 const licenses=readdirSync(p).filter(n=>/^licen[cs]e(?:\.|$)/i.test(n));
 for(const n of licenses)copyFileSync(join(p,n),join(out,name.replace(/[^a-z0-9]/gi,'-')+'-'+n));
}
copyFileSync('node_modules/tesseract.js/dist/worker.min.js',join(out,'worker.min.js'));
const core='node_modules/tesseract.js-core';
for(const name of ['tesseract-core','tesseract-core-simd','tesseract-core-lstm','tesseract-core-simd-lstm']){
 copyFileSync(join(core,name+'.wasm.js'),join(out,'core',name+'.wasm.js'));
 for(const f of readdirSync(core).filter(n=>n===name+'.wasm'))copyFileSync(join(core,f),join(out,'core',f));
}
copyFileSync('node_modules/@tesseract.js-data/eng/4.0.0_best_int/eng.traineddata.gz',join(out,'lang/eng.traineddata.gz'));

copyFileSync('node_modules/@tesseract.js-data/tha/4.0.0_best_int/tha.traineddata.gz',join(out,'lang/tha.traineddata.gz'));
