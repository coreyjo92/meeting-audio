typedef unsigned short W;
typedef unsigned int D;
typedef void *H;
typedef int B;
typedef struct { D cb; W *reserved,*desktop,*title; D x,y,xsz,ysz,xc,yc,fill,flags; unsigned short show,n; void *data; H in,out,err; } Startup;
typedef struct { H process,thread; D pid,tid; } Process;
_Static_assert(sizeof(Startup)==104 && sizeof(Process)==24,"x64");
extern int (*MessageBoxW)(H,const W*,const W*,D);
extern D (*GetEnvironmentVariableW)(const W*,W*,D), (*GetSystemDirectoryW)(W*,D), (*GetCurrentProcessId)(void), (*GetLastError)(void);
extern B (*CreateDirectoryW)(const W*,void*),(*DeleteFileW)(const W*),(*RemoveDirectoryW)(const W*),(*CloseHandle)(H);
extern H (*CreateFileW)(const W*,D,D,void*,D,D,H);
extern B (*WriteFile)(H,const void*,D,D*,void*),(*CreateProcessW)(const W*,W*,void*,void*,B,D,void*,const W*,Startup*,Process*),(*GetExitCodeProcess)(H,D*);
extern D (*WaitForSingleObject)(H,D);
extern void (*ExitProcess)(D);
static W base[512],sys[512],cmd[1600],app[512];
#ifndef LAUNCHER
static W stage[512],path[512],sub[512];
#endif
static Startup si;
static Process proc;
static W* add(W *dst,const W *src){while(*src)*dst++=*src++;*dst=0;return dst;}
#ifndef LAUNCHER
static int msg(const W *s,int flags){return MessageBoxW(0,s,L"Meeting Audio 0.3.20 | Setup",flags|0x10000);}
static B writeItem(const W* item,const unsigned char *data,D size){
 add(add(path,stage),item);
 H file=CreateFileW(path,0x40000000,0,0,1,0x80,0);
 if(file==(H)-1)return 0;
 D count=0;
 B ok=WriteFile(file,data,size,&count,0);
 CloseHandle(file);
 return ok && count==size;
}
static void eraseItem(const W *item){add(add(path,stage),item);DeleteFileW(path);}
#include "files.h"
#endif
static int execute(const W*dir,B installing){
 W *p=add(cmd,L"\"");
 p=add(p,sys);
 p=add(p,L"\" -NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File \"");
 p=add(p,dir);
 p=add(p,L"\\MeetingAudio.ps1\"");
#ifdef LAUNCHER
 if(installing)add(p,L" -AutoStart");
#else
 if(installing)add(p,L" -SetupOnly");
#endif
 si.cb=sizeof(si);
 if(!CreateProcessW(sys,cmd,0,0,0,0x08000000,0,dir,&si,&proc))return 1;
 CloseHandle(proc.thread);
 D status=0;
#ifndef LAUNCHER
 if(installing && (WaitForSingleObject(proc.process,0xffffffff)!=0 || !GetExitCodeProcess(proc.process,&status)))status=1;
#endif
 CloseHandle(proc.process);
 return (int)status;
}
static int setup(void){
 D n=GetEnvironmentVariableW(L"LOCALAPPDATA",base,500);
 if(!n || n>180)return 1;
 D len=GetSystemDirectoryW(sys,400);
 if(!len||len>=400)return 1;
 add(sys+len,L"\\WindowsPowerShell\\v1.0\\powershell.exe");
 add(base+n,L"\\MeetingAudio");
 add(add(app,base),L"\\App");
#ifdef LAUNCHER
 extern W* (*GetCommandLineW)(void);
 const W *args=GetCommandLineW();
 B quoted=0;
 while(*args){
   if(*args=='"')quoted=!quoted;
   if(!quoted && (*args==' '||*args==9))break;
   args++;
 }
 while(*args==' '||*args==9)args++;
 if(!*args)return execute(app,0);
 const W *flag=L"-AutoStart";
 while(*flag && *flag==*args){flag++;args++;}
 if(*flag || *args)return 1;
 return execute(app,1);
#else
 if(msg(L"Install or update Meeting Audio for this Windows account?\n\nSetup installs the broadcast controls, phone player, caption support, a Start menu shortcut and an entry in Windows Installed apps.\n\nThe setup wizard downloads missing audio tools separately. On the first wizard screen, you can also choose to download closed captions (CC) and translation models.\n\nClose Meeting Audio before continuing. Existing settings and certificates will be kept.",0x41)!=1)return 2;
 if(!CreateDirectoryW(base,0)&&GetLastError()!=183)return 1;
 W *p=add(add(stage,base),L"\\Setup-");
 D id=GetCurrentProcessId();
 for(int i=0;i<8;i++){*p++=L"0123456789abcdef"[id&15];id>>=4;}*p=0;
 if(!CreateDirectoryW(stage,0))return 1;
 add(add(sub,stage),L"\\player");
 int result=1;
 if(CreateDirectoryW(sub,0)){
   if(unpack())result=execute(stage,1);
   clean();
   RemoveDirectoryW(sub);
 }
 RemoveDirectoryW(stage);
 if(result==0 && execute(app,0)!=0)return 3;
 return result;
#endif
}
void entry(void){
 int result=setup();
#ifdef LAUNCHER
 if(result)MessageBoxW(0,L"Could not start Meeting Audio. Run setup to repair the application.",L"Meeting Audio",0x10);
#else
 if(result==3)msg(L"Installation finished. Open Meeting Audio from the Start menu.",0x40);
 else if(result!=0 && result!=2)msg(L"Setup could not finish. Check that Windows PowerShell is available and your account can write to Local AppData. Close the old panel and try again.",0x10);
#endif
 ExitProcess(result);
}
