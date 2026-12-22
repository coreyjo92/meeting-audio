'use strict';
const fs=require('node:fs'),path=require('node:path'),{createHash}=require('node:crypto'),{execFile}=require('node:child_process');
const dir=path.resolve(__dirname,'..','Speech'),uv=path.join(dir,'uv.exe'),python=path.join(dir,'env','Scripts','python.exe');
const [model,lang,engine="whisper",device="cpu"]=process.argv.slice(2);
const env={...process.env,UV_PYTHON_INSTALL_DIR:path.join(dir,'py'),UV_CACHE_DIR:path.join(dir,'cache'),UV_NO_CONFIG:'1',UV_NO_PROGRESS:'1',UV_PYTHON_DOWNLOADS:'automatic'};
function run(exe,args,pipe=false){
 return new Promise((resolve,reject)=>{
  const p=execFile(exe,args,{cwd:dir,windowsHide:true,env,timeout:1800000,maxBuffer:8*1024*1024},(err,stdout)=>err?reject(err):resolve(stdout));
  if(pipe)p.stdout.pipe(process.stdout,{end:false});
  p.stderr.pipe(process.stderr,{end:false});
 });
}
async function get(url){
 const r=await fetch(url,{headers:{'User-Agent':'KingdomHallAudio/0.3.11'},signal:AbortSignal.timeout(240000)});
 if(!r.ok)throw Error('Download failed');return r;
}
async function install(){
 if(!['cpu','cuda'].includes(device))throw Error('Device');
 if(!['whisper','vosk','zipformer'].includes(engine)||!require('./speech-models.json').some(item=>item.id===model)||!['es','en'].includes(lang))throw Error('Settings');
 fs.mkdirSync(dir,{recursive:true});
 if(!fs.existsSync(uv)){
  console.log('Downloading and verifying uv from Astral...');
  const release=await (await get('https://api.github.com/repos/astral-sh/uv/releases/latest')).json();
  const a=release.assets.find(x=>x.name==='uv-x86_64-pc-windows-msvc.zip');
  if(!a?.browser_download_url.startsWith('https://github.com/astral-sh/uv/releases/download/')||!a.digest)throw Error('Metadata');
  const bytes=Buffer.from(await (await get(a.browser_download_url)).arrayBuffer());
  if('sha256:'+createHash('sha256').update(bytes).digest('hex')!==a.digest)throw Error('Digest');
  const temp=fs.mkdtempSync(path.join(dir,'uv-'));
  try{
   const zip=path.join(temp,'uv.zip');fs.writeFileSync(zip,bytes);
   await run(path.join(process.env.SystemRoot,'System32','tar.exe'),['-xf',zip,'-C',temp,'uv.exe']);
   fs.renameSync(path.join(temp,'uv.exe'),uv);
  }finally{fs.rmSync(temp,{recursive:true,force:true})}
 }
 const gpuFlag=path.join(dir,model+'-'+lang+'-'+engine+'.autocuda.ready');
 if(device==='cuda')fs.rmSync(gpuFlag,{force:true});
 console.log('Preparing private Python environment...');
 if(!fs.existsSync(python))await run(uv,['venv','--managed-python','--python','3.12',path.join(dir,'env')]);
 let card=null;
 if(device==='cuda'){
  console.log('Checking the local NVIDIA driver and GPU generation...');
  try{card=JSON.parse(await run(python,['-I',path.join(__dirname,'speech.py'),'probe']))}
  catch{card={error:'NVIDIA driver query unavailable'}}
 }
 console.log('Installing CPU speech and translation libraries...');
 await run(uv,['pip','install','--python',python,'--only-binary',':all:','faster-whisper==1.2.1','sentencepiece>=0.2,<0.3','huggingface-hub>=0.27,<1','ctranslate2>=4.5,<5','numpy<3']);
 if(engine!=='whisper'){
  console.log('Installing '+engine+' for local draft captions...');
  const packages=engine==='vosk'?['vosk==0.3.45']:['--only-binary',':all:','sherpa-onnx>=1.12,<3'];
  await run(uv,['pip','install','--python',python,...packages]);
 }
 await run(python,['-I','-u',path.join(__dirname,'speech.py'),'install',model,lang,'2','words',engine],true);
 if(engine!=='whisper')fs.writeFileSync(path.join(dir,engine+'.ready'),'1');
 fs.writeFileSync(path.join(dir,model+'-'+lang+'.ready'),'1');
 if(lang==='es')fs.writeFileSync(path.join(dir,model+'-en.ready'),'1');
 if(device==='cuda'){
  if(!card||!['compat','current'].includes(card.profile)){
   console.log('CPU ready. '+(card?.error||'Compatible GPU unavailable')+'. No GPU libraries downloaded.');
   return;
  }
  const older=card.profile==='compat';
  const label=card.name+' (compute '+card.capability+')';
  const bundle=path.join(dir,'cuda12-'+card.profile+'-v1');
  const marker=path.join(bundle,'libraries.ok');
  const packages=['nvidia-cuda-runtime-cu12>=12,<13','nvidia-cublas-cu12>=12,<13',
    'nvidia-cuda-nvrtc-cu12>=12,<13',older?'nvidia-cudnn-cu12==9.10.2.21':'nvidia-cudnn-cu12>=9.14,<10'];
  if(older)packages.push('ctranslate2==4.6.0','setuptools<81');
  console.log(label+' - '+(older?'compatibility libraries (cuDNN 9.10.2)':'current CUDA 12 libraries'));
  try{
   if(!fs.existsSync(marker)){
    await run(uv,['pip','install','--python',python,'--target',bundle,'--only-binary',':all:','--no-deps',...packages]);
    fs.writeFileSync(marker,'1');
   }
   console.log('Testing '+label+' with '+model+'...');
   await run(python,['-I','-u',path.join(__dirname,'speech.py'),'install',model,lang,'2','words',engine,'cuda'],true);
   fs.writeFileSync(gpuFlag,label);
   console.log(label+' passed. Choose Save to use GPU captions.');
  }catch(err){
   console.error(err.message);
   console.log('CPU ready. GPU check failed on '+label+'. Check driver, space and speech-setup.err.log.');
  }
 }
}
install().catch(err=>{console.error(err.message);process.exitCode=1});
