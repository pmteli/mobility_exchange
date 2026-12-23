const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const source = fs.readFileSync('app/assets/javascripts/design.js','utf8').split('// Each selected image is checked privately before listing submission.')[1].split('// Keep required-field guidance')[0];
const node = () => ({children:[], listeners:{}, dataset:{}, classList:{add(){}}, append(x){this.children.push(x)}, replaceChildren(){this.children=[]}, setAttribute(){}, removeAttribute(){}, addEventListener(k,f){this.listeners[k]=f}, scrollIntoView(){}});
const input=node(), submit=node(), form=node(), previews=node(), error=node(), details=node(), progress=node(), window=node();
submit.textContent="Submit for review"; progress.hidden=true;
form.reportValidity=()=>true;
input.files=[]; input.form=form; input.closest=()=>({dataset:{screeningUrl:'/check'}}); input.setCustomValidity=m=>input.validationMessage=m;
form.querySelector=s=>s==='[data-equipment-submit]' ? submit : progress;
const camera=node(), screenFiles=[], sizes=[];
window.matchMedia=()=>({...node(),matches:true});
const photo=(name,lastModified,width=400,height=300,size=123)=>({
 name,type:'image/jpeg',size,lastModified,
 arrayBuffer:async()=>Uint8Array.from([255,216,255,192,0,11,8,height>>8,height,width>>8,width,1,1,17,0]).buffer
});
const canvas={getContext:()=>({fillRect(){},drawImage(){}}),toBlob(cb){sizes.push([this.width,this.height]); cb(new Blob(['resized'],{type:'image/jpeg'}))}};
const document={querySelector:s=>({'[data-equipment-camera]':camera,'[data-equipment-camera-button]':node(),'[data-equipment-camera-actions]':node(),'[data-equipment-upload]':input,'[data-upload-previews]':previews,'[data-photo-errors]':details,'meta[name=csrf-token]':{content:'token'}}[s]),querySelectorAll:()=>[],getElementById:()=>error,createElement:tag=>tag==="canvas"?canvas:node()};
let response;
vm.runInNewContext(source,{document,window,WeakMap,Promise,FormData:class{append(k,file){screenFiles.push(file)}},
 File:require('node:buffer').File,URL:{createObjectURL:()=>'/test',revokeObjectURL(){}},
 Image:class{naturalWidth=8000;naturalHeight=6000;async decode(){} removeAttribute(){} },AbortController, setTimeout,clearTimeout,DataTransfer:class{constructor(){this.files=[];this.items={add:f=>this.files.push(f)}}},FileReader:class{addEventListener(){} readAsDataURL(){}},fetch:async()=>({json:async()=>response})});
const tick=()=>new Promise(resolve=>setImmediate(resolve));
(async()=>{
 assert.equal(submit.disabled,true,'empty selection');
 response={state:'accepted',equipment_category:'uncertain'};
 input.files=[photo('closeup.jpg',1)]; input.listeners.change();
 assert.equal(submit.disabled,true,'screening in progress');
 assert.match(error.textContent,/wait/);
 await tick(); assert.equal(submit.disabled,false,'checked photo alone');
 assert.equal(error.textContent,'');
 response={state:'accepted',equipment_category:'recognized'};
 input.files=[photo('overview.jpg',2)];input.listeners.change(); await tick();
 assert.equal(submit.disabled,false,'recognized overview plus supplementary');
 previews.children[1].children.at(-1).listeners.click();
 assert.equal(submit.disabled,false,'remaining checked photo is sufficient');
 response={state:'rejected',equipment_category:'unrelated'};
 input.files=[photo('bad.jpg',3)];input.listeners.change();await tick();
 assert.equal(submit.disabled,true,'rejected photo');
 const event=()=>({defaultPrevented:false,preventDefault(){this.defaultPrevented=true}});
 let attempt=event(); form.listeners.submit(attempt);
 assert.equal(attempt.defaultPrevented,true,'invalid photos prevent submission');
 assert.equal(progress.hidden,true,'invalid submission has no waiting state');
 previews.children[1].children.at(-1).listeners.click();
 form.reportValidity=()=>false;
 attempt=event(); form.listeners.submit(attempt);
 assert.equal(attempt.defaultPrevented,true,'required fields block submission');
 assert.equal(submit.disabled,false,'validation errors allow correction');
 form.reportValidity=()=>true;
 attempt=event(); form.listeners.submit(attempt);
 assert.equal(attempt.defaultPrevented,false,'valid submission proceeds');
 assert.equal(submit.disabled,true);
 assert.equal(submit.textContent,'Submitting…');
 assert.equal(progress.hidden,false);
 attempt=event(); form.listeners.submit(attempt);
 assert.equal(attempt.defaultPrevented,true,'repeat click or Enter cannot resubmit');
 response={state:'accepted'};
 input.files=[photo('late.jpg',4)];
 input.listeners.change(); await tick();
 assert.equal(submit.disabled,true,'late screening callback does not unlock submission');
 window.listeners.pageshow();
 assert.equal(submit.disabled,false,'back navigation restores form');
 assert.equal(submit.textContent,'Submit for review');
 assert.equal(progress.hidden,true);
 camera.files=[photo('camera.jpg',5,8000,6000)];
 camera.listeners.change();
 assert.equal(submit.disabled,true);
 await tick();
 assert.deepEqual(sizes,[[2400,1800]]);
 assert.equal(input.files.at(-1),screenFiles.at(-1));
 assert.equal(input.files.at(-1).name,'equipment.jpg');
 assert.equal(submit.disabled,false);
 input.files=[photo('library.jpg',6,4000,3000,8*1024*1024)];
 input.listeners.change(); await tick();
 assert.equal(sizes.length,2);
 assert.equal(input.files.at(-1),screenFiles.at(-1));
 for (const [name,type] of [['phone.JPG','image/jpg'],['phone',''],['photo','application/octet-stream'],['image.txt','text/plain'],['photo.png','image/png']]) {
  const jpg={...photo(name,10),type};
  input.files=[jpg]; input.listeners.change(); await tick();
  assert.equal(screenFiles.at(-1).type,'image/jpeg');
  assert.equal(input.files.at(-1),screenFiles.at(-1));
  assert.deepEqual(await screenFiles.at(-1).arrayBuffer(),await jpg.arrayBuffer());
  assert.equal(submit.disabled,false);
  previews.children.at(-1).children.at(-1).listeners.click();
 }
 const png={...photo('extensionless',11),type:'',arrayBuffer:async()=>Uint8Array.from([
  137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82,0,0,0,1,0,0,0,1,8,2,0,0,0,0,0,0,0,0,0,0,1,73,68,65,84
 ]).buffer};
 input.files=[png]; input.listeners.change(); await tick();
 assert.equal(screenFiles.at(-1).type,'image/png');
 assert.deepEqual(await screenFiles.at(-1).arrayBuffer(),await png.arrayBuffer());
 previews.children.at(-1).children.at(-1).listeners.click();
 const sent=screenFiles.length;
 for (const [bad,pattern] of [[photo('huge.jpg',7,10000,8000),/too large/],
   [photo('huge-file.jpg',8,4000,3000,26*1024*1024),/25 MB/],
   [{...photo('pretend.jpg',12),arrayBuffer:async()=>new TextEncoder().encode('%PDF-1.4 example').buffer},/Retake/],
   [{...photo('broken.jpg',9),type:'',arrayBuffer:async()=>new ArrayBuffer(0)},/Retake/]]) {
  input.files=[bad];input.listeners.change();await tick();
  assert.equal(submit.disabled,true);
  assert.match(previews.children.at(-1).children.find(x=>pattern.test(x.textContent))?.textContent || '',pattern);
  assert.equal(screenFiles.length,sent);
  previews.children.at(-1).children.at(-1).listeners.click();
  assert.equal(submit.disabled,false);
 }
 console.log('PASS: high-resolution camera, large library photo, screening consistency and error recovery');
 console.log('PASS: photo validation, submission lock, repeat submit, validation recovery and back navigation');
})().catch(e=>{console.error(e);process.exitCode=1});
