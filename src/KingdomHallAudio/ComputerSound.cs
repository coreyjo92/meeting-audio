// Windows WASAPI render loopback for an explicit, temporary PC audio test.
// Uses shared mode on the default multimedia output. Audio stays in memory.
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

namespace KingdomHallAudio {
  [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
  internal class DeviceEnumerator {}
  [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  internal interface IDevices {
    [PreserveSig] int EnumAudioEndpoints(int flow, uint mask, out IntPtr endpoints);
    [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IDevice endpoint);
  }
  [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  internal interface IDevice {
    [PreserveSig] int Activate(ref Guid iid, uint context, IntPtr parameters, [MarshalAs(UnmanagedType.IUnknown)] out object instance);
  }
  [ComImport, Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  internal interface IClient {
    [PreserveSig] int Initialize(int mode, uint flags, long duration, long period, IntPtr format, IntPtr session);
    [PreserveSig] int GetBufferSize(out uint frames);
    [PreserveSig] int GetStreamLatency(out long delay);
    [PreserveSig] int GetCurrentPadding(out uint frames);
    [PreserveSig] int IsFormatSupported(int mode, IntPtr format, out IntPtr closest);
    [PreserveSig] int GetMixFormat(out IntPtr format);
    [PreserveSig] int GetDevicePeriod(out long normal, out long minimum);
    [PreserveSig] int Start();
    [PreserveSig] int Stop();
    [PreserveSig] int Reset();
    [PreserveSig] int SetEventHandle(IntPtr handle);
    [PreserveSig] int GetService(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object instance);
  }
  [ComImport, Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  internal interface ICapture {
    [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags, IntPtr device, IntPtr clock);
    [PreserveSig] int ReleaseBuffer(uint frames);
    [PreserveSig] int GetNextPacketSize(out uint frames);
  }
  public sealed class ComputerSound {
    private readonly ManualResetEvent ready = new ManualResetEvent(false);
    private volatile bool cancelled;
    private string error;
    private Process process;
    private Thread thread;
    private readonly string exe, log;
    private bool fast;
    private ComputerSound(string path, string logfile) { exe = path; log = logfile; }
    private static void Check(int result) { if(result < 0) Marshal.ThrowExceptionForHR(result); }
    private static void Release(object obj) { if(obj != null && Marshal.IsComObject(obj)) Marshal.ReleaseComObject(obj); }
    public Process Encoder { get { return process; } }
    public static ComputerSound Begin(string exe, string log, bool fast) {
      ComputerSound item = new ComputerSound(exe,log);
      item.fast = fast;
      item.thread = new Thread(item.Pump);
      item.thread.IsBackground = true;
      item.thread.SetApartmentState(ApartmentState.STA);
      item.thread.Start();
      if(!item.ready.WaitOne(7000)) { item.End(); throw new TimeoutException("Windows audio output did not respond."); }
      if(item.error != null) { item.End(); throw new Exception(item.error); }
      return item;
    }
    public void End() {
      cancelled = true;
      try { if(process != null && !process.HasExited) process.Kill(); } catch {}
      if(thread.Join(1800)) ready.Dispose();
    }
    private void Log(string message) {
      try { File.AppendAllText(log,message + Environment.NewLine); } catch {}
    }
    private void Pump() {
      IDevices devices = null; IDevice device = null; IClient audio = null; ICapture capture = null;
      IntPtr fmt = IntPtr.Zero;
      try {
        File.WriteAllText(log,"Temporary Windows output test" + Environment.NewLine);
        devices = (IDevices)new DeviceEnumerator();
        Check(devices.GetDefaultAudioEndpoint(0,1,out device));
        Guid id = typeof(IClient).GUID; object active;
        Check(device.Activate(ref id,23,IntPtr.Zero,out active)); audio=(IClient)active;
        Check(audio.GetMixFormat(out fmt));
        int tag=(ushort)Marshal.ReadInt16(fmt,0), channels=Marshal.ReadInt16(fmt,2), rate=Marshal.ReadInt32(fmt,4);
        int frameBytes=Marshal.ReadInt16(fmt,12), bits=Marshal.ReadInt16(fmt,14);
        if(tag==65534 && Marshal.ReadInt16(fmt,16)>=22) tag=Marshal.ReadInt32(fmt,24);
        string raw = tag==3 && bits==32 ? "f32le" : tag==1 && (bits==16 || bits==24 || bits==32) ? "s"+bits+"le" : null;
        if(raw==null || channels<1 || channels>8 || frameBytes!=channels*(bits/8) || rate<8000 || rate>384000)
          throw new Exception("Unsupported PC sound format. Try stereo 48 kHz output or use Audio file.");
        Check(audio.Initialize(0,0x00020000,1000000,0,fmt,IntPtr.Zero));
        id=typeof(ICapture).GUID;
        Check(audio.GetService(ref id,out active)); capture=(ICapture)active;
        if(cancelled) return;
        string encode=fast ? "-application lowdelay -frame_duration 10 -flush_packets 1 -muxdelay 0" : "-frame_duration 20";
        var info=new ProcessStartInfo(exe,"-hide_banner -nostdin -loglevel warning -f "+raw+" -ar "+rate+" -ac "+channels+
          " -probesize 8192 -analyzeduration 0 -i pipe:0 -vn -ac 1 -ar 48000 -c:a libopus -b:a 64k "+encode+" -f rtsp -rtsp_transport tcp rtsp://127.0.0.1:8554/congregation");
        info.UseShellExecute=false; info.CreateNoWindow=true; info.RedirectStandardInput=true; info.RedirectStandardError=true;
        process = new Process(); process.StartInfo=info;
        process.ErrorDataReceived += delegate(object sender, DataReceivedEventArgs line) { if(line.Data!=null) Log(line.Data); };
        process.Start(); process.BeginErrorReadLine();
        Stream pipe=process.StandardInput.BaseStream;
        Check(audio.Start());
        Stopwatch timer=Stopwatch.StartNew();
        byte[] buffer=new byte[rate*frameBytes];
        byte[] silence=new byte[Math.Max(1,rate/100)*frameBytes];
        long sent=0;
        ready.Set();
        while(!cancelled && !process.HasExited) {
          uint count; Check(capture.GetNextPacketSize(out count));
          while(count>0 && !cancelled) {
            IntPtr data; uint frames, flags;
            Check(capture.GetBuffer(out data,out frames,out flags,IntPtr.Zero,IntPtr.Zero));
            if(frames==0) break;
            int length=checked((int)frames*frameBytes);
            try {
              if((flags&2)!=0 || data==IntPtr.Zero) Array.Clear(buffer,0,length);
              else Marshal.Copy(data,buffer,0,length);
            } finally { Check(capture.ReleaseBuffer(frames)); }
            pipe.Write(buffer,0,length);sent+=frames;
            Check(capture.GetNextPacketSize(out count));
          }
          // Some output drivers produce no packets when nothing is playing.
          long expected=timer.ElapsedMilliseconds*rate/1000;
          if(expected-sent>rate) sent=expected-rate/20;
          while(!cancelled && expected-sent>rate/25) {
            pipe.Write(silence,0,silence.Length);sent+=silence.Length/frameBytes;
          }
          Thread.Sleep(fast ? 2 : 5);
        }
      } catch(Exception ex) {
        if(!cancelled) { error="PC sound test failed. "+ex.Message; Log(error); }
      } finally {
        ready.Set();
        if(audio!=null) try { audio.Stop(); } catch {}
        try { if(process!=null && !process.HasExited) process.Kill(); } catch {}
        if(fmt!=IntPtr.Zero) Marshal.FreeCoTaskMem(fmt);
        Release(capture); Release(audio); Release(device); Release(devices);
      }
    }
  }
  [ComImport, Guid("72A22D78-CDE4-431D-B8CC-843A71199B6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  public interface IActivation {
    [PreserveSig] int GetActivateResult(out int hr,[MarshalAs(UnmanagedType.IUnknown)] out object result);
  }
  [ComVisible(true),Guid("41D949AB-9862-444A-80F6-C261334DA5EB"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  public interface ICompletion {
    [PreserveSig] int ActivateCompleted(IActivation op);
  }
  [ComVisible(true),Guid("94EA2B94-E9CC-49E0-C0FF-EE64CA8F5B90"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  public interface IAgile {}
  [ComVisible(true),ClassInterface(ClassInterfaceType.None)]
  public sealed class ZoomFeed : ICompletion, IAgile {
    [StructLayout(LayoutKind.Sequential)]
    struct Blob { public long tag; public int size; public IntPtr ptr; }
    [DllImport("Mmdevapi.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    static extern int ActivateAudioInterfaceAsync(string path,ref Guid iid,ref Blob param,ICompletion cb,out IActivation op);
    readonly ManualResetEvent activated=new ManualResetEvent(false), ready=new ManualResetEvent(false);
    volatile bool done;
    volatile int volume;
    volatile string problem;
    object instance;
    Thread worker;
    Process target;
    public Process Encoder {get; private set;}
    public string Problem {get{return problem;}}
    public int Volume {set{volume=Math.Max(0,Math.Min(150,value));}}
    static void Check(int hr){if(hr<0) Marshal.ThrowExceptionForHR(hr);}
    static void Release(object o){if(o!=null && Marshal.IsComObject(o)) Marshal.ReleaseComObject(o);}
    public int ActivateCompleted(IActivation op){
      try { int hr; Check(op.GetActivateResult(out hr,out instance)); Check(hr); }
      catch(Exception e){problem=e.Message;}
      finally {activated.Set();}
      return 0;
    }
    public static ZoomFeed Begin(int pid,int gain,string exe,string args,string log){
      ZoomFeed z=new ZoomFeed();
      z.target=Process.GetProcessById(pid);
      if(!String.Equals(z.target.ProcessName,"Zoom",StringComparison.OrdinalIgnoreCase) ||
         z.target.SessionId!=Process.GetCurrentProcess().SessionId || z.target.HasExited)
        throw new Exception("Open the Zoom desktop app first.");
      z.Volume=gain;
      z.worker=new Thread(z.Capture);
      z.worker.IsBackground=true;
      z.worker.SetApartmentState(ApartmentState.MTA);
      z.worker.Start();
      try {
        if(!z.ready.WaitOne(6500) || z.problem!=null || z.target.HasExited)
          throw new Exception("Unable to capture Zoom. Check the Zoom desktop app and Windows version, or uncheck Include Zoom audio. "+z.problem);
        File.WriteAllText(log,"Mixer with Zoom"+Environment.NewLine);
        ProcessStartInfo info=new ProcessStartInfo(exe,args);
        info.UseShellExecute=false; info.CreateNoWindow=true; info.RedirectStandardInput=true; info.RedirectStandardError=true;
        z.Encoder=new Process(); z.Encoder.StartInfo=info;
        z.Encoder.ErrorDataReceived+=delegate(object sender,DataReceivedEventArgs line){
          if(line.Data!=null) try{File.AppendAllText(log,line.Data+Environment.NewLine);}catch{}
        };
        z.Encoder.Start();z.Encoder.BeginErrorReadLine();
        Thread writer=new Thread(z.Write);writer.IsBackground=true;writer.Start();
        return z;
      } catch { z.End(); throw; }
    }
    public void End(){
      done=true;
      try{if(Encoder!=null && !Encoder.HasExited) Encoder.Kill();}catch{}
      worker.Join(800);
    }
    // Bounded mono FIFO. Drop stale samples if the encoder stalls.
    readonly short[] queue=new short[4800];
    int head,count;
    bool primed;
    void Capture(){
      IActivation op=null; IClient client=null; ICapture input=null;
      IntPtr parameters=IntPtr.Zero,fmt=IntPtr.Zero;
      try {
        parameters=Marshal.AllocCoTaskMem(12);
        Marshal.Copy(new int[]{1,target.Id,0},0,parameters,3);
        Blob blob=new Blob{tag=65,size=12,ptr=parameters};
        Guid iid=typeof(IClient).GUID;
        Check(ActivateAudioInterfaceAsync(@"VAD\Process_Loopback",ref iid,ref blob,this,out op));
        if(!activated.WaitOne(5000)) throw new TimeoutException("Activation timed out.");
        if(problem!=null || done) return;
        client=(IClient)instance;
        fmt=Marshal.AllocCoTaskMem(18);
        Marshal.Copy(new byte[]{1,0,2,0,128,187,0,0,0,238,2,0,4,0,16,0,0,0},0,fmt,18);
        Check(client.Initialize(0,0x80020000,1000000,0,fmt,IntPtr.Zero));
        iid=typeof(ICapture).GUID; object service;
        Check(client.GetService(ref iid,out service)); input=(ICapture)service;
        Check(client.Start());
        short[] stereo=new short[96000];
        uint n;
        Check(input.GetNextPacketSize(out n));
        ready.Set();
        while(!done){
          if(target.HasExited) throw new Exception("Zoom closed.");
          Check(input.GetNextPacketSize(out n));
          if(n==0){Thread.Sleep(4);continue;}
          IntPtr data;uint frames,flags;
          Check(input.GetBuffer(out data,out frames,out flags,IntPtr.Zero,IntPtr.Zero));
          if(frames==0){Thread.Sleep(2);continue;}
          bool silent=(flags&2)!=0 || data==IntPtr.Zero;
          try{if(!silent) Marshal.Copy(data,stereo,0,checked((int)frames*2));}
          finally{Check(input.ReleaseBuffer(frames));}
          lock(queue){
            for(int i=0;i<frames;i++){
              if(count==queue.Length){head=(head+1)%queue.Length;count--;}
              queue[(head+count++)%queue.Length]=silent?(short)0:(short)((stereo[2*i]+stereo[2*i+1])/2);
            }
          }
        }
      } catch(Exception e){if(!done)problem=e.Message;}
      finally{
        ready.Set();
        if(client!=null)try{client.Stop();}catch{}
        Release(input);Release(instance);Release(op);
        if(fmt!=IntPtr.Zero)Marshal.FreeCoTaskMem(fmt);
        if(parameters!=IntPtr.Zero)Marshal.FreeCoTaskMem(parameters);
        target.Dispose();
      }
    }
    // Maintain a continuous 48 kHz input even during silence or if Zoom exits.
    void Write(){
      try{
        Stream pipe=Encoder.StandardInput.BaseStream;
        Stopwatch clock=Stopwatch.StartNew();long next=0;
        byte[] bytes=new byte[960];short[] chunk=new short[480];
        while(!done){
          long wait=next-clock.ElapsedMilliseconds;
          if(wait>0){Thread.Sleep((int)wait);continue;}
          if(wait < -100) next=clock.ElapsedMilliseconds;
          next+=10;
          int gain=volume;
          lock(queue){
            // Absorb Windows timer jitter before consuming each new burst.
            if(count>=1440) primed=true;
            if(count<480) primed=false;
            for(int i=0;i<480;i++){
              int sample=0;
              if(primed && problem==null){sample=queue[head];head=(head+1)%queue.Length;count--;}
              chunk[i]=(short)Math.Min(32767,Math.Max(-32768,sample*gain/100));
            }
          }
          Buffer.BlockCopy(chunk,0,bytes,0,960);
          pipe.Write(bytes,0,960);
        }
      }catch(Exception e){if(!done){problem=e.Message;try{Encoder.StandardInput.Close();}catch{}}}
    }
  }
}
