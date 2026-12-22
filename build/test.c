#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <assert.h>
#define ABI __attribute__((ms_abi))
typedef unsigned short W;
typedef unsigned int D;
typedef void *H;
static int mode,created,removed,launched;
static char buf[1800];
static char* str(const W*s){int n=0;while(*s){assert(n<1799);buf[n++]=*s++;}buf[n]=0;return buf;}
static int ABI msg(H h,const W*s,const W*t,D flags){return mode==1?2:1;}
static D ABI env(const W*k,W*d,D n){W a[]=L"C:\\Users\\Example Name\\AppData\\Local";memcpy(d,a,sizeof a);return sizeof(a)/2-1;}
static D ABI systemdir(W*d,D n){W a[]=L"C:\\Windows\\System32";memcpy(d,a,sizeof a);return sizeof(a)/2-1;}
static D ABI pid(void){return 42;}
static int ABI ok(void){return 1;}
static int ABI erase(W*s){removed++;return 1;}
static H ABI create(W*s,D x,D y,H a,D how,D z,H b){
 assert(how==1 && strstr(str(s),"\\Setup-a2000000\\"));
 created++;return (H)1;
}
static int ABI writefile(H f,const void*data,D len,D*count,H overlap){
 char path[512];sprintf(path,"../src/MeetingAudio/%s",strstr(buf,"Setup-a2000000\\")+15);
 for(char *p=path;*p;p++)if(*p=='\\')*p='/';
 FILE *fp=fopen(path,"rb");assert(fp);
 char *b=malloc(len);assert(fread(b,1,len,fp)==len && !memcmp(b,data,len) && fgetc(fp)==EOF);free(b);fclose(fp);
 *count=len;return mode!=3;
}
static int ABI start(W*exe,W*cmd,H x,H y,int inherit,D flags,H env,W*cwd,D*si,H*proc){
 assert(*si==104 && flags==0x08000000 && !inherit);
 assert(!strcmp(str(exe),"C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"));
 if(mode>=5){
   assert(created==0 && !strstr(str(cmd),"-SetupOnly"));
   assert(strstr(buf,"MeetingAudio.ps1") && (strstr(buf,"-AutoStart")!=NULL)==(mode==6));
   launched++;return 1;
 }
 assert(created==31);
 if(!launched)assert(strstr(str(cmd),"\\Setup-a2000000\\MeetingAudio.ps1\" -SetupOnly"));
 else assert(strstr(str(cmd),"\\App\\MeetingAudio.ps1\"") && !strstr(buf,"-SetupOnly") && removed==31);
 launched++;return mode!=4;
}
static D ABI waitproc(H a,D d){return 0;}
static int ABI status(H h,D*code){*code=mode==2?2:0;return 1;}
static void ABI done(int code){
 int expected[]={0,2,2,1,1,0,0,1};
 int calls[]={2,0,1,0,1,1,1,0};
 assert(code==expected[mode] && launched==calls[mode]);
 printf("case %d passed, staged %d files, invoked %d processes (mock)\n",mode,created,launched);exit(0);
}
static W* ABI cmdline(void){
 if(mode==6)return L"\"C:\\Example Name\\MeetingAudio.exe\" -AutoStart";
 if(mode==7)return L"MeetingAudio.exe -Other";
 return L"\"C:\\Example Name\\MeetingAudio.exe\"";
}
void *GetCommandLineW=cmdline;
void *MessageBoxW=msg,*GetEnvironmentVariableW=env,*GetSystemDirectoryW=systemdir,*GetCurrentProcessId=pid,*GetLastError=pid,*CreateDirectoryW=ok,*DeleteFileW=erase,*RemoveDirectoryW=ok,*CloseHandle=ok,*CreateFileW=create,*WriteFile=writefile,*CreateProcessW=start,*WaitForSingleObject=waitproc,*GetExitCodeProcess=status,*ExitProcess=done;
extern void ABI entry(void);
int main(int argc,char**argv){mode=atoi(argv[1]);entry();}
