"""Real packaged gateway; source-editor client fixture, no production mutation.
Uses round53's audited bounded Win32 Job runner, not a new native job capability.
Never terminate READY/unsaved/unknown server processes or retry first failures.
"""
import argparse
import ctypes
from ctypes import wintypes as w
import json
import os
from pathlib import Path
import subprocess
import time
import zipfile
from round53_exported_runtime import Runner, Job, safe, sha, inventory, MANIFEST, REPO

EDITOR = Path('D:/Godot4/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64.exe')
SCENE = 'res://tools/diagnostics/round54_authenticated_client.tscn'


from round54_probes import audit_final, finalize_preworker_negative, kernel, modules, process_handles, resume_observation, source_files


class ProtocolRunner(Runner):
    def __init__(self,root):
        self.root=safe(root); approved=safe('E:/Hermes/cache-store/cache/scratch')
        if self.root==approved or not self.root.is_relative_to(approved): raise ValueError('private E scratch required')
        self.root.mkdir(parents=True,exist_ok=False)
        self.mpath=self.root/'actualruntime.json'
        self.parent=json.loads(MANIFEST.read_text(encoding='utf-8'))
        self.state={'owner':'round54-packaged-server-protocol','root':self.root.as_posix(),'parent_manifest':MANIFEST.as_posix(),'parent_manifest_sha256':sha(MANIFEST),'runs':[],'verdict':'NOT_COMPLETE','limitations':['source-editor client fixture, not release client GUI','full match save/restore and multi-machine not tested','old pack has no new native status actor; ClassDB/full methods and runtime manager cfg getter unverified','external test Job is not new C++ Job capability']}
        self.live=[];self.source_before=source_files()
        self.state['source_before']=self.source_before
        self.state['fixture_sources']={name:sha(REPO/'tools/diagnostics'/name) for name in ['round54_authenticated_client.gd','round54_authenticated_client.tscn','round54_packaged_server_protocol.py']}
        self.state['editor']={'path':EDITOR.as_posix(),'sha256':sha(EDITOR)}
        self.state['round53_runtime_read']={'path':'E:/Hermes/cache-store/cache/scratch/round53-exported-runtime-sa3/runtime.json','sha256':sha('E:/Hermes/cache-store/cache/scratch/round53-exported-runtime-sa3/runtime.json')}
        self.save();self.verify('initial')

    def command(self,role,args):
        if role=='fixture':
            return [str(EDITOR),'--headless','--audio-driver','Dummy','--rendering-method','gl_compatibility','--path',REPO.as_posix(),*args]
        return super().command(role,args)

    def console(self,label,cfg,command):
        if any(x['label']==label for x in self.state['runs']):label += '-readback-'+str(len(self.state['runs']))
        r,text=self.run(label,'server',['--','--server-console',cfg['console_dir']],user_label='server-own',stdin=command+'\nexit\n')
        receipts=[json.loads(line.split(' ',1)[1]) for line in text.splitlines() if line.startswith('CONSOLE_RESULT ')]
        self.state.setdefault('console_receipts',{})[label]={'command':command,'responses':receipts};self.save()
        if r['exit_code']!=0 or r['errors'] or len(receipts)!=1:raise RuntimeError('console engine/receipt failed: '+label)
        return receipts[0]

    def poll_until(self,check,start,reason):
        while time.monotonic()-start<180:
            result=check()
            if result:return result
            time.sleep(.03)
        self.state['preserved_unsaved_or_unknown_process']=True;self.save()
        raise RuntimeError(reason+'; original 180s budget, preserve live process')

    def execute(self):
        cfg,path=self.config('protocol','json')
        # Explicit approved deployment defaults; client omits simulation fields.
        cfg['identity_registry']='user://round54_own_registry.json'
        path.write_text(json.dumps(cfg,ensure_ascii=False),encoding='utf-8')
        self.state['deployments']['protocol'].update(configuration=cfg,config_sha256=sha(path));self.save()
        gateway=self.start('gateway','server',['--','--server-gateway','--config',path.as_posix()],user_label='server-own')
        self.wait_ready(gateway,cfg)
        self.state['gateway_module_presence']=modules(gateway[0].pid);self.save()
        output=self.root/'client-public-receipt.json'
        r,text=self.run('authenticated-client-scene','fixture',['--fixed-fps','60','--scene',SCENE,'--',str(cfg['port']),output.as_posix()],user_label='client-own')
        receipt=json.loads(output.read_text()) if output.exists() else None
        self.state['authenticated_client']=receipt;self.save()
        if r['exit_code']!=0 or r['errors'] or not receipt or not receipt.get('ok') or not receipt.get('authenticated'):
            self.state['verdict']='FIRST_SETTINGS_FAILURE_STOPPED_NO_RETRY'
            self.capture_failure(cfg);self.save()
            raise RuntimeError('first real authenticated settings attempt failed; no budget/retry/sleep extension')
        user=safe(receipt['user_root'])
        if not user.is_relative_to(self.root/'users'/'client-own') or receipt['pid']!=r['pid']:raise RuntimeError('actual own E client identity root mismatch')
        self.close_existing(gateway,cfg,receipt)

    def close_existing(self,gateway,cfg,receipt):
        room_id=receipt['room_id'];room_dir=safe(Path(cfg['storage_root'])/room_id)
        ready=json.loads((room_dir/'ready.json').read_text())
        conf=json.loads((room_dir/'config.json').read_text())
        self.state['room_ready']=ready
        self.state['worker_config_public']={k:conf[k] for k in ['id','port','instance_id','authority_host_mode','data_root','settings'] if k in conf}
        self.state['worker_config_sha256']=sha(room_dir/'config.json')
        pid=int(ready['pid'])
        if ready.get('id')!=room_id or ready.get('ok') is not True or pid<=0:raise RuntimeError('worker READY binding mismatch')
        self.state['worker_module_presence']=modules(pid)
        k=kernel();worker=k.OpenProcess(0x100000|0x1000,False,pid)
        if not worker:raise ctypes.WinError(ctypes.get_last_error())
        self.state['gateway_process_handles_before_close']=process_handles(int(gateway[0]._handle),gateway[0].pid,pid);self.save()
        before=self.state['gateway_process_handles_before_close']
        if not before['ok'] or not before['matching_process_handles']:raise RuntimeError('no observable original gateway worker handle')
        rooms=self.console('room-ready',cfg,'rooms')
        if not rooms.get('ok') or not any(x['id']==room_id and x['ready'] and x['pid']==pid for x in rooms['result']):raise RuntimeError('manager current READY mismatch')
        clients=self.console('clients-after-fixture-close',cfg,'list')
        if not clients.get('ok') or clients['result']!=[]:raise RuntimeError('lobby not empty after fixture disconnect')
        close=self.console('room-close',cfg,'room '+room_id+' close')
        if close.get('ok') is not True:raise RuntimeError('formal close rejected')
        request_id=close['result']['request_id']
        response_path=room_dir/'control'/(request_id+'.response.json')
        response=self.poll_until(lambda:json.loads(response_path.read_text()) if response_path.exists() else None,gateway[5],'no final close response')
        request_path=room_dir/'control'/(request_id+'.request.json')
        request=json.loads(request_path.read_text()) if request_path.exists() else None
        self.state['close_request']=request;self.state['close_response']=response;self.save()
        for key,value in [('room',room_id),('pid',pid),('instance',ready['instance']),('authority_host_mode','dedicated'),('request_id',request_id)]:
            if response.get(key)!=value:raise RuntimeError('final close binding mismatch: '+key)
        result=response.get('result',{})
        if response.get('ok') is not True or result.get('closing') is not True or result.get('saved') is not False or result.get('room_state_saved') is not True:raise RuntimeError('not exact empty lobby state save close receipt')
        def exited():
            code=w.DWORD()
            if not k.GetExitCodeProcess(worker,ctypes.byref(code)):raise ctypes.WinError(ctypes.get_last_error())
            return {'exit_code':code.value} if code.value!=259 else None
        self.state['worker_exit']=self.poll_until(exited,gateway[5],'worker no normal exit')
        k.CloseHandle(worker)
        def released():
            if gateway[0].poll() is not None:raise RuntimeError('gateway exited before handle release observation')
            proof=process_handles(int(gateway[0]._handle),gateway[0].pid,pid)
            return proof if proof['ok'] and not proof['matching_process_handles'] else None
        self.state['gateway_process_handles_after_close']=self.poll_until(released,gateway[5],'original worker handle still present')
        final=self.console('room-result',cfg,'room '+room_id+' result '+request_id)
        if any(final.get(key)!=response.get(key) for key in response):raise RuntimeError('public console final response readback mismatch')
        self.state['worker_release_public_rooms']=self.console('rooms-after-release',cfg,'rooms')
        self.state['match_save']=False
        stop=self.console('gateway-stop',cfg,'stop')
        if not stop.get('ok'):raise RuntimeError('formal gateway stop rejected')
        if stop.get('result',{}).get('failures'):
            self.state['verdict']='BLOCKED_GATEWAY_STOP_AFTER_SAVED_LOBBY_NATIVE_RELEASE'
            self.state['gateway_stop_terminal_cause']=stop['result']['failures']
            self.state['preserved_gateway_pid']=gateway[0].pid
            self.save()
            raise RuntimeError('formal stop final failure; no wait/budget extension/retry/kill')
        gr,gt=self.finish(gateway)
        if gr['exit_code']!=0 or gr['errors'] or gr['active_owned_processes']!=0 or self.state['worker_exit']['exit_code']!=0:raise RuntimeError('normal exit/Job accounting failed')
        self.state['verdict']='SERVER_PROTOCOL_GREEN'

    def capture_failure(self,cfg):
        observations=[]
        root=Path(cfg['storage_root'])
        if root.exists():
            for directory in root.iterdir():
                if not directory.is_dir():continue
                obj={'directory':directory.as_posix(),'files':[p.relative_to(directory).as_posix() for p in directory.rglob('*') if p.is_file() and not any(x in p.name.lower() for x in ['identity','registry','private'])]}
                for name in ['config.json','ready.json','startup-progress.json']:
                    p=directory/name
                    if p.exists():
                        doc=json.loads(p.read_text());obj[name]={k:doc[k] for k in ['id','pid','port','instance','instance_id','authority_host_mode','settings','stage','error','ok'] if k in doc};obj[name+'_sha256']=sha(p)
                observations.append(obj)
        self.state['first_settings_failure_observations']=observations

    def archive(self):
        self.verify('final')
        self.state['final_diagnostic_sources']={name:sha(REPO/'tools/diagnostics'/name) for name in ['round54_authenticated_client.gd','round54_authenticated_client.tscn','round54_packaged_server_protocol.py']}
        frozen=Path(self.parent['roles']['server']['project'])/'scripts/net/server/server_shutdown.gd'
        self.state['frozen_stop_consumer']={'path':frozen.as_posix(),'sha256':sha(frozen),'reason':'start() only recognizes shutdown-local _closed; prior console close manager binding is not adopted before checking a released native handle'}
        after=source_files()
        self.state['source_after_differences']={'added':sorted(after.keys()-self.source_before.keys()),'removed':sorted(self.source_before.keys()-after.keys()),'changed':[k for k in self.source_before if k in after and self.source_before[k]!=after[k]]}
        if any(self.state['source_after_differences'].values()):self.state['source_concurrency']='CHANGED_BY_OTHER_OWNER_OR_UNKNOWN; no source immutability claim'
        else:self.state['source_concurrency']='READ_ONLY_SOURCE_UNCHANGED'
        self.save()
        files=[self.mpath,*sorted((self.root/'logs').glob('*')),*sorted((self.root/'deployments').rglob('engine.*.log'))]
        public=self.root/'client-public-receipt.json'
        if public.exists():files.append(public)
        archive=self.root/'public-evidence.zip'
        members={p.relative_to(self.root).as_posix():p for p in files}
        for name in self.state['final_diagnostic_sources']:members['sources/'+name]=REPO/'tools/diagnostics'/name
        manifest={name:sha(path) for name,path in members.items()}
        with zipfile.ZipFile(archive,'w',compression=zipfile.ZIP_DEFLATED) as z:
            for name,path in members.items():z.write(path,name)
        import hashlib
        with zipfile.ZipFile(archive) as z:
            if z.testzip() is not None or {n:hashlib.sha256(z.read(n)).hexdigest() for n in z.namelist()}!=manifest:raise RuntimeError('archive readback failed')
        self.state['archive']={'path':archive.as_posix(),'sha256':sha(archive),'files':manifest,'excludes':'identities, registry, recovery stores; no deletion authorized or performed'};self.save()


def main():
    p=argparse.ArgumentParser();p.add_argument('--root',required=True);p.add_argument('--finalize-preworker-negative',action='store_true');p.add_argument('--resume-observation',action='store_true');p.add_argument('--audit-final',action='store_true');args=p.parse_args()
    if args.audit_final:return audit_final(args.root)
    if args.finalize_preworker_negative:return finalize_preworker_negative(args.root)
    if args.resume_observation:return resume_observation(args.root)
    r=ProtocolRunner(args.root);code=0
    try:r.execute()
    except Exception as e:
        r.state.setdefault('failures',[]).append({'first_cause':str(e),'no_retry':True});r.save();code=1
    finally:r.archive()
    print(json.dumps({'verdict':r.state['verdict'],'exit':code,'runtime':r.mpath.as_posix(),'failures':r.state.get('failures',[])},ensure_ascii=False))
    return code

if __name__=='__main__':raise SystemExit(main())
