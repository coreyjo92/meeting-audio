(()=>{
 const el=id=>document.getElementById(id),box=el('captions'),list=el('ccLines'),language=el('ccLang');
 let size=24,follow=true,timer,request,last='',running=false,latest=null,generation=0;
 try{const p=JSON.parse(localStorage.getItem('meeting-cc')||'{}');
  if(['en','es','both'].includes(p.lang))language.value=p.lang;
  if(Number.isInteger(p.size)&&p.size>=18&&p.size<=48)size=p.size;
  box.classList.toggle('night',p.night===true);
 }catch{}
 function prefs(){
  const dark=box.classList.contains('night');
  document.documentElement.classList.toggle('night',dark);
  document.querySelector('meta[name="theme-color"]').content=dark?'#09181e':'#153e4b';
  for(const id of ['theme','ccDark']){
   el(id).textContent=dark?'Light':'Dark';
   el(id).setAttribute('aria-label',dark?'Switch to light mode':'Switch to dark mode');
   el(id).removeAttribute('aria-pressed');
  }
  list.style.fontSize=size+'px';
  el('ccLess').disabled=size<=18;el('ccMore').disabled=size>=48;

  el('ccFollow').setAttribute('aria-pressed',follow);
  el('ccNote').textContent=language.value==='es'?'La traducción automática puede contener errores. El audio es opcional.':'Automatic captions may contain errors. Audio is optional.';
  if(follow)list.scrollTop=list.scrollHeight;
  try{localStorage.setItem('meeting-cc',JSON.stringify({lang:language.value,size,night:box.classList.contains('night')}))}catch{}
 }
 function big(on){
  box.classList.toggle('big',on);el('ccView').textContent=on?'Shrink':'Expand';el('ccView').setAttribute('aria-pressed',on);prefs();
 }
 function reduceMotion(){
  return typeof matchMedia==='function'&&matchMedia('(prefers-reduced-motion: reduce)').matches;
 }
 function toBottom(smooth){
  if(!follow)return;
  if(smooth&&list.scrollTo&&!reduceMotion())list.scrollTo({top:list.scrollHeight,behavior:'smooth'});
  else list.scrollTop=list.scrollHeight;
 }
 // Retain the text node and its unchanged prefix during a correction.
 function replaceTail(span,text){
  const old=span.textContent||'';
  if(old===text)return;
  const node=span.firstChild;
  if(!node||node.nodeType!==3){span.textContent=text;return}
  let i=0;
  while(i<old.length&&old[i]===text[i])i++;
  node.replaceData(i,old.length-i,text.slice(i));
 }
 function paint(span,text,draft){
  if(draft&&span.targetText===text)return;
  span.targetText=text;
  clearTimeout(span.wordTimer);
  const old=span.textContent||'';
  // Only pace newly appended words. Corrections and final results win immediately.
  if(!draft||!follow||reduceMotion()||(old&&!text.startsWith(old+' '))){
   replaceTail(span,text);return;
  }
  const words=text.slice(old.length).match(/\s*\S+/g)||[];
  if(words.length<2||words.length>5){replaceTail(span,text);return}
  let i=0,seen=old;
  function draw(){
   seen+=words[i++];replaceTail(span,seen);
   if(i>1)toBottom(true);
   if(i<words.length)span.wordTimer=setTimeout(()=>{
    if(span.isConnected&&span.targetText===text)draw();
   },Math.min(85,Math.floor(210/(words.length-1))));
  }
  draw();
 }
 function show(data){
  const lang=language.value,es=lang==='es',rows=data.lines;
  const msg={
   off:['Captions are off or the meeting has not started.','Los subtítulos están desactivados o la reunión no ha comenzado.'],
   loading:['Starting captions…','Iniciando subtítulos…'],
   error:['Captions unavailable. Retrying…','Subtítulos no disponibles. Reintentando…'],
   offline:['Check Wi-Fi. Reconnecting…','Compruebe la red Wi-Fi. Reconectando…'],
   ready:lang!=='en'&&!data.spanish?['Spanish is off. Showing English.','Traducción desactivada. Se muestra el inglés.']:rows.length?['Live captions','Traducción en vivo']:['Waiting for speech…','Esperando la voz…']
  }[data.status];
  const text=msg[es?1:0];if(last!==text){el('ccState').textContent=text;last=text}
  const ids=new Set(rows.map(r=>String(r.id)));
  const existing=[...list.children];
  const anchor=existing.find(p=>ids.has(p.dataset.id));
  const offset=anchor?.offsetTop;
  const before=list.scrollTop;
  let added=false;
  for(const p of existing)if(!ids.has(p.dataset.id))p.remove();
  let position=0;
  for(const row of rows){
   const id=String(row.id);
   if(es&&data.spanish&&row.pending&&!row.es)continue;
   let p=[...list.children].find(p=>p.dataset.id===id);
   const fresh=!p;
   if(fresh){p=document.createElement('p');p.dataset.id=id}
   p.dataset.draft=(row.draft||(lang!=='en'&&row.pending))?'yes':'no';
   p.setAttribute('aria-busy',p.dataset.draft==='yes'?'true':'false');
   function line(code,value){
    let span=[...p.children].find(s=>s.lang===code);
    if(span&&span.textContent===value&&span.targetText===value)return;
    if(!span){span=document.createElement('span');span.lang=code;p.append(span)}
    paint(span,value,!!row.draft&&code==='en');
    added=true;
   }
   if(!es||!data.spanish)line('en',row.en);
   if(lang!=='en'&&data.spanish&&(!row.pending||row.es))line('es',row.es||'[Traducción no disponible]');
   if(fresh){
    const next=list.children[position];
    if(next)list.insertBefore(p,next);else list.append(p);
   }
   position++;
  }
  if(anchor&&offset!==anchor.offsetTop)list.scrollTop=Math.max(0,before+anchor.offsetTop-offset);
  if(added)toBottom(!!anchor);
 }
 async function poll(){
  clearTimeout(timer);
  if(box.hidden||document.hidden||running)return;
  running=true;
  const turn=generation,ctrl=request=new AbortController(),limit=setTimeout(()=>ctrl.abort(),5000);
  let delay=500;
  try{
   const rev=latest?.revision;
   const r=await fetch('/captions.json'+(Number.isInteger(rev)?'?since='+rev:''),{cache:'no-store',signal:ctrl.signal});
   if(!r.ok)throw Error();
   const data=await r.json();
   if(turn===generation&&!box.hidden&&!document.hidden){
    if(data.status==='off'){
     el('cc').hidden=true;
     el('cc').syncAvailability();
     return;
    }
    latest=data;show(data);
    delay=Number.isInteger(data.revision)?35:350;
   }
  }catch{
   if(turn===generation&&!box.hidden&&!document.hidden){
    latest=null;show({status:'offline',lines:[]});
   }
  }finally{
   clearTimeout(limit);running=false;
   if(!box.hidden&&!document.hidden)timer=setTimeout(poll,turn===generation?delay:0);
  }
 }
 function clearFeed(){
  generation++;request?.abort();clearTimeout(timer);latest=null;list.replaceChildren();
  last='';el('ccState').textContent='';
 }
 function toggle(on){
  if(on&&el('cc').hidden)return;
  box.hidden=!on;el('cc').setAttribute('aria-expanded',on);
  if(on){prefs();poll()}else{big(false);clearFeed();if(!el('cc').hidden)el('cc').focus()}
 }
 el('cc').onclick=()=>toggle(box.hidden);el('ccClose').onclick=()=>toggle(false);
 el('ccView').onclick=()=>big(!box.classList.contains('big'));
 prefs();
 el('theme').onclick=el('ccDark').onclick=()=>{box.classList.toggle('night');prefs()};
 el('ccLess').onclick=()=>{size=Math.max(18,size-3);prefs()};
 el('ccMore').onclick=()=>{size=Math.min(48,size+3);prefs()};
 el('ccFollow').onclick=()=>{follow=!follow;prefs()};
 language.onchange=()=>{prefs();list.replaceChildren();if(latest)show(latest);else poll()};
 document.addEventListener('visibilitychange',()=>{if(document.hidden)clearFeed();else poll()});
 document.addEventListener('keydown',e=>{if(e.key==='Escape'&&!box.hidden)toggle(false)});
 let preview=location.hash==='#captions';
 el('cc').syncAvailability=()=>{
  if(el('cc').hidden){
   if(!box.hidden)toggle(false);
  }else if(preview){
   preview=false;toggle(true);
  }
 };
 el('cc').syncAvailability();
})();
