'use strict';
const fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto');
const repo='coreyjo92/kingdom-hall-audio',current='0.3.11';
const api='https://api.github.com/repos/'+repo+'/releases?per_page=100';
const headers={'User-Agent':'KingdomHallAudio/'+current,Accept:'application/vnd.github+json'};
const hash=b=>crypto.createHash('sha256').update(b).digest('hex');
function compare(a,b){
 const y=b.split('.').map(Number);
 return a.split('.').reduce((v,x,i)=>v||Number(x)-y[i],0);
}
function select(rows,beta){
 if(!Array.isArray(rows))throw Error('Unexpected GitHub response.');
 const options=[];
 for(const row of rows){
  if(row.draft!==false||!(row.prerelease===false||beta&&row.prerelease===true))continue;
  const m=/^v((?:0|[1-9]\d{0,3})\.(?:0|[1-9]\d{0,3})\.(?:0|[1-9]\d{0,3}))$/.exec(row.tag_name);
  if(!m||compare(m[1],current)<=0)continue;
  const version=m[1],name='Kingdom-Hall-Audio-Setup-'+version+'.exe';
  const url='https://github.com/'+repo+'/releases/download/v'+version+'/'+name;
  const asset=row.assets?.find(a=>a.name===name&&a.state==='uploaded');
  if(!asset)continue;
  if(asset.browser_download_url!==url||!/^sha256:[a-f0-9]{64}$/.test(asset.digest)||!Number.isSafeInteger(asset.size)||asset.size<1||asset.size>32*1024*1024)throw Error('Cannot verify release metadata. Visit GitHub Releases.');
  options.push({version,name,url,beta:row.prerelease,notes:String(row.body||'').slice(0,2400),sha:asset.digest.slice(7),size:asset.size});
 }
 return options.sort((a,b)=>compare(b.version,a.version))[0]||null;
}
async function fetchRelease(beta,send=fetch){
 const res=await send(api,{headers,redirect:'error',signal:AbortSignal.timeout(12000)});
 if(!res.ok)throw Error(res.status===404?'Public releases are not available yet.':res.status===403?'GitHub request limit reached. Try again later.':'GitHub returned HTTP '+res.status);
 return select(await res.json(),beta);
}
async function download(item,dir,send=fetch){
 let url=item.url;
 const signal=AbortSignal.timeout(90000);
 for(let i=0;i<4;i++){
  const res=await send(url,{redirect:'manual',signal});
  if([301,302,303,307,308].includes(res.status)){
   const next=new URL(res.headers.get('location'),url);
   if(next.protocol!=='https:'||!['release-assets.githubusercontent.com','objects.githubusercontent.com'].includes(next.host)||next.username||next.password)throw Error('Unexpected download host.');
   url=next.href;continue;
  }
  if(res.status!==200)throw Error('Download failed.');
  const parts=[];let size=0;
  for await(const part of res.body){
   size+=part.length;
   if(size>item.size)throw Error('Incorrect download size.');
   parts.push(part);
  }
  const bytes=Buffer.concat(parts);
  if(size!==item.size||hash(bytes)!==item.sha||bytes[0]!==77||bytes[1]!==90)throw Error('Installer verification failed. Nothing installed.');
  fs.mkdirSync(dir,{recursive:true});
  const file=path.join(fs.mkdtempSync(path.join(dir,'release-')),item.name);
  fs.writeFileSync(file,bytes,{flag:'wx'});
  return file;
 }
 throw Error('Too many redirects.');
}
module.exports={select,compare,download,fetchRelease};
if(require.main===module)(async()=>{
 const [, ,channel,version,sha]=process.argv;
 const item=await fetchRelease(channel==='beta');
 let file;
 if(version){
  if(!item||item.version!==version||item.sha!==sha)throw Error('Release changed. Check for updates again.');
  file=await download(item,path.join(process.env.LOCALAPPDATA,'KingdomHallAudio','Updates'));
 }
 console.log(JSON.stringify({ok:true,item,file}));
})().catch(e=>console.log(JSON.stringify({ok:false,message:e.message})));
