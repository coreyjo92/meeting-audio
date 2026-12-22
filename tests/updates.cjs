const {select,compare,download,fetchRelease}=require('../src/KingdomHallAudio/updates.cjs');
const assert=require('node:assert/strict'),fs=require('node:fs'),crypto=require('node:crypto'),path=require('node:path'),os=require('node:os');
const bytes=Buffer.from('MZrelease fixture');
function release(tag,beta=false){
 const name='Kingdom-Hall-Audio-Setup-'+tag+'.exe';
 return {tag_name:'v'+tag,draft:false,prerelease:beta,assets:[{name,state:'uploaded',size:bytes.length,digest:'sha256:'+crypto.createHash('sha256').update(bytes).digest('hex'),browser_download_url:'https://github.com/coreyjo92/kingdom-hall-audio/releases/download/v'+tag+'/'+name}]};
}
(async()=>{
 const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'update-'));
 try{
 const list=[release('9.1.0',true),release('8.9.0'),release('8.10.0'),{...release('10.0.0'),draft:true}];
 const item=select(list,false);
 assert.equal(item.version,'8.10.0');assert.equal(select(list,true).version,'9.1.0');
 assert.equal(select([release('0.3.9')],true),null);
 assert(compare('0.3.11','0.3.9')>0);
 const bad=release('9.2.0');bad.assets[0].browser_download_url='https://example.org/test';assert.throws(()=>select([bad],false));
 assert.equal((await fetchRelease(false,async()=>Response.json(list))).version,'8.10.0');
 await assert.rejects(fetchRelease(false,async()=>new Response(null,{status:404})),/not available/);
 await assert.rejects(download(item,tmp,async()=>Response.redirect('https://example.org/file')),/Unexpected/);
 await assert.rejects(download(item,tmp,async()=>new Response(Buffer.alloc(bytes.length))),/verification/);
 assert.equal(fs.readdirSync(tmp).length,0);
 const f=await download(item,tmp,async url=>url===item.url?Response.redirect('https://release-assets.githubusercontent.com/example'):new Response(bytes));
 assert.deepEqual(fs.readFileSync(f),bytes);
 console.log('Update selection, source, redirect and integrity tests passed.');
 }finally{fs.rmSync(tmp,{recursive:true,force:true})}
})();
