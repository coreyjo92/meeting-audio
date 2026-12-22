// Kingdom Hall Audio | no npm dependencies. Only player assets are served.
'use strict';
const http=require('node:http'),https=require('node:https'),fs=require('node:fs'),path=require('node:path');
const {spawn}=require('node:child_process');
const {X509Certificate}=require('node:crypto');
const isLocal=ip=>/^(?:127\.|10\.|172\.(?:1[6-9]|2\d|3[01])\.|192\.168\.|169\.254\.)/.test(ip);
const files={'/captions.js':'captions.js','/':'index.html','/index.html':'index.html','/player.js':'player.js','/style.css':'style.css','/app.webmanifest':'app.webmanifest','/sw.js':'sw.js','/icon-192.png':'icon-192.png','/icon-512.png':'icon-512.png','/apple-touch-icon.png':'apple-touch-icon.png'};
const mime={html:'text/html; charset=utf-8',css:'text/css',js:'text/javascript',webmanifest:'application/manifest+json',png:'image/png'};
const assets=new Map(Object.entries(files).map(([route,file])=>[route,[mime[file.split('.').pop()],fs.readFileSync(path.join(__dirname,'player',file))]]));
function start({ip,airFile="",domain='',fast=false,managedFile='',port=(managedFile||domain.toLowerCase()==='khaudio.stream'?443:8889),ffmpeg=path.join(__dirname,'tools','ffmpeg','ffmpeg.exe'),upstream=8891,source=['-rtsp_transport','tcp','-timeout','6000000','-analyzeduration','150000','-probesize','8192','-i','rtsp://127.0.0.1:8554/congregation'],certDir=path.join(__dirname,'tls')}){
 if(!isLocal(ip)||require('node:net').isIP(ip)!==4) throw Error('Select a local IPv4 address.');
 function credentials(){
   if(!managedFile)return {cert:fs.readFileSync(path.join(certDir,'fullchain.pem')),key:fs.readFileSync(path.join(certDir,'privkey.pem'))};
   const bundle=JSON.parse(fs.readFileSync(managedFile,'utf8'));
   if(bundle.host!==domain)throw Error('Unexpected managed certificate name.');
   return {cert:bundle.cert,key:bundle.key};
 }
 function readTLS(){
   const {cert,key}=credentials();
   const leaf=new X509Certificate(cert);
   if(!leaf.checkHost(domain)||Date.now()<Date.parse(leaf.validFrom)||Date.now()>=Date.parse(leaf.validTo))throw Error('Check certificate name and dates.');
   return {cert,key,minVersion:'TLSv1.2'};
 }
 let tls;
 if(domain){
   if(!/^[a-z0-9.-]+$/i.test(domain)||!domain.includes('.')) throw Error('Invalid DNS name.');
   tls=readTLS();
 }
 function state(){
   if(!airFile)return {live:true,fast};
   let value='';
   try{value=fs.readFileSync(airFile,'utf8').trim()}catch{}
   return {live:value==='fast'||value==='standard',fast:value==='fast'};
 }
 const subtitles=require('./captions.cjs')({state,ffmpeg,source,airFile});
 const listeners=new Set();
 let child, idle;
 function live(req,res){
   if(listeners.size>=40){res.writeHead(503).end();return;}
   res.writeHead(200,{'Content-Type':'audio/mpeg','Cache-Control':'no-store, no-transform','Accept-Ranges':'none','X-Accel-Buffering':'no'});
   if(req.method==='HEAD'){res.end();return;}
   res.flushHeaders();res.socket.setNoDelay(true);
   listeners.add(res);clearTimeout(idle);
   res.once('close',()=>{
     listeners.delete(res);
     if(!listeners.size){clearTimeout(idle);idle=setTimeout(()=>{if(!listeners.size&&child){const old=child;child=null;old.kill();}},3500);idle.unref();}
   });
   if(child)return;
   const worker=child=spawn(ffmpeg,['-hide_banner','-nostdin','-loglevel','warning',...source,'-map','0:a:0','-vn','-ac','1','-ar','48000','-c:a','libmp3lame','-b:a','96k','-write_xing','0','-id3v2_version','0','-flush_packets','1','-f','mp3','pipe:1'],{windowsHide:true,stdio:['ignore','pipe','inherit']});
   worker.stdout.on('data',chunk=>{
     if(worker!==child)return;
     for(const client of listeners){
       if(client.writableLength>65536)client.destroy();else client.write(chunk);
     }
   });
   worker.on('error',e=>console.error(e.message));
   worker.on('close',()=>{if(worker===child){child=null;for(const r of listeners)r.end();}});
 }
 function whep(req,res,route){
   const post=req.method==='POST' && route==='/congregation/whep';
   const del=req.method==='DELETE' && /^\/congregation\/whep\/[a-zA-Z0-9_-]{1,128}$/.test(route);
   if(!post&&!del){res.writeHead(405).end();return;}
   if(post && !/^application\/sdp\b/i.test(req.headers['content-type']||'')){res.writeHead(415).end();return;}
   let size=0,buffers=[];
   req.on('data',b=>{size+=b.length;if(size<=65536)buffers.push(b);else if(!res.headersSent)res.writeHead(413).end();});
   req.on('end',()=>{
     if(res.headersSent)return;
     const call=http.request({host:'127.0.0.1',port:upstream,path:route,method:req.method,headers:{'Content-Type':'application/sdp','Content-Length':size}},reply=>{
       const h={'Content-Type':reply.headers['content-type']||'text/plain'};
       if(reply.headers.location){
         const local=new URL(reply.headers.location,'http://127.0.0.1:'+upstream+route).pathname;
         if(/^\/congregation\/whep\/[a-zA-Z0-9_-]{1,128}$/.test(local))h.Location=local;
       }
       res.writeHead(reply.statusCode,h);reply.pipe(res);
     });
     call.setTimeout(10000,()=>call.destroy());
     call.on('error',()=>{if(!res.headersSent)res.writeHead(502);res.end();});
     call.end(Buffer.concat(buffers));
   });
 }
 function handle(req,res){
   const route=req.url.split('?')[0];
   res.setHeader('Cache-Control','no-store');
   res.setHeader('X-Content-Type-Options','nosniff');
   res.setHeader('Content-Security-Policy',"default-src 'self'; frame-ancestors 'none'; object-src 'none'; base-uri 'none'; media-src 'self' blob:; connect-src 'self'; form-action 'none'");
   res.setHeader('Permissions-Policy','microphone=(), camera=(), geolocation=()');
   res.setHeader('Referrer-Policy','no-referrer');
   const host=req.headers.host?.toLowerCase(),expected=(domain||ip).toLowerCase();
   const authority=expected+':'+(port||server.address().port);
   const plainHostAllowed=!!tls&&port===443&&host===expected;
   if(!isLocal(req.socket.remoteAddress)||(!plainHostAllowed&&host!==authority)){res.writeHead(403).end();return;}
   if(req.headers['sec-fetch-site']==='cross-site'&&route!=='/'&&route!=='/congregation'){res.writeHead(403).end();return;}
   if(route==='/captions.json'&&req.method==='GET'){
     const since=new URLSearchParams(req.url.split('?')[1]).get('since');
     subtitles.respond(res,since);return;
   }
   if(route==='/status.json'&&req.method==='GET'){
     const live=state().live;
     const info={live};
     if(live&&subtitles.available())info.captions=true;
     res.writeHead(200,{'Content-Type':'application/json'}).end(JSON.stringify(info));return;
   }
   if((route==='/live.mp3'||(route==='/congregation/whep'&&req.method==='POST'))&&!state().live){
     res.writeHead(503,{'Retry-After':'3'}).end();return;
   }
   if(route.startsWith('/congregation/whep'))return whep(req,res,route);
   if(!['GET','HEAD'].includes(req.method)){res.writeHead(405).end();return;}
   if(route==='/congregation'||route==='/congregation/'){res.writeHead(302,{Location:'/'}).end();return;}
   if(route==='/live.mp3')return live(req,res);
   if(route==='/capture.json'){
     res.writeHead(200,{'Content-Type':'application/json'}).end(JSON.stringify({fast:state().fast}));
     return;
   }
   if(!assets.has(route)){res.writeHead(404).end();return;}
   const [type,bytes]=assets.get(route);
   res.writeHead(200,{'Content-Type':type,'Content-Length':bytes.length});res.end(bytes);
 }
 const server=tls?https.createServer(tls,handle):http.createServer(handle);
 if(tls&&managedFile){
   const reload=()=>{try{server.setSecureContext(readTLS())}catch{console.error('Kept previous certificate. Check managed HTTPS setup.')}};
   fs.watchFile(managedFile,{interval:5000,persistent:false},reload);
   server.on('close',()=>fs.unwatchFile(managedFile,reload));
 }
 server.on('close',()=>{subtitles.close();clearTimeout(idle);if(child)child.kill();});
 server.listen(port,ip,()=>{
   const suffix=tls&&port===443?'':':'+server.address().port;
   console.log('Player listening on '+(domain?'https://'+domain:'http://'+ip)+suffix+'/');
 });
 return server;
}
module.exports=start;
if(require.main===module){
 const args=process.argv.slice(2);
 const [ip,domain='']=args.filter(a=>!a.startsWith('--'));
 const managedFile=args.includes('--managed')?path.join(require('./https-setup.cjs').forHost(domain).profile,'active.json'):'';
 const panel=args.find(a=>a.startsWith('--panel='));
 const pid=panel?Number(panel.slice(8)):0;
 if(panel&&(!Number.isSafeInteger(pid)||pid<=0))throw Error('Invalid panel ID');
 const airFile=pid?path.join(__dirname,'logs','onair-'+pid+'.txt'):'';
 const server=start({ip,domain,managedFile,airFile,fast:args.includes('--fast-capture')});
 if(pid)setInterval(()=>{try{process.kill(pid,0)}catch(e){if(e.code==='ESRCH')process.exit(0)}},5000).unref();
 server.once('error',e=>{
   if((managedFile||domain==='khaudio.stream')&&['EACCES','EADDRINUSE'].includes(e.code)){
     console.error('Cannot listen on HTTPS port 443 at '+ip+'. The port is in use or reserved. Check PWA / HTTPS > Check setup.');
   }else console.error('Listening server error: '+e.code);
   process.exitCode=1;
   server.close();
 });
}
