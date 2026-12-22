import sys,re,subprocess,struct,io
from pathlib import Path
from PIL import Image
root=Path('../src/MeetingAudio')
launcher='--launcher' in sys.argv
if not launcher:
 subprocess.run([sys.executable,'build.py','--launcher'],check=True)
items=[] if launcher else re.findall("'([^']+)'",(root/'MeetingAudio.ps1').read_text().split('$programFiles=@(')[1].split(')')[0])
if not launcher: assert {i.replace('\\','/') for i in items}=={str(f.relative_to(root)) for f in root.rglob('*') if f.is_file()}
names=[];asm=['.section .rdata,"a"']; hdr='';unpack='static int unpack(void){\n';clean='static void clean(void){\n'
for i,f in enumerate(items):
 p=root/f.replace('\\','/')
 name='L"'+('\\'+f).replace('\\','\\\\')+'"'
 asm+=['.globl file%d'%i,'file%d: .incbin "%s"'%(i,p)]
 hdr+=f'extern const unsigned char file{i}[];\n'
 unpack+=f' if(!writeItem({name},file{i},{p.stat().st_size}))return 0;\n'
 clean+=f' eraseItem({name});\n'
Path('files.h').write_text(hdr+unpack+' return 1;}\n'+clean+'}\n')
imports={'KERNEL32.dll':'GetEnvironmentVariableW GetSystemDirectoryW GetCurrentProcessId GetLastError CreateDirectoryW DeleteFileW RemoveDirectoryW CloseHandle CreateFileW WriteFile CreateProcessW GetExitCodeProcess WaitForSingleObject ExitProcess'.split(),'USER32.dll':['MessageBoxW']}
if launcher: imports['KERNEL32.dll'].append('GetCommandLineW')
pack=lambda fmt,*data:struct.pack('<'+fmt,*data)
w=lambda s:(s+'\0').encode('utf-16le')
pad=lambda b:b+b'\0'*(-len(b)%4)
def block(key,val=b'',children=b'',typ=1):
 b=pad(pack('HHH',0,len(val)//(2 if typ else 1),typ)+w(key))+val
 if children:b=pad(b)+children
 return pack('H',len(b))+b[2:]
strings=dict(FileDescription='Meeting Audio Setup',FileVersion='0.3.20.0',ProductName='Meeting Audio',ProductVersion='0.3.20',OriginalFilename='Meeting-Audio-Setup-0.3.20.exe')
if launcher: strings.update(FileDescription='Meeting Audio',OriginalFilename='MeetingAudio.exe')
st=block('StringFileInfo',children=block('040904B0',children=b''.join(pad(block(k,w(v))) for k,v in strings.items())))
var=block('VarFileInfo',children=block('Translation',pack('HH',1033,1200),typ=0))
version=block('VS_VERSION_INFO',pack('13I',0xfeef04bd,65536,3,1310720,3,1310720,63,0,0x40004,1,0,0,0),pad(st)+var,0)
manifest=b'''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
<assemblyIdentity type="win32" name="MeetingAudio.Setup" version="0.3.20.0" processorArchitecture="amd64"/>
<trustInfo xmlns="urn:schemas-microsoft-com:asm.v3"><security><requestedPrivileges><requestedExecutionLevel level="asInvoker" uiAccess="false"/></requestedPrivileges></security></trustInfo>
</assembly>'''
if launcher: manifest=manifest.replace(b'MeetingAudio.Setup',b'MeetingAudio.Launcher')
icons={}
group=pack('HHH',0,1,5)
for i,sz in enumerate([16,32,48,64,256],1):
 buf=io.BytesIO();Image.open(root/'player/icon-512.png').convert('RGBA').resize((sz,sz),Image.Resampling.LANCZOS).save(buf,'PNG')
 icons[i]=buf.getvalue()
 group+=pack('BBBBHHIH',sz%256,sz%256,0,0,1,32,len(icons[i]),i)
resources={3:icons,14:{1:group},16:{1:version},24:{1:manifest}}
rs=bytearray()
leaves=[]
def tree(d):
 pos=len(rs)
 rs.extend(pack('IIHHHH',0,0,0,0,0,len(d))+bytes(8*len(d)))
 for i,(k,v) in enumerate(d.items()):
  offset=len(rs)
  if isinstance(v,dict):
   tree(v);offset|=0x80000000
  else:
   leaves.append((offset,v))
   rs.extend(bytes(16))
  struct.pack_into('<II',rs,pos+16+8*i,k,offset)
tree({k:{i:{1033:v} for i,v in vs.items()} for k,vs in resources.items()})
offsets=[]
for offset,v in leaves:
 offsets.append((offset,len(rs)))
 struct.pack_into('<IIII',rs,offset,len(rs),len(v),0,0)
 rs.extend(pad(v))
Path('res.bin').write_bytes(rs)
asm+=['.section .rsrc,"a"','.incbin "res.bin"']
run=lambda *a:subprocess.run(a,check=True)
run('gcc','-Os','-fpie','-fvisibility=hidden','-fno-ident','-ffreestanding','-fno-stack-protector','-fno-asynchronous-unwind-tables','-mabi=ms','-mno-red-zone','-fshort-wchar','-Wall','-Werror','-S','-DLAUNCHER' if launcher else '-DINSTALLER','setup.c')
s=Path('setup.s').read_text()
s=re.sub(r'\.section\s+\.rodata[^\n]*','.section .rdata,"a"',s)
Path('main.s').write_text(s)
run('as','main.s','-o','main.o')
out=str(root/'MeetingAudio.exe') if launcher else '../Meeting-Audio-Setup-0.3.20.exe'
def link(rva):
 a=asm.copy()
 ofs=64
 size=sum((len(v)+1)*8 for v in imports.values())
 info=ofs+2*size
 for i,(dll,funcs) in enumerate(imports.items()):
  a+=['.section .idata$2,"aw"',f'.long {rva+ofs},0,0,{rva+info},{rva+ofs+size}', '.section .idata$6,"aw"',f'.asciz "{dll}"','.balign 2']
  info+=(len(dll)+2)&~1
  for f in funcs:
   a+=['.section .idata$4,"aw"',f'.quad {rva+info}', '.section .idata$5,"aw"',f'.globl {f}',f'{f}: .quad {rva+info}', '.section .idata$6,"aw"', '.short 0',f'.asciz "{f}"','.balign 2']
   info+=2+((len(f)+2)&~1)
  a+=['.section .idata$4,"aw"','.quad 0','.section .idata$5,"aw"','.quad 0']
  ofs+=(len(funcs)+1)*8
 Path('assets.s').write_text('\n'.join(a)+'\n')
 run('as','assets.s','-o','assets.o')
 run('ld','-mi386pep','--subsystem','windows','--dynamicbase','--nxcompat','--no-insert-timestamp','-e','entry','-s','-o',out,'main.o','assets.o')
 h=subprocess.check_output(['objdump','-h',out]).decode()
 rsbase=int(re.search(r'\.rsrc\s+\w+\s+(\w+)',h)[1],16)-0x140000000
 for off,pos in offsets:struct.pack_into('<I',rs,off,rsbase+pos)
 Path('res.bin').write_bytes(rs)
 return int(re.search(r'\.idata\s+\w+\s+(\w+)',h)[1],16)-0x140000000
r=link(0)
assert link(r)==r
if launcher:
 Path('launcher.o').write_bytes(Path('main.o').read_bytes())
 sys.exit(0)
for f in root.rglob('*'):
 if f.is_file():assert f.read_bytes() in Path(out).read_bytes()
print('Verified embedded files:',len(items))
