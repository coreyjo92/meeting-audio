'use strict';
const $=id=>document.getElementById(id);
const audio=$('sound'), session=navigator.mediaSession;
const ios=/iPhone|iPad|iPod/.test(navigator.userAgent)||(navigator.platform==='MacIntel'&&navigator.maxTouchPoints>1);
function pref(k,d){try{return localStorage.getItem(k)??d}catch{return d}}
function remember(k,v){try{localStorage.setItem(k,String(v))}catch{}}
// Keep the original storage key and values so previous choices survive updates.
const supportsRTC=typeof window.RTCPeerConnection==='function';
let mode=supportsRTC && pref('playerMode','rtc')!=='bg'?'rtc':'bg';
let intent=false, playing=false, revision=0, pc, resource, retry, guard, abort, attempts=0, paused=false;
function status(s,state='idle'){
 $('status').textContent=s;$('status').dataset.state=state;
 playing=state==='live';
 $('action').textContent=playing?'Pause':intent?'Cancel':paused?'Resume live':'Listen live';
 $('listen').firstElementChild.className=playing?'pause':intent?'cancel':'play';
 if(session)try{session.playbackState=playing?'playing':paused?'paused':'none'}catch{}
}
function notice(s=''){$('issue').textContent=s;$('issue').hidden=!s}
// Only gather local receive statistics while the listener opens help.
let previousReport=null, statsTimer;
async function showBuffer(){
 clearTimeout(statsTimer);
 const current=pc, target=$('stats');
 target.hidden=!$('help').open || !current || mode!=='rtc' || !playing;
 if(target.hidden){previousReport=null;return}
 try{
   const reports=await current.getStats();
   if(current!==pc || !$('help').open)return;
   const list=Array.from(reports.values());
   const info=list.find(v=>v.type==='inbound-rtp' && (v.kind||v.mediaType||'audio')==='audio');
   const pairId=list.find(v=>v.type==='transport'&&v.selectedCandidatePairId)?.selectedCandidatePairId;
   const pair=reports.get(pairId)||list.find(v=>v.type==='candidate-pair'&&v.nominated&&v.state==='succeeded');
   const proto=reports.get(pair?.remoteCandidateId)?.protocol;
   const lines=[];
   if(info && Number.isFinite(info.jitterBufferDelay) && info.jitterBufferEmittedCount>0){
     const last=previousReport?.id===info.id?previousReport:null;
     const total=info.jitterBufferDelay-(last?.jitterBufferDelay||0);
     const samples=info.jitterBufferEmittedCount-(last?.jitterBufferEmittedCount||0);
     if(samples>0&&total>=0)lines.push('WebRTC buffer '+Math.round(total*1000/samples)+' ms');
     previousReport=info;
   }
   if(proto)lines.push(proto.toUpperCase());
   if(Number.isFinite(pair?.currentRoundTripTime))lines.push('network round trip '+Math.round(pair.currentRoundTripTime*1000)+' ms');
   target.textContent=lines.length?lines.join(' · ')+'. These figures cover only part of the audio path.':'This browser has no timing data yet.';
 }catch{target.textContent='Timing data is unavailable in this browser.'}
 if(current===pc && $('help').open && playing)statsTimer=setTimeout(showBuffer,2000);
}
$('help').ontoggle=showBuffer;
function displayMode(){
 for(const m of ['bg','rtc'])$(m).setAttribute('aria-pressed',String(m===mode));
 $('fallback').hidden=mode!=='bg';
 $('note').hidden=supportsRTC;
}
function setMuted(m){audio.muted=m;$('mute').setAttribute('aria-pressed',String(m));$('mute').textContent=m?'Unmute':'Mute'}
function volume(){
 const value=Number($('volume').value);
 try{audio.volume=value/100}catch{}
 if(ios||Math.abs(audio.volume-value/100)>.011){$('volumeBox').hidden=true;$('physical').hidden=false;return}
 $('pct').textContent=value+'%';remember('hallVolume',value);
}
$('volume').value=pref('hallVolume','70');volume();
$('volume').oninput=()=>{volume();if(audio.muted)setMuted(false)};
$('mute').onclick=()=>setMuted(!audio.muted);
function release(){
 clearTimeout(statsTimer);previousReport=null;$('stats').hidden=true;
 revision++;clearTimeout(retry);clearTimeout(guard);
 if(abort)abort.abort();abort=null;
 if(resource){fetch(resource,{method:'DELETE',keepalive:true}).catch(()=>{});resource=null}
 if(pc){pc.onconnectionstatechange=null;pc.ontrack=null;pc.close();pc=null}
 audio.onpause=audio.onplaying=audio.onwaiting=audio.onerror=audio.onended=null;
 audio.pause();audio.srcObject=null;audio.removeAttribute('src');audio.load();
}
function stop(){
 if(available===false)return;
 paused=playing||paused;intent=false;release();notice();status(paused?'Paused':'Ready to listen');
}
function failed(n,err){
 if(n!==revision||!intent)return;
 if(err?.name==='NotAllowedError'){stop();notice('Tap Listen live or Resume live to allow playback.');return}
 release();
 if(++attempts>4){intent=false;status('Could not connect');notice('Check the Kingdom Hall Wi-Fi and tap Reconnect.'+(mode==='rtc'?' If it still fails, open Advanced settings and choose Legacy.':''));return}
 const wait=Math.min(8,2**(attempts-1));
 status('Reconnecting in '+wait+' s','trying');
 notice(mode==='rtc'?'If Low delay cannot connect, open Advanced settings and choose Legacy.':'Check that you are connected to the Kingdom Hall Wi-Fi.');
 retry=setTimeout(connect,wait*1000);
}
async function lowDelay(n){
 const conn=pc=new RTCPeerConnection({iceServers:[]});
 const controller=abort=new AbortController();
 const rx=conn.addTransceiver('audio',{direction:'recvonly'}).receiver;
 // Let the browser choose a safe minimum when the operator chooses Fast capture.
 // A fresh request per connection also picks up profile changes after a restart.
 if(rx && 'jitterBufferTarget' in rx){
   fetch('/capture.json',{cache:'no-store',signal:controller.signal}).then(r=>r.json()).then(config=>{
     if(n===revision && config.fast && conn===pc)rx.jitterBufferTarget=0;
   }).catch(()=>{});
 }
 conn.ontrack=e=>{
   if(n!==revision)return;
   audio.srcObject=new MediaStream([e.track]);
   e.track.onended=()=>failed(n);
   audio.play().catch(err=>failed(n,err));
 };
 conn.onconnectionstatechange=()=>{
   if(n!==revision)return;
   if(conn.connectionState==='failed')failed(n);
   if(conn.connectionState==='disconnected')setTimeout(()=>{if(n===revision&&conn.connectionState==='disconnected')failed(n)},3500);
 };
 await conn.setLocalDescription(await conn.createOffer());
 if(conn.iceGatheringState!=='complete')await new Promise(resolve=>{
   const finish=()=>{clearTimeout(deadline);conn.onicegatheringstatechange=null;resolve()};
   const deadline=setTimeout(finish,2500);
   conn.onicegatheringstatechange=()=>{if(conn.iceGatheringState==='complete')finish()};
 });
 if(n!==revision)return;
 const response=await fetch('/congregation/whep',{method:'POST',headers:{'Content-Type':'application/sdp'},body:conn.localDescription.sdp,signal:controller.signal});
 if(!response.ok)throw Error('Broadcast unavailable');
 if(n!==revision)return;
 const loc=response.headers.get('Location');
 if(loc&&/^\/congregation\/whep\/[a-zA-Z0-9_-]+$/.test(loc))resource=loc;
 await conn.setRemoteDescription({type:'answer',sdp:await response.text()});
}
function connect(){
 release();const n=revision;intent=true;notice();status('Connecting…','trying');
 try{if(navigator.audioSession)navigator.audioSession.type='playback'}catch{}
 if(session&&window.MediaMetadata)try{
   session.metadata=new MediaMetadata({title:'Meeting Audio',artist:'Kingdom Hall Audio',artwork:[{src:'/icon-512.png',sizes:'512x512',type:'image/png'}]});
 }catch{}
 guard=setTimeout(()=>failed(n),18000);
 audio.onplaying=()=>{
   if(n!==revision||audio.paused||!intent)return;
   clearTimeout(guard);paused=false;notice();status('Listening live','live');showBuffer();
   setTimeout(()=>{if(n===revision&&playing)attempts=0},6000);
 };
 audio.onwaiting=()=>{if(n===revision&&playing){status('Buffering…','trying');clearTimeout(guard);guard=setTimeout(()=>failed(n),14000)}};
 audio.onerror=audio.onended=()=>failed(n);
 audio.onpause=()=>{
   if(n!==revision||!intent||!audio.paused||audio.ended||audio.error)return;
   if(playing){paused=true;stop();notice('Playback paused. Tap Resume live to rejoin the meeting.')}
 };
 if(mode==='bg'){audio.src='/live.mp3';audio.play().catch(e=>failed(n,e))}
 else lowDelay(n).catch(e=>failed(n,e));
}
let available=null,pollTimer,polling=false;
function start(){
 if(available===false){pollMeeting();return}
 attempts=0;connect();
}
function showMeeting(next){
 if(next===available)return;
 available=next;
 const waiting=next===false;
 $('listen').disabled=waiting;
 $('mute').disabled=waiting;
 $('reset').textContent=waiting?'Check now':'Reconnect';
 $('standby').hidden=!waiting;
 if(waiting){
  intent=false;paused=false;release();notice();
  status('Waiting for meeting audio');
  $('action').textContent='Audio off';
 }else if(!intent){
  notice();
  status(paused?'Paused':'Ready to listen');
 }
}
async function pollMeeting(){
 if(polling)return;
 polling=true;clearTimeout(pollTimer);
 const controller=new AbortController();
 const timer=setTimeout(()=>controller.abort(),5000);
 try{
  const response=await fetch('/status.json',{cache:'no-store',signal:controller.signal});
  if(!response.ok)throw Error();
  const result=await response.json();
  if(typeof result.live==='boolean'){
   showMeeting(result.live);
   const cc=$('cc');
   if(cc){
    cc.hidden=!(result.live&&result.captions===true);
    cc.syncAvailability?.();
   }
  }
 }catch{
  if(!intent&&typeof fetch==='function'){
   showMeeting(null);
   status('Waiting for connection');
   notice('Check the Kingdom Hall Wi-Fi. The listening page will retry automatically.');
  }
 }finally{
  clearTimeout(timer);polling=false;
  pollTimer=setTimeout(pollMeeting,3000);
 }
}
$('listen').onclick=()=>intent?stop():start();
$('reset').onclick=start;
$('rtc').disabled=!supportsRTC;
for(const m of ['bg','rtc'])$(m).onclick=()=>{
 if(mode===m || (m==='rtc'&&!supportsRTC))return;
 mode=m;remember('playerMode',mode);displayMode();if(intent)start();
};
displayMode();status('Ready to listen');
if(typeof fetch==='function')pollMeeting();
window.addEventListener('pageshow',pollMeeting);
if(session)for(const [action,fn] of Object.entries({play:start,pause:stop,stop:stop}))try{session.setActionHandler(action,fn)}catch{}
window.addEventListener('online',()=>{if(intent&&!playing)start()});
document.addEventListener('visibilitychange',()=>{
 if(!document.hidden)pollMeeting();
 if(!document.hidden&&intent&&playing&&(audio.paused||audio.ended||audio.error||pc?.connectionState==='failed'))start();
});
window.addEventListener('pagehide',stop);
const installed=matchMedia('(display-mode: standalone)').matches||navigator.standalone;
$('install').hidden=!!installed;
$('how').textContent= !isSecureContext?'You can listen in this browser. For installation, request the secure HTTPS listening link from the audio operator.':ios?'In Safari, tap Share, then Add to Home Screen. Enable Open as Web App if shown, then tap Add.':'In Chrome, open the menu and choose Install app or Add to Home screen.';
if(isSecureContext&&'serviceWorker' in navigator)navigator.serviceWorker.register('/sw.js').catch(()=>{$('how').textContent='App installation is unavailable. You can continue listening here.'});
window.addEventListener('beforeinstallprompt',e=>{
 e.preventDefault();$('prompt').hidden=false;
 $('prompt').onclick=async()=>{$('prompt').hidden=true;await e.prompt()};
});
window.addEventListener('appinstalled',()=>{$('install').hidden=true});
