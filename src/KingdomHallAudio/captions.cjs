'use strict';
const fs=require('node:fs'),path=require('node:path'),{spawn}=require('node:child_process'),os=require('node:os');
function cpuBudget(saved){
 const available=Math.max(1,os.availableParallelism?.()||os.cpus().length);
 const count=Math.min(available,Number.parseInt(process.env.KHA_CORE_COUNT,10)||available);
 return Number.isInteger(saved)&&saved>0?Math.min(count,saved):Math.max(1,Math.min(8,Math.floor(count/2)));
}
// Keep the corrected prefix. Append new draft words only when the two
// recognizers agree on a recent boundary. The next Whisper pass resolves gaps.
function combine(corrected,preview){
 if(!corrected)return preview;
 if(!preview)return corrected;
 const norm=w=>w.toLowerCase().replace(/[^a-z0-9]/g,'');
 const a=corrected.split(/\s+/).map(norm),b=preview.split(/\s+/);
 const right=b.map(norm);
 for(let n=Math.min(4,a.length);n>=1;n--){
  for(let end=Math.min(b.length,a.length+3);end>=Math.max(n,a.length-3);end--){
   if(n===1&&(a.at(-1).length<3||end!==a.length))continue;
   if(a.slice(-n).every((w,i)=>w&&w===right[end-n+i])){
    return [corrected,...b.slice(end)].join(' ');
   }
  }
 }
 return corrected;
}
function captions({state,ffmpeg,source,airFile,launch=spawn,root=__dirname}){
 const dir=path.resolve(root,'..','Speech');
 let key='',job=null,lines=[],status='off',spanish=false,next=0,seq=0;
 const waiting=new Set();
 let fallback=false;
 function report(message){
  if(!airFile)return;
  try{fs.writeFileSync(airFile+'.device',message)}catch{}
 }
 let revision=0;
 function snapshot(){return {revision,status,spanish,lines:lines.map(({at,phrase,preview,corrected,...row})=>row)}}
 function changed(){
  revision++;
  for(const finish of waiting)finish();
 }
 function stop(){
  if(job&&airFile)try{fs.unlinkSync(airFile+'.device')}catch{}
  const old=job;job=null;lines=[];status='off';spanish=false;
  if(old)for(const p of [old.reader,old.worker])if(p&&!p.killed)p.kill();
 }
 function start(c){
  const gpu=c.gpu&&!fallback;
  report(gpu?'Checking NVIDIA GPU...':fallback?'Retrying on CPU...':'Starting CPU captions...');
  const current=job={};status='loading';spanish=c.spanish;
  function fail(){
   if(job!==current)return;
   stop();
   if(gpu){fallback=true;start(c);changed();return}
   report('Caption engine failed. Retrying...');
   status='error';spanish=c.spanish;next=Date.now()+30000;changed();
  }
  try{
   const worker=current.worker=launch(path.join(dir,'env','Scripts','python.exe'),
    ['-I','-u',path.join(root,'speech.py'),'live',c.model,c.spanish?'es':'en',String(c.threads),c.timing,c.engine,...(gpu?['cuda']:[])],
    {windowsHide:true,stdio:['pipe','pipe','ignore']});
   worker.once('error',fail);worker.once('exit',fail);worker.stdin.on('error',fail);
   worker.stdout.on('error',fail);
   const rl=require('node:readline').createInterface({input:worker.stdout});
   rl.on('line',line=>{
    if(job!==current)return;
    try{
     const row=JSON.parse(line);
     if(row.state==='ready'){
      report(gpu?(row.gpu?String(row.gpu).slice(0,70)+' (CUDA)':'NVIDIA GPU (CUDA)'):fallback?'CPU (GPU session failed)':'CPU');
      status='ready';changed();
      const reader=current.reader=launch(ffmpeg,['-hide_banner','-nostdin','-loglevel','error',...source,'-vn','-ac','1','-ar','16000','-flush_packets','1','-f','s16le','pipe:1'],{windowsHide:true,stdio:['ignore','pipe','ignore']});
      reader.once('error',fail);reader.once('exit',fail);reader.stdout.on('error',fail);reader.stdout.pipe(worker.stdin);
     }else if(Number.isSafeInteger(row.phrase)){
      const phrase=row.phrase;
      let item=lines.find(r=>r.phrase===phrase);
      if(row.discard){
       if(item?.draft){lines=lines.filter(r=>r!==item);changed()}
      }else if(typeof row.translation==='string'){
       if(item?.pending){item.es=row.translation.slice(0,1200);item.pending=false;changed()}
      }else if((typeof row.en==='string'&&row.en)||(typeof row.preview==='string'&&row.preview)){
       if(item&&!item.draft)return;
       if(!item){
        if(phrase<=(current.removed||0))return;
        item={id:++seq,phrase,es:'',draft:true,pending:spanish};
        lines.push(item);lines.sort((a,b)=>a.phrase-b.phrase);
        if(lines.length>6)current.removed=lines.shift().phrase;
       }
       if(row.preview){
        item.preview=row.preview.slice(0,1000);
       }else{
        item.corrected=row.en.slice(0,1000);
        item.draft=!!row.draft;
        item.pending=spanish&&row.pending===true;
       }
       const text=item.draft?combine(item.corrected,item.preview):item.corrected;
       if(row.preview&&item.en===text)return;
       item.at=Date.now();item.en=text;
       changed();
      }
     }else if(typeof row.en==='string'&&row.en){
      lines.push({pending:spanish&&row.pending===true,id:++seq,at:Date.now(),en:row.en.slice(0,1000),es:spanish?String(row.es||'').slice(0,1200):''});
      lines=lines.slice(-6);changed();
     }else if(typeof row.translation==='string'&&lines.at(-1)?.pending){
      const latest=lines.at(-1);latest.es=row.translation.slice(0,1200);
      latest.pending=false;changed();
     }
    }catch{fail()}
   });
   worker.once('spawn',()=>{try{os.setPriority(worker.pid,os.constants.priority.PRIORITY_BELOW_NORMAL)}catch{}});
  }catch{fail()}
 }
 function tick(){
  const previous=[key,status,lines.length];
  lines=lines.filter(row=>Date.now()-row.at<45000);
  let c,session='';
  if(airFile&&state().live){
   try{
    const v=JSON.parse(fs.readFileSync(path.join(root,'captions.json'),'utf8').replace(/^\uFEFF/,''));
    if(v.enabled===true&&require('./speech-models.json').some(item=>item.id===v.model)){
     c={gpu:v.gpu===true,model:v.model,threads:cpuBudget(v.threads),engine:['vosk','zipformer'].includes(v.engine)?v.engine:'whisper',spanish:v.spanish===true,timing:['words','quick','long'].includes(v.timing)?v.timing:(v.quick===false?'long':'words')};
     if(c.engine!=='whisper')c.timing='words';
     session=JSON.stringify(c)+fs.statSync(airFile).mtimeMs;
    }
   }catch{}
  }
  if(key!==session){stop();key=session;next=0;fallback=false}
  if(session&&!job&&Date.now()>=next)start(c);
  if(previous[0]!==key||previous[1]!==status||previous[2]!==lines.length)changed();
 }
 const timer=setInterval(tick,400);timer.unref();
 return {
  available(){tick();return status==='ready'},
  read(){tick();return snapshot()},
  respond(res,since){
   tick();
   let timeout;
   function clear(){clearTimeout(timeout);waiting.delete(finish)}
   function finish(){
    clear();
    if(!res.destroyed)res.writeHead(200,{'Content-Type':'application/json'}).end(JSON.stringify(snapshot()));
   }
   if(since!==String(revision)||waiting.size>=40)return finish();
   waiting.add(finish);
   res.once('close',clear);
   timeout=setTimeout(finish,2500);
  },
  close(){clearInterval(timer);stop();changed()}
 };
}
module.exports=captions;
