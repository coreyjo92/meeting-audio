// Operator-only. Credentials enter via stdin. Never pass them as arguments or log them.
'use strict';
const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),net=require('node:net');
const dns=require('node:dns').promises,https=require('node:https');
const {X509Certificate,createHash,randomUUID}=require('node:crypto');
const run=require('node:util').promisify(require('node:child_process').execFile);
const {once}=require('node:events');
class SetupError extends Error{}
function check(ok,msg){if(!ok)throw new SetupError(msg)}
function forHost(host){
 check(typeof host==='string'&&host.length<=68&&/^(?!((con|nul|aux|prn|com[0-9]|lpt[0-9])\.))([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/.test(host),'Enter a DNS name only, up to 68 characters.');
 const release='v5.10.3';
const profile=path.join(process.env.LOCALAPPDATA||os.homedir(),'KingdomHallAudio',host);
function privateV4(ip){return net.isIPv4(ip)&&/^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(ip)}
function local(ip){return privateV4(ip)&&Object.values(os.networkInterfaces()).flat().some(a=>!a.internal&&a.address===ip)}
function client(token,send=fetch){
 return async(route,method='GET',body)=>{
  let response,json;
  try{
   response=await send('https://api.cloudflare.com/client/v4/'+route,{method,redirect:'error',signal:AbortSignal.timeout(20000),
    headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
   json=await response.json();
  }catch{throw new SetupError('Cloudflare did not reply. Check the record in Cloudflare before retrying.')}
  check(response.ok&&json?.success===true,'Cloudflare rejected the request (HTTP '+response.status+'). Check the token and its permissions for the selected domain.');
  check(!(json.result_info?.total_pages>1),'Too many records. Review Cloudflare DNS.');
  return json.result;
 };
}
const idOK=x=>typeof x==='string'&&/^[0-9a-f]{32}$/i.test(x);
async function findZone(api){
 const labels=host.split('.');
 while(labels.length>=2){
  const zone=labels.join('.');
  const zones=await api('zones?name='+zone+'&status=active');
  check(Array.isArray(zones),'Unexpected zone response.');
  if(zones.length){
   check(zones.length===1&&zones[0].name===zone&&idOK(zones[0].id),'Check your Cloudflare zone and token.');
   return {base:'zones/'+zones[0].id+'/dns_records',zone};
  }
  labels.shift();
 }
 throw new SetupError('No matching active Cloudflare zone. Check Zone Read and DNS Edit for this domain.');
}
async function inspect(api,base){
 const rows=await api(base+'?name.exact='+host+'&per_page=100');
 check(Array.isArray(rows)&&rows.every(r=>r.name===host),'Unexpected DNS response. Check the hostname in Cloudflare.');
 const a=rows.filter(r=>r.type==='A');
 check(!rows.some(r=>['AAAA','CNAME','NS','HTTPS','SVCB'].includes(r.type))&&a.length<=1,'Conflicting DNS records at '+host+'. Review the records before running setup.');
 const old=a[0];
 check(!old||(idOK(old.id)&&privateV4(old.content)&&!old.meta?.managed_by_apps&&!old.meta?.managed_by_argo_tunnel),
   'The selected A record is public or managed by another service. Check DNS for the selected domain. Setup only replaces a single private IPv4 record.');
 return old;
}
async function update(api,base,initial,ip,isAssigned){
 const old=await inspect(api,base);
 check(isAssigned(ip),'Network address changed. Refresh the network list and run setup again.');
 const matches=r=>r?.content===ip&&r.proxied===false;
 if(matches(old))return 'Already set';
 check(old?.id===initial?.id&&old?.content===initial?.content&&old?.proxied===initial?.proxied&&old?.modified_on===initial?.modified_on,
  'DNS changed during setup. Review the record and try again.');
 const values={type:'A',name:host,content:ip,proxied:false};
 if(old)await api(base+'/'+old.id,'PATCH',values);
 else await api(base,'POST',{...values,ttl:1});
 check(matches(await inspect(api,base)),'Could not confirm the DNS change. Check Cloudflare before retrying.');
 return old?'Updated':'Created';
}
function childEnv(){
 const env={};
 for(const k of ['SystemRoot','WINDIR','TEMP','TMP','USERPROFILE','LOCALAPPDATA','APPDATA','ProgramData','SystemDrive'])
  if(process.env[k])env[k]=process.env[k];
 env.PATH=path.join(process.env.SystemRoot||'C:\\Windows','System32');
 return env;
}
async function getLego(dir){
 const exe=path.join(dir,'lego-'+release+'.exe');
 if(fs.existsSync(exe))return exe;
 const temp=fs.mkdtempSync(path.join(dir,'download-'));
 try{
  const resp=await fetch('https://api.github.com/repos/go-acme/lego/releases/tags/'+release,{signal:AbortSignal.timeout(30000),headers:{'User-Agent':'KingdomHallAudio/1.8'}});
  check(resp.ok,'Cannot reach the official lego release on GitHub. Check internet access and retry.');
  const meta=await resp.json();
  const asset=meta.assets.find(a=>/windows[_-]amd64\.(zip|tar\.gz)$/i.test(a.name));
  check(meta.tag_name===release&&asset?.browser_download_url.startsWith('https://github.com/go-acme/lego/releases/download/'+release+'/')&&/^sha256:[a-f0-9]{64}$/i.test(asset.digest),
   'Cannot verify the official lego Windows x64 download. No certificate tool installed.');
  const data=await fetch(asset.browser_download_url,{signal:AbortSignal.timeout(180000)});
  check(data.ok,'Certificate tool download failed. Check access to GitHub.');
  const bytes=Buffer.from(await data.arrayBuffer());
  check('sha256:'+createHash('sha256').update(bytes).digest('hex')===asset.digest.toLowerCase(),'Certificate tool checksum mismatch. Download discarded.');
  const archive=path.join(temp,asset.name.endsWith('.zip')?'lego.zip':'lego.tar.gz');
  fs.writeFileSync(archive,bytes);
  await run(path.join(process.env.SystemRoot,'System32','tar.exe'),['-xf',archive,'lego.exe'],{cwd:temp,windowsHide:true,timeout:60000,env:childEnv()});
  fs.renameSync(path.join(temp,'lego.exe'),exe);
  return exe;
 }catch(e){if(e instanceof SetupError)throw e;throw new SetupError('Could not install lego. Check GitHub access and Windows tar.exe, then try again.')}
 finally{fs.rmSync(temp,{recursive:true,force:true})}
}
async function checkPort(ip,port=443){
 const socket=net.createServer(c=>c.destroy());
 try{
  socket.listen({host:ip,port,exclusive:true});
  await once(socket,'listening');
 }catch(e){
  if(e.code==='EADDRINUSE')throw new SetupError('Port '+port+' is already in use on '+ip+'. Check for a running web server or another copy of the app.');
  if(e.code==='EACCES')throw new SetupError('Windows denied access to port '+port+' on '+ip+'. Check whether another service has reserved it.');
  throw new SetupError('Could not use '+ip+' on port '+port+'. Refresh the network list and check the selected adapter.');
 }finally{if(socket.listening)await new Promise(resolve=>socket.close(resolve))}
}
async function diagnostics(api,base,dep,zone){
 const name='_acme-challenge.'+host;
 const records=await api(base+'?name.exact='+name+'&per_page=100');
 check(Array.isArray(records)&&records.every(r=>r.name===name),'Unexpected response checking the DNS challenge.');
 check(!records.some(r=>['CNAME','NS'].includes(r.type)),'The challenge name is delegated. Review its CNAME or NS before using automatic setup.');
 const txt=records.filter(r=>r.type==='TXT').map(r=>r.content.replace(/^"|"$/g,''));
 let ca;
 try{
  const r=await (dep.send||fetch)('https://acme-v02.api.letsencrypt.org/directory',{signal:AbortSignal.timeout(12000)});
  ca=r.ok&&(await r.json()).newOrder;
 }catch{}
 check(ca,'Could not reach the Let\'s Encrypt directory over HTTPS. Check the PC clock, internet access and local filtering.');
 const resolver=dep.dns||new dns.Resolver({timeout:3500,tries:2});
 let ns;
 try{ns=await resolver.resolveNs(zone)}catch{}
 check(ns?.length,'The PC could not resolve the nameservers for the selected domain. Check domain activation and the local DNS resolver.');
 const cf=ns.some(n=>/(^|\.)ns\.cloudflare\.com\.?$/i.test(n));
 check(cf,'The PC does not see Cloudflare nameservers for the selected domain yet. Check domain activation and DNS delegation.');
 let note='No existing challenge TXT record was found. This is normal between requests.';
 if(txt.length){
  let visible=[];
  try{visible=(await resolver.resolveTxt(name)).map(parts=>parts.join(''))}catch{}
  note=txt.some(t=>visible.includes(t))?'This PC can see an existing challenge TXT record. Only a new request can confirm issuance.':'Cloudflare has a challenge TXT record that this PC cannot see yet. Allow time for DNS caching. A local DNS filter may also cause this.';
 }
 return {message:'Port 443 is available. Cloudflare read access, domain delegation and the certificate service responded. '+note+' No records changed.'};
}
// Return fixed, non-sensitive messages instead of displaying raw client output.
function issueError(e){
 const raw=String(e.stderr||'')+'\n'+String(e.stdout||'');
 const tell=(code,why)=>new SetupError('['+code+'] '+why);
 if(e.code==='ENOENT'||e.code==='EACCES'||e.code==='EPERM')return tell('TOOL','Windows could not start lego. Check the certificate tool and Windows application permissions.');
 if(e.killed||e.code==='ETIMEDOUT')return tell('TIME','Certificate tool timed out. Use Check setup before another attempt.');
 if(/rateLimited|rate limit|too many (certificates|failed authorizations|requests)|HTTP 429/i.test(raw)){
  const retry=raw.match(/retry after[: ]+(\d{4}-\d\d-\d\d[ T]\d\d:\d\d:\d\d)/i);
  return tell('LIMIT','Certificate rate limit reached. '+(retry?'Wait until after '+retry[1]+' UTC.':'Wait before trying again. Do not repeatedly request certificates.'));
 }
 if(/flag provided but not defined|unknown flag|invalid value .*flag|unknown command|incorrect usage/i.test(raw))return tell('CLI','The installed certificate tool rejected an option. Check the lego version.');
 if(/CAA record|:caa\b|CAA forbids/i.test(raw))return tell('CAA','Check the domain CAA records. They must allow Let\'s Encrypt to issue certificates.');
 if(/invalidContact|invalid email|invalid contact/i.test(raw))return tell('EMAIL','Check the email address used for the certificate.');
 if(/x509:|certificate has expired|not yet valid|unknown authority/i.test(raw))return tell('TRUST','The PC could not verify a secure connection. Check the clock and trusted certificates.');
 if(/SERVFAIL|DNSSEC/i.test(raw))return tell('DNS','A DNS lookup failed with SERVFAIL or DNSSEC errors. Check domain delegation and DNSSEC before retrying.');
 if(/incorrect TXT|no TXT record|NXDOMAIN|unauthorized.*challenge|dns problem:.*txt/i.test(raw))return tell('TXT','The certificate authority could not verify the new TXT record. Check nameservers, challenge delegation and DNS caching.');
 if(/propagation|timeout|timed out|deadline exceeded|no such host|dial udp|dial tcp|network is unreachable/i.test(raw))return tell('NETWORK','A DNS or network check timed out. Use Check setup to test domain and certificate service access.');
 if(/invalid.*token|authentication error|authentication failed|zone id|authorization header|missing credentials|cloudflare.*(403|permission|token)|invalid request headers/i.test(raw))return tell('TOKEN','Check the token for Zone Read and DNS Edit on the selected domain only.');
 if(/access is denied|permission denied|read-only file system|disk full/i.test(raw))return tell('DISK','Windows could not save certificate files. Check the user profile and available space.');
 if(/cloudflare|presenting token|present.*challenge/i.test(raw))return tell('PROVIDER','The DNS provider could not complete the challenge update. Check token permissions and the challenge record.');
 if(/register|account/i.test(raw))return tell('ACCOUNT','The certificate authority could not use the account. Check the account email and agreement.');
 const stage=/validation|validating|challenge|acme:.*solv/i.test(raw)?'VALIDATION':/obtain|order/i.test(raw)?'ORDER':'CLIENT';
 return tell(stage,'The certificate tool stopped'+(Number.isInteger(e.code)?' (exit '+e.code+')':'')+'. Run Check setup. Keep this error code for troubleshooting.');
}
async function issue(dir,token,email){
 const exe=await getLego(dir),store=path.join(dir,'acme');
 try{
  await run(exe,['run','--server','letsencrypt','--dns','cloudflare','--domains',host,'--email',email,'--accept-tos','--path',store,'--dns.propagation.wait','90s'],
   {cwd:dir,windowsHide:true,timeout:360000,env:{...childEnv(),CF_DNS_API_TOKEN:token}});
 }catch(e){
  throw issueError(e);
 }
 try{
  const prefix=path.join(store,'certificates',host);
  return {cert:fs.readFileSync(prefix+'.crt','utf8'),key:fs.readFileSync(prefix+'.key','utf8')};
 }catch{throw new SetupError('The certificate client did not produce both required files.')}
}
async function probe(bundle,domain=host,ca){
 let server;
 try{
  const leaf=new X509Certificate(bundle.cert);
  check(leaf.checkHost(domain)&&Date.now()>=Date.parse(leaf.validFrom)&&Date.now()<Date.parse(leaf.validTo),'The certificate name or date is invalid.');
  server=https.createServer({cert:bundle.cert,key:bundle.key,minVersion:'TLSv1.2'},(q,r)=>r.writeHead(204).end());
  server.listen(0,'127.0.0.1');await once(server,'listening');
  await new Promise((resolve,reject)=>{
   const q=https.get({host:'127.0.0.1',port:server.address().port,servername:domain,ca,agent:false,signal:AbortSignal.timeout(6000)},r=>{r.resume();r.statusCode===204?resolve():reject(new Error())});
   q.on('error',reject);
  });
  return new Date(leaf.validTo).toISOString();
 }catch{throw new SetupError('Local HTTPS test failed. Check certificate trust, name, private key and Windows clock.')}
 finally{server?.close()}
}
async function resolves(ip){
 let timer;
 try{
  const list=await Promise.race([dns.lookup(host,{all:true}),new Promise((_,reject)=>{timer=setTimeout(reject,5000)})]);
  return list.length>0&&list.every(x=>x.address===ip);
 }catch{return false}finally{clearTimeout(timer)}
}
async function perform(input,dep={}){
 const {mode,token,email,ip}=input;
 check(mode==='setup'||mode==='renew'||mode==='check','Unknown certificate action.');
 check(typeof token==='string'&&/^[A-Za-z0-9_.-]{20,512}$/.test(token),'Enter a Cloudflare API token, without the word Bearer.');
 if(mode!=='check')check(typeof email==='string'&&/^[a-zA-Z0-9_+.%][a-zA-Z0-9_+.%~-]*@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,63}$/.test(email),'Enter a valid account email for the certificate.');
 const setup=mode==='setup',isAssigned=dep.local||local;
 const dir=dep.dir||profile,api=dep.api||client(token);
 let base,initial;
 if(setup||mode==='check'){
  if(setup)check(input.accepted===true,'Accept the subscriber agreement in the setup window first.');
  check(privateV4(ip)&&isAssigned(ip),'Select a local private Ethernet or Wi-Fi address and try again.');
  await (dep.checkPort||checkPort)(ip);
  const {base:records,zone}=await findZone(api); base=records;
  initial=await inspect(api,base);
  if(mode==='check')return diagnostics(api,base,dep,zone);
 }
 fs.mkdirSync(dir,{recursive:true,mode:0o700});
 const target=path.join(dir,'active.json');
 let previous;
 if(fs.existsSync(target))previous=JSON.parse(fs.readFileSync(target,'utf8'));
 check(!previous||previous.host===host,'Unexpected certificate profile. Check the current Windows profile before continuing.');
 if(!setup){
  check(previous?.host===host,'No managed certificate. Run HTTPS setup first.');
  if(Date.parse(previous.expires)>Date.now()+30*86400000)return {changed:false,expires:previous.expires};
 }
 const bundle=await (dep.issue||issue)(dir,token,email);
 const expires=await (dep.probe||probe)(bundle);
 // Stage a verified pair before publishing DNS. A failed request leaves the prior pair intact.
 const staged=path.join(dir,'staged-'+randomUUID()+'.json');
 try{
  fs.writeFileSync(staged,JSON.stringify({host,ip:setup?ip:previous.ip,cert:bundle.cert,key:bundle.key,expires}),{flag:'wx',mode:0o600});
  const action=setup?await update(api,base,initial,ip,isAssigned):'Renewal';
  fs.renameSync(staged,target);
  return {changed:expires!==previous?.expires,expires,action,resolved:setup?await (dep.resolves||resolves)(ip):undefined};
 }finally{fs.rmSync(staged,{force:true})}
}
return {checkPort,issueError,perform,probe,local,privateV4,client,update,inspect,profile,host};
}
module.exports={forHost};
if(require.main===module)(async()=>{
 let raw='';
 for await(const data of process.stdin){raw+=data;if(raw.length>8192)throw new SetupError('Invalid setup information.')}
 const input=JSON.parse(raw.trim());
 const result=await forHost(input.host).perform(input);
 process.stdout.write(JSON.stringify({ok:true,...result}));
})().catch(e=>{
 process.stdout.write(JSON.stringify({ok:false,message:e instanceof SetupError?e.message:'Setup could not complete. Check disk access and review DNS before retrying.'}));
 process.exitCode=1;
});
