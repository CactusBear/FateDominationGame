import ctypes
from ctypes import wintypes as w
import json
import os
from pathlib import Path
import time
from round53_exported_runtime import Job, MANIFEST, REPO, safe, sha


def source_files():
    roots = ['scripts','assets','addons','data']
    result = {}
    for root in roots:
        for p in (REPO/root).rglob('*'):
            if p.is_file(): result[p.relative_to(REPO).as_posix()] = sha(p)
    for name in ['project.godot','hermesWarning.txt']:
        result[name] = sha(REPO/name)
    return result


def kernel():
    k = ctypes.WinDLL('kernel32',use_last_error=True)
    for name,args,out in [
        ('OpenProcess',[w.DWORD,w.BOOL,w.DWORD],w.HANDLE),
        ('CloseHandle',[w.HANDLE],w.BOOL),
        ('DuplicateHandle',[w.HANDLE,w.HANDLE,w.HANDLE,ctypes.POINTER(w.HANDLE),w.DWORD,w.BOOL,w.DWORD],w.BOOL),
        ('GetProcessId',[w.HANDLE],w.DWORD),
        ('GetExitCodeProcess',[w.HANDLE,ctypes.POINTER(w.DWORD)],w.BOOL),
        ('CreateToolhelp32Snapshot',[w.DWORD,w.DWORD],w.HANDLE)]:
        f = getattr(k,name);f.argtypes=args;f.restype=out
    return k


def modules(pid):
    k=kernel()
    class Module(ctypes.Structure):
        _fields_=[('size',w.DWORD),('module_id',w.DWORD),('pid',w.DWORD),('global_use',w.DWORD),('process_use',w.DWORD),('base',w.LPVOID),('base_size',w.DWORD),('handle',w.HANDLE),('name',w.WCHAR*256),('path',w.WCHAR*260)]
    for name in ['Module32FirstW','Module32NextW']:
        f=getattr(k,name);f.argtypes=[w.HANDLE,ctypes.POINTER(Module)];f.restype=w.BOOL
    h=k.CreateToolhelp32Snapshot(8|16,pid)
    if h==ctypes.c_void_p(-1).value: return {'ok':False,'error':ctypes.get_last_error()}
    result=[]; m=Module();m.size=ctypes.sizeof(m)
    valid=k.Module32FirstW(h,ctypes.byref(m))
    while valid:
        result.append({'name':m.name,'path':m.path,'sha256':sha(m.path)})
        valid=k.Module32NextW(h,ctypes.byref(m))
    k.CloseHandle(h)
    return {'ok':True,'pid':pid,'modules':result}


def process_handles(owner_handle,owner_pid,target_pid):
    """Read actual Windows process handles in the still-live gateway."""
    class Entry(ctypes.Structure):
        _fields_=[('object',w.LPVOID),('pid',ctypes.c_size_t),('handle',ctypes.c_size_t),('access',w.ULONG),('backtrace',w.USHORT),('type',w.USHORT),('attributes',w.ULONG),('reserved',w.ULONG)]
    k=kernel();own_probe=k.OpenProcess(0x1000,False,os.getpid())
    if not own_probe:raise ctypes.WinError(ctypes.get_last_error())
    n=ctypes.WinDLL('ntdll').NtQuerySystemInformation
    n.argtypes=[w.ULONG,w.LPVOID,w.ULONG,ctypes.POINTER(w.ULONG)];n.restype=ctypes.c_long
    size=1024*1024
    while True:
        b=ctypes.create_string_buffer(size);needed=w.ULONG();status=n(64,b,size,ctypes.byref(needed))
        if status==0: break
        if status & 0xffffffff != 0xc0000004: return {'ok':False,'ntstatus':hex(status & 0xffffffff)}
        size=max(size*2,needed.value+65536)
        if size>128*1024*1024: raise RuntimeError('system handle table exceeds diagnostic bound')
    count=ctypes.c_size_t.from_buffer(b).value
    offset=ctypes.sizeof(ctypes.c_size_t)*2
    if offset+count*ctypes.sizeof(Entry)>size: raise RuntimeError('invalid handle table bounds')
    process_type=None
    for i in range(count):
        e=Entry.from_buffer(b,offset+i*ctypes.sizeof(Entry))
        if e.pid==os.getpid() and e.handle==int(own_probe):process_type=int(e.type);break
    k.CloseHandle(own_probe)
    if process_type is None:raise RuntimeError('cannot independently identify Process handle object type')
    handles=[];failed=0
    for i in range(count):
        e=Entry.from_buffer(b,offset+i*ctypes.sizeof(Entry))
        if e.pid != owner_pid or e.type != process_type: continue
        duplicate=w.HANDLE()
        if not k.DuplicateHandle(owner_handle,w.HANDLE(e.handle),w.HANDLE(-1),ctypes.byref(duplicate),0,False,2):
            failed+=1;continue
        actual=k.GetProcessId(duplicate)
        if actual==target_pid: handles.append({'handle':int(e.handle),'granted_access':int(e.access),'object_type_index':int(e.type)})
        k.CloseHandle(duplicate)
    return {'ok':failed==0,'owner_pid':owner_pid,'target_pid':target_pid,'matching_process_handles':handles,'duplicate_failures':failed,'scope':'gateway handle table, not ClassDB method enumeration'}



def finalize_preworker_negative(root):
    from round54_packaged_server_protocol import ProtocolRunner
    r=ProtocolRunner.__new__(ProtocolRunner);r.root=safe(root);r.mpath=r.root/'actualruntime.json'
    r.state=json.loads(r.mpath.read_text());r.parent=json.loads(MANIFEST.read_text(encoding='utf-8'))
    r.live=[];r.source_before=r.state['source_before']
    if r.state['verdict']!='FIRST_SETTINGS_FAILURE_STOPPED_NO_RETRY':raise RuntimeError('not failed initial client schema scope')
    cfg=r.state['deployments']['protocol']['configuration']
    gateway=next(x for x in r.state['runs'] if x['label']=='gateway')
    k=kernel();h=k.OpenProcess(0x100000|0x1000,False,gateway['pid'])
    if not h:raise ctypes.WinError(ctypes.get_last_error())
    rooms=r.console('preworker-negative-rooms',cfg,'rooms')
    root=Path(cfg['storage_root'])
    if rooms!={'ok':True,'result':[]} or (root.exists() and any(root.iterdir())):raise RuntimeError('not empty; preserve unknown server')
    stop=r.console('preworker-negative-stop',cfg,'stop')
    if not stop.get('ok'):raise RuntimeError('empty server stop rejected')
    def exited():
        value=w.DWORD()
        if not k.GetExitCodeProcess(h,ctypes.byref(value)):raise ctypes.WinError(ctypes.get_last_error())
        return {'exit_code':value.value} if value.value!=259 else None
    proof=r.poll_until(exited,time.monotonic(),'empty server no exit after formal stop')
    k.CloseHandle(h)
    if proof['exit_code']!=0:raise RuntimeError('empty gateway nonzero exit')
    gateway.update(exited=True,exit_code=0,exit_hex='0x00000000',post_runner_exact_pid_exit_observation=proof,active_owned_processes=None,job_accounting='original runner already returned; do not infer active0',stdout_sha256=sha(gateway['stdout']),stderr_sha256=sha(gateway['stderr']))
    r.state['verdict']='PREWORKER_SCHEMA_NEGATIVE_NO_WORKER_LAUNCHED'
    r.state['first_cause_exact']='SERVER_ROOM_CREATE_FAILED: 人数配置必须显式提供整数; malformed client settings {}, no worker config/READY/staging created'
    r.save();r.archive()
    print(json.dumps({'verdict':r.state['verdict'],'gateway_pid':gateway['pid'],'exit_code':proof['exit_code'],'runtime':r.mpath.as_posix()},ensure_ascii=False))
    return 0


def resume_observation(root):
    from round54_packaged_server_protocol import ProtocolRunner
    r=ProtocolRunner.__new__(ProtocolRunner);r.root=safe(root);r.mpath=r.root/'actualruntime.json'
    r.state=json.loads(r.mpath.read_text());r.parent=json.loads(MANIFEST.read_text(encoding='utf-8'))
    r.live=[];r.source_before=r.state['source_before']
    if r.state.get('authenticated_client',{}).get('ok') is not True or r.state.get('close_response'):raise RuntimeError('not an unclosed settings-success observation scope')
    record=next(x for x in r.state['runs'] if x['label']=='gateway')
    k=kernel()
    class ObservedRoot:
        def __init__(self,pid):
            self.pid=pid;self._handle=k.OpenProcess(0x1fffff,False,pid)
            if not self._handle:raise ctypes.WinError(ctypes.get_last_error())
        def poll(self):
            code=w.DWORD()
            if not k.GetExitCodeProcess(self._handle,ctypes.byref(code)):raise ctypes.WinError(ctypes.get_last_error())
            return None if code.value==259 else code.value
        def wait(self,timeout):
            start=time.monotonic()
            while time.monotonic()-start<timeout:
                value=self.poll()
                if value is not None:return value
                time.sleep(.03)
            raise TimeoutError('exact gateway observer wait')
    process=ObservedRoot(record['pid']);job=Job()
    if not job.k.AssignProcessToJobObject(job.handle,process._handle):raise ctypes.WinError(ctypes.get_last_error())
    worker=k.OpenProcess(0x1fffff,False,r.state['room_ready']['pid'])
    if not worker:raise ctypes.WinError(ctypes.get_last_error())
    if not job.k.AssignProcessToJobObject(job.handle,worker):raise ctypes.WinError(ctypes.get_last_error())
    k.CloseHandle(worker)
    out=Path(record['stdout']).open('ab');err=Path(record['stderr']).open('ab')
    record['observation_resumed_same_pids_no_restart']=True
    record['resumed_diagnostic_job']='actual private Win32 Job assigned existing gateway and original worker; not new native production Job capability'
    r.state['diagnostic_observer_correction']='original Process handle was already found; 101 non-Process handle duplication failures were an over-strict diagnostic check. Restrict to independently observed Process object type, no worker or client retry.'
    gateway=(process,job,out,err,record,time.monotonic());r.live.append(gateway);r.save()
    try:r.close_existing(gateway,r.state['deployments']['protocol']['configuration'],r.state['authenticated_client'])
    except Exception as e:
        r.state.setdefault('failures',[]).append({'phase':'same-instance-close-observer','first_cause':str(e),'no_retry':True});r.save();raise
    finally:
        r.archive();k.CloseHandle(process._handle)
    print(json.dumps({'verdict':r.state['verdict'],'gateway_pid':record['pid'],'worker_pid':r.state['room_ready']['pid'],'runtime':r.mpath.as_posix()},ensure_ascii=False))
    return 0


def audit_final(root):
    from round54_packaged_server_protocol import ProtocolRunner
    r=ProtocolRunner.__new__(ProtocolRunner);r.root=safe(root);r.mpath=r.root/'actualruntime.json'
    r.state=json.loads(r.mpath.read_text());r.parent=json.loads(MANIFEST.read_text(encoding='utf-8'))
    r.live=[];r.source_before=r.state['source_before']
    record=next(x for x in r.state['runs'] if x['label']=='gateway')
    stop=r.state['console_receipts']['gateway-stop']['responses'][0]
    text=Path(record['stdout']).read_text(encoding='utf-8')
    if not stop.get('result',{}).get('failures') or 'SERVER_STOP_FAILED' not in text:raise RuntimeError('no raw formal stop failure')
    r.state['verdict']='BLOCKED_GATEWAY_STOP_AFTER_SAVED_LOBBY_NATIVE_RELEASE'
    r.state['gateway_stop_terminal_cause']=stop['result']['failures']
    r.state['preserved_gateway_pid']=record['pid']
    k=kernel();h=k.OpenProcess(0x1000,False,record['pid'])
    if not h:raise ctypes.WinError(ctypes.get_last_error())
    value=w.DWORD()
    if not k.GetExitCodeProcess(h,ctypes.byref(value)):raise ctypes.WinError(ctypes.get_last_error())
    k.CloseHandle(h)
    record.update(final_live_readback={'pid':record['pid'],'still_active':value.value==259,'native_exit_code':None if value.value==259 else value.value},stdout_sha256=sha(record['stdout']),stderr_sha256=sha(record['stderr']),preserved_unsaved_or_unknown_process=value.value==259)
    r.state['not_claimed']=['gateway normal stop exit0','Job active0 for preserved live gateway','full ClassDB methods or manager runtime config getter','match save','release client GUI or multi-machine']
    r.archive()
    print(json.dumps({'verdict':r.state['verdict'],'gateway':record['final_live_readback'],'worker_exit':r.state['worker_exit'],'handle_before':len(r.state['gateway_process_handles_before_close']['matching_process_handles']),'handle_after':len(r.state['gateway_process_handles_after_close']['matching_process_handles']),'archive':r.state['archive']['sha256'],'runtime':r.mpath.as_posix()},ensure_ascii=False))
    return 0

