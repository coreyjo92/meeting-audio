const name='kingdom-hall-audio-v0.3.11';
const shell=['/','/player.js','/captions.js','/style.css','/app.webmanifest','/icon-192.png','/icon-512.png','/apple-touch-icon.png'];
self.addEventListener('install',e=>e.waitUntil(caches.open(name).then(c=>c.addAll(shell)).then(()=>self.skipWaiting())));
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith('kingdom-hall-audio-')&&k!==name).map(k=>caches.delete(k)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',e=>{
 const u=new URL(e.request.url);
 if(e.request.method!=='GET'||u.origin!==location.origin||!shell.includes(u.pathname))return;
 e.respondWith(fetch(e.request).then(r=>r.ok?r:Promise.reject()).catch(()=>caches.match(u.pathname)));
});
