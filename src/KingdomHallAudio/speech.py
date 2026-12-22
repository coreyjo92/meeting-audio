"""Meeting Audio: setup downloads models, live mode reads 16 kHz mono PCM only."""
import sys, os, json, threading, queue
from pathlib import Path
data = Path(__file__).resolve().parent.parent / 'Speech'
# Inspect the actual CUDA driver before loading any optional inference libraries.
def detect_gpu(driver=None):
    import ctypes as ct
    if driver is None:
        if os.name!='nt': raise RuntimeError('Windows CUDA driver required')
        driver=ct.WinDLL('nvcuda.dll',winmode=0x800) # system32 only
    def call(fn,*args):
        rc=fn(*args)
        if rc: raise RuntimeError('CUDA driver query failed (%d)'%rc)
    call(driver.cuInit,0)
    version=ct.c_int()
    call(driver.cuDriverGetVersion,ct.byref(version))
    if version.value<12000: raise RuntimeError('NVIDIA driver does not support CUDA 12')
    count=ct.c_int()
    call(driver.cuDeviceGetCount,ct.byref(count))
    devices=[]
    for i in range(count.value):
        dev=ct.c_int()
        call(driver.cuDeviceGet,ct.byref(dev),i)
        name=ct.create_string_buffer(256)
        call(driver.cuDeviceGetName,name,len(name),dev)
        major,minor=ct.c_int(),ct.c_int()
        call(driver.cuDeviceGetAttribute,ct.byref(major),75,dev)
        call(driver.cuDeviceGetAttribute,ct.byref(minor),76,dev)
        cc=(major.value,minor.value)
        if cc<(6,0): continue
        devices.append(dict(index=i,name=name.value.decode('utf8','replace').strip(),
            capability='%d.%d'%cc,profile='compat' if cc<(7,5) else 'current',
            driver=version.value,rank=cc))
    if not devices: raise RuntimeError('No supported CUDA GPU found')
    return max(devices,key=lambda d:d['rank'])

if sys.argv[1]=='probe':
    try:
        print(json.dumps(detect_gpu(),ensure_ascii=True))
    except Exception as exc:
        print(json.dumps({'error':str(exc)},ensure_ascii=True))
    sys.exit(0)

setup = sys.argv[1] == 'install'
model = sys.argv[2]
catalog=json.loads(Path(__file__).with_name('speech-models.json').read_text(encoding='utf-8'))
spec=next(item for item in catalog if item['id']==model)
spanish = sys.argv[3] == 'es'
engine=sys.argv[6] if len(sys.argv)>6 else 'whisper'
if engine not in ('vosk','zipformer','whisper'): raise ValueError('Unknown draft engine')
threads=max(1,int(sys.argv[4]) - int(engine!='whisper'))
device='cuda' if len(sys.argv)>7 and sys.argv[7]=='cuda' else 'cpu'
dll_handles=[]
gpu_info=None
device_index=0
def precision():
    global gpu_info,device_index
    if device=='cpu': return 'int8'
    gpu_info=detect_gpu()
    device_index=gpu_info['index']
    bundle=data/('cuda12-'+gpu_info['profile']+'-v1')
    if not (bundle/'libraries.ok').is_file():
        raise RuntimeError('Run Install / check models for the detected GPU')
    sys.path.insert(0,str(bundle))
    if os.name=='nt':
        # Only extend this worker's search path. Keep the Windows driver unchanged.
        dirs=sorted({dll.parent for dll in (bundle/'nvidia').rglob('*.dll')})
        if not dirs: raise RuntimeError('Private CUDA DLLs missing')
        for d in dirs: dll_handles.append(os.add_dll_directory(str(d)))
        os.environ['PATH']=os.pathsep.join([str(d) for d in dirs]+[os.environ.get('PATH','')])
    import ctranslate2
    if ctranslate2.get_cuda_device_count()<=device_index: raise RuntimeError('No supported NVIDIA CUDA device')
    supported=ctranslate2.get_supported_compute_types('cuda',device_index)
    if gpu_info['capability'].startswith('6.'):
        choices=('int8_float32','float32')
    else:
        choices=('int8_float16','float16','int8_float32','float32')
    for kind in choices:
        if kind in supported: return kind
    raise RuntimeError('Unsupported CUDA precision')
output_lock=threading.Lock()
quick = len(sys.argv)<6 or sys.argv[5]!='long'
os.environ.update(HF_HUB_DISABLE_TELEMETRY='1', HF_HUB_DISABLE_XET='1',
                  HF_HOME=str(data/'hf'), OMP_NUM_THREADS=str(threads), OPENBLAS_NUM_THREADS='1')
if not setup:
    os.environ.update(HF_HUB_OFFLINE='1', TRANSFORMERS_OFFLINE='1')

def emit(**fields):
    with output_lock: print(json.dumps(fields,ensure_ascii=True),flush=True)

def download(repo,folder,files):
    from huggingface_hub import snapshot_download
    dest=data/folder
    if not all((dest/f).is_file() and (dest/f).stat().st_size>0 for f in files):
        snapshot_download(repo,local_dir=str(dest),allow_patterns=files,max_workers=2)
    if not all((dest/f).is_file() and (dest/f).stat().st_size>0 for f in files): raise ValueError('Model incomplete')

# Optional local first-pass recognizers. Never send live audio to a download service.
vosk_name='vosk-model-small-en-us-0.15'
zip_names={part:part+'-epoch-99-avg-1-chunk-16-left-128.int8.onnx' for part in ('encoder','decoder','joiner')}

def install_vosk():
    import zipfile, tempfile, urllib.request, shutil
    dest=data/vosk_name
    if (dest/'am/final.mdl').is_file() and (dest/'conf/model.conf').is_file():
        return
    with tempfile.TemporaryDirectory(dir=data) as folder:
        archive=Path(folder)/'model.zip'
        url='https://alphacephei.com/vosk/models/'+vosk_name+'.zip'
        with urllib.request.urlopen(url,timeout=180) as resp,archive.open('wb') as out:
            shutil.copyfileobj(resp,out)
        with zipfile.ZipFile(archive) as z:
            if sum(info.file_size for info in z.infolist())>200*1024**2:
                raise ValueError('Unexpected Vosk model size')
            for info in z.infolist():
                parts=info.filename.split('/')
                if parts[0]!=vosk_name or '..' in parts or '\\' in info.filename or ':' in info.filename:
                    raise ValueError('Invalid model archive')
            z.extractall(folder)
        candidate=Path(folder)/vosk_name
        if not (candidate/'am/final.mdl').is_file(): raise ValueError('Missing Vosk model')
        candidate.rename(dest)

class Draft:
    def __init__(self,kind):
        self.kind=kind
        if kind=='vosk':
            import vosk
            vosk.SetLogLevel(-1)
            self.model=vosk.Model(str(data/vosk_name))
            self.reader=vosk.KaldiRecognizer(self.model,16000)
        else:
            import sherpa_onnx
            folder=data/'zipformer-en'
            files={k:str(folder/v) for k,v in zip_names.items()}
            self.reader=sherpa_onnx.OnlineRecognizer.from_transducer(
                tokens=str(folder/'tokens.txt'),**files,num_threads=1,provider='cpu',
                sample_rate=16000,feature_dim=80,decoding_method='greedy_search',
                enable_endpoint_detection=False)
        self.reset()
    def reset(self):
        self.prefix=''
        if self.kind=='vosk':
            self.reader.Reset()
        else:
            self.stream=self.reader.create_stream()
    def feed(self,pcm,x):
        if self.kind=='vosk':
            if self.reader.AcceptWaveform(pcm):
                text=json.loads(self.reader.Result()).get('text','')
                self.prefix=(self.prefix+' '+text).strip()
                return self.prefix
            partial=json.loads(self.reader.PartialResult()).get('partial','')
            return (self.prefix+' '+partial).strip()
        self.stream.accept_waveform(16000,x)
        while self.reader.is_ready(self.stream):
            self.reader.decode_streams([self.stream])
        return self.reader.get_result(self.stream).strip()

def load_draft():
    if engine=='whisper': return None
    if setup:
        print('Preparing '+engine+' live drafts...',flush=True)
        if engine=='vosk': install_vosk()
        else:
            download('csukuangfj/sherpa-onnx-streaming-zipformer-en-2023-06-26',
                     'zipformer-en',['tokens.txt',*zip_names.values()])
    draft=Draft(engine)
    if setup:
        import numpy as np
        for _ in range(15):draft.feed(bytes(3200),np.zeros(1600,dtype='float32'))
        draft.reset()
    return draft


def load():
    global recognizer,translator,source,target
    if setup:
        print('Checking or downloading '+spec['label']+' ('+spec['size']+')...',flush=True)
        files=['config.json','model.bin','tokenizer.json']
        files+=['preprocessor_config.json','vocabulary.json'] if spec['preprocessor'] else ['vocabulary.txt']
        download(spec['repo'],model,files)
        if spanish:
            print('Downloading English to Spanish model...',flush=True)
            download('Sams200/opus-mt-en-es','es',['config.json','model.bin','shared_vocabulary.json','source.spm','target.spm'])
        print('Testing speech engine...',flush=True)
    compute=precision()
    from faster_whisper import WhisperModel
    recognizer=WhisperModel(str(data/model),device=device,device_index=device_index,compute_type=compute,cpu_threads=threads,num_workers=1,local_files_only=True)
    if spanish:
        import ctranslate2, sentencepiece as sp
        source=sp.SentencePieceProcessor(model_file=str(data/'es/source.spm'))
        target=sp.SentencePieceProcessor(model_file=str(data/'es/target.spm'))
        translator=ctranslate2.Translator(str(data/'es'),device=device,device_index=device_index,compute_type=compute,intra_threads=threads,inter_threads=1)
        if (setup or device=='cuda') and not translate('Welcome to the meeting.'): raise ValueError('Empty translation')

def translate(text):
    tokens=source.encode(text,out_type=str)+['</s>']
    words=translator.translate_batch([tokens],beam_size=2,max_decoding_length=128)[0].hypotheses[0]
    return target.decode([x for x in words if x not in ('</s>','<s>','<pad>')]).strip()

def decode_speech(samples,careful):
    # No topical hints or carry-over text from other phrases. Use the audio
    # itself as context. The final pass can compare alternative readings.
    parts,_=recognizer.transcribe(samples,language='en',beam_size=3 if careful else 1,
        temperature=0,condition_on_previous_text=False,vad_filter=True,
        vad_parameters={'min_silence_duration_ms':350,'min_speech_duration_ms':180,
                        'threshold':0.55,'speech_pad_ms':240})
    accepted=[]
    for part in parts:
        words=part.text.strip()
        confidence=getattr(part,'avg_logprob',0.0)
        silence=getattr(part,'no_speech_prob',0.0)
        if not words or confidence < -1.15 or (silence>0.55 and confidence < -0.65):
            continue
        # Very short snippets are especially prone to speculative text.
        if len(samples)<16000 and (confidence < -0.85 or silence>0.70):
            continue
        accepted.append(words)
    return ' '.join(accepted)

def evolving_stream():
    """Decode a growing phrase, replacing pending drafts when inference is busy."""
    import numpy as np
    from collections import deque
    lock=threading.Condition()
    tasks=deque()
    closed=False
    def schedule(serial,frames,final):
        samples=np.concatenate(frames)
        with lock:
            # There is just one pending snapshot per utterance. Final passes
            # replace drafts. Bound queued audio if the computer falls behind.
            if tasks and tasks[-1][0]==serial:
                tasks.pop()
            if len(tasks)>=4:
                if not final: return
                old=tasks.popleft()
                if fast_reader: emit(phrase=old[0],discard=True)
            tasks.append((serial,samples,final))
            lock.notify()

    def capture():
        nonlocal closed
        reader=fast_reader
        shown='' 
        frames=[]; levels=[]; quiet=0; serial=1; previous=0
        try:
            while True:
                raw=sys.stdin.buffer.read(3200)
                if len(raw)!=3200: break
                x=np.frombuffer(raw,dtype='<i2').astype('float32')/32768.
                power=float(np.mean(x*x))
                quiet=0 if power>0.000006 else quiet+1
                frames.append(x); levels.append(power)
                n=len(frames)
                if reader:
                    try:
                        draft=reader.feed(raw,x)
                        if draft and draft!=shown and sum(v>0.000006 for v in levels)>=3:
                            emit(phrase=serial,preview=draft)
                            shown=draft
                    except Exception:
                        reader=None
                if n>=70 or quiet>=7:
                    cut=n
                    # Avoid cutting back into audio already decoded in a draft.
                    if n>=70 and not quiet and not reader:
                        cut=min(range(n,max(previous,n-4)-1,-1),key=lambda i:levels[i-1])
                    if sum(v>0.000006 for v in levels[:cut])>=3:
                        schedule(serial,frames[:cut],True)
                        serial+=1
                    if reader:
                        try: reader.reset()
                        except Exception: reader=None
                    shown=''
                    frames=frames[cut:];levels=levels[cut:]
                    if not frames:
                        # Retain a little silence before the next word.
                        frames=[x] if quiet else []
                        levels=[power] if quiet else []
                    previous=0;quiet=0
                elif n>=(16 if reader else 6) and n-previous>=(16 if reader else 4) and quiet<2 and sum(v>0.000006 for v in levels)>=3:
                    schedule(serial,frames,False)
                    previous=n
            if sum(v>0.000006 for v in levels)>=3:
                schedule(serial,frames,True)
        finally:
            with lock:
                closed=True
                lock.notify()

    threading.Thread(target=capture,daemon=True).start()
    emit(state='ready',**({'gpu':gpu_info['name']} if gpu_info else {}))
    active=0;last='';translated='';translated_at=0
    while True:
        with lock:
            lock.wait_for(lambda:tasks or closed)
            if not tasks: return
            serial,samples,final=tasks.popleft()
        if active!=serial:
            active=serial;last='';translated='';translated_at=0
        text=decode_speech(samples,final)
        if not text:
            if final and (last or fast_reader): emit(phrase=serial,discard=True)
            continue
        # Do not flash a shorter, unstable prefix while a word is still forming.
        if not final and last and last.startswith(text) and len(text)<len(last):
            continue
        needs_translation=spanish and translated!=text
        if text!=last or final or fast_reader:
            emit(phrase=serial,en=text,draft=not final,pending=needs_translation)
            last=text
        # Translate on the first reading, roughly every second, and at commit.
        if needs_translation and (final or not translated_at or len(samples)-translated_at>=12800):
            try: result=translate(text)
            except Exception:
                if device=='cuda': raise
                result=''
            if result:
                translated=text
                translated_at=len(samples)
            if result or final: emit(phrase=serial,translation=result)


def stream():
    import numpy as np
    pending=queue.Queue(maxsize=2)
    def push(item):
        if pending.full():
            try: pending.get_nowait()
            except queue.Empty: pass
        pending.put_nowait(item)
    def capture():
        # 100 ms frames. At the limit, cut near the quietest word boundary
        # in the last 300 ms and keep the unused audio for the next pass.
        frames=[]; levels=[]; quiet=0
        earliest,limit,pause=(8,18,2) if quick else (20,50,3)
        try:
            while True:
                raw=sys.stdin.buffer.read(3200)
                if len(raw)!=3200: break
                x=np.frombuffer(raw,dtype='<i2').astype('float32')/32768.
                power=float(np.mean(x*x))
                quiet=0 if power>0.000006 else quiet+1
                frames.append(x); levels.append(power)
                n=len(frames)
                if n<limit and (n<earliest or quiet<pause): continue
                cut=n
                if quick and n>=limit and quiet==0:
                    cut=min(range(n,n-4,-1),key=lambda i:levels[i-1])
                if sum(v>0.000006 for v in levels[:cut])>=3:
                    push(np.concatenate(frames[:cut]))
                frames=frames[cut:];levels=levels[cut:]
                quiet=0
        finally:
            pending.put(None)
    threading.Thread(target=capture,daemon=True).start()
    emit(state='ready',**({'gpu':gpu_info['name']} if gpu_info else {}))
    while True:
        samples=pending.get()
        if samples is None: return
        # On a busy PC, catch up with a single pass over two queued segments.
        ending=False
        if quick:
            try:
                extra=pending.get_nowait()
                if extra is None: ending=True
                else: samples=np.concatenate((samples,extra))
            except queue.Empty: pass
        text=decode_speech(samples,not quick)
        if text:
            emit(en=text,es='',pending=spanish)
            if spanish:
                result=''
                try: result=translate(text)
                except Exception:
                    if device=='cuda': raise
                emit(translation=result)
        if ending: return
if __name__=='__main__':
    try:
        load()
        fast_reader=load_draft()
        if setup or device=='cuda':
            import numpy as np
            segments,_=recognizer.transcribe(np.zeros(16000,dtype='float32'),language='en',vad_filter=True)
            list(segments)
            # Exercise the selected decoder independently of the silence filter.
            sample,_=recognizer.transcribe(np.zeros(16000,dtype='float32'),language='en',beam_size=1,
                temperature=0,vad_filter=False,max_new_tokens=12)
            list(sample)
        if setup:
            print('Models checked. Select Save to enable captions.',flush=True)
        elif fast_reader or (len(sys.argv)>5 and sys.argv[5]=='words'): evolving_stream()
        else: stream()
    except Exception as exc:
        if setup:
            print(type(exc).__name__+': '+str(exc),file=sys.stderr)
            print('Speech setup failed ('+type(exc).__name__+'). Check model access, available disk space and Microsoft Visual C++ x64 runtime.',flush=True)
        sys.exit(1)
