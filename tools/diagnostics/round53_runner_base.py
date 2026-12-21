import json
import os
from pathlib import Path
import re
import subprocess
import time
from round53_job import Job, MANIFEST, inventory, safe, sha
from round53_runner_ops import RunnerOpsMixin


class Runner:
    def __init__(self,root):
        self.root = safe(root)
        approved = safe('E:/Hermes/cache-store/cache/scratch')
        if self.root == approved or not self.root.is_relative_to(approved):
            raise ValueError('explicit private child of approved E scratch required')
        self.root.mkdir(parents=True,exist_ok=True)
        self.mpath = self.root / 'runtime.json'
        self.parent = json.loads(MANIFEST.read_text(encoding='utf-8'))
        self.state = json.loads(self.mpath.read_text()) if self.mpath.exists() else {
            'owner':'round53-independent-exported-runtime','root':self.root.as_posix(),
            'parent_manifest':MANIFEST.as_posix(),'parent_manifest_sha256':sha(MANIFEST),
            'runs':[],'verdict':'NOT_COMPLETE','remaining':['signaling artifact unavailable',
                'new WindowsJobLease/TemporaryCleanupLease not shipped','GUI not this owner',
                'full match save/restore and cross-machine not covered'],
        }
        if self.state.get('owner') != 'round53-independent-exported-runtime' or self.state.get('root') != self.root.as_posix():
            raise ValueError('existing runtime ownership mismatch')
        if self.state['parent_manifest_sha256'] != sha(MANIFEST):
            raise RuntimeError('parent manifest changed')
        self.live = []

    def save(self):
        temporary = self.mpath.with_suffix('.tmp')
        temporary.write_text(json.dumps(self.state,ensure_ascii=False,indent=2),encoding='utf-8')
        temporary.replace(self.mpath)

    def verify(self,label):
        result = {}
        for role in ('client','server'):
            entry = self.parent['roles'][role]
            current = inventory(safe(entry['package']))
            expected = entry['package_files']
            differences = {'added':sorted(set(current)-set(expected)),
                           'removed':sorted(set(expected)-set(current)),
                           'changed':[k for k in expected if k in current and expected[k] != current[k]]}
            result[role] = {'count':len(current),'differences':differences,'files':current}
            if any(differences.values()):
                self.state.setdefault('package_verifications',{})[label] = result; self.save()
                raise RuntimeError('package changed: ' + role)
        self.state.setdefault('package_verifications',{})[label] = result
        self.save()

    def environment(self,label):
        root = self.root / 'users' / label
        env = os.environ.copy()
        for key,sub in [('APPDATA','appdata'),('LOCALAPPDATA','localappdata'),
                        ('TEMP','tmp'),('TMP','tmp'),('TMPDIR','tmp')]:
            directory = safe(root/sub); directory.mkdir(parents=True,exist_ok=True)
            env[key] = directory.as_posix()
        env['HERMES_VALIDATION_USER_PROBE'] = '1'
        return env

    def command(self,role,args):
        entry = self.parent['roles'][role]
        exe = Path(entry['package']) / entry['declaration']['executable']
        return [str(exe),'--headless','--audio-driver','Dummy',
                '--rendering-method','gl_compatibility',*args]

    def start(self,label,role,args,user_label=None,stdin=None):
        self.verify(label+'-before')
        if any(r['label'] == label for r in self.state['runs']):
            raise RuntimeError('no retry of existing run label: ' + label)
        logs = self.root / 'logs'; logs.mkdir(exist_ok=True)
        out = logs/(label+'.stdout.log'); err = logs/(label+'.stderr.log')
        env = self.environment(user_label or label)
        command = self.command(role,[*args,'--log-file',str(logs/(label+'.engine.log'))])
        # Engine args must precede the single --; preserve the production user argv.
        if '--' in args:
            i = args.index('--')
            command = self.command(role,[*args[:i],'--log-file',str(logs/(label+'.engine.log')),*args[i:]])
        job = Job()
        fout = out.open('wb'); ferr = err.open('wb')
        p = subprocess.Popen(command,cwd=self.root,env=env,stdout=fout,stderr=ferr,
                             stdin=subprocess.PIPE if stdin is not None else subprocess.DEVNULL,
                             creationflags=0x4)
        record = {'label':label,'role':role,'command':command,'pid':p.pid,
                  'manifest_sha256':self.state['parent_manifest_sha256'],
                  'stdout':str(out),'stderr':str(err),'env_root':env['APPDATA'],
                  'exited':False,'timeout_seconds':180,'job_attached_before_resume':False}
        self.state['runs'].append(record); self.save()
        try:
            job.attach(p)
        except Exception:
            p.kill(); p.wait(timeout=15); job.close(); fout.close(); ferr.close()
            raise
        record['job_attached_before_resume'] = True
        if stdin is not None:
            p.stdin.write(stdin.encode('utf-8')); p.stdin.close()
        item = (p,job,fout,ferr,record,time.monotonic())
        self.live.append(item); self.save()
        return item

    def finish(self,item,allow_terminate=False):
        p,job,fout,ferr,r,start = item
        while p.poll() is None or job.active():
            if time.monotonic()-start > 180:
                r['bounded_timeout'] = True
                ready_text = Path(r['stdout']).read_text(encoding='utf-8',errors='replace')
                server_scope = any(flag in r['command'] for flag in ('--server-gateway','--server-room-worker'))
                if allow_terminate and not server_scope and 'SERVER_GATEWAY_READY' not in ready_text and 'SERVER_ROOM_READY' not in ready_text:
                    job.k.TerminateJobObject(job.handle,125); p.wait(timeout=15)
                    r['forced_termination'] = True
                else:
                    r['preserved_unsaved_or_unknown_process'] = True
                    self.save()
                    raise RuntimeError('180s bound; do not kill READY unsaved/unknown: '+r['label'])
                break
            time.sleep(.03)
        code = p.wait(timeout=15)
        active = job.active()
        fout.close(); ferr.close()
        r.update(exit_code=code,exit_hex=f'0x{code & 0xffffffff:08X}',
                 seconds=round(time.monotonic()-start,6),active_owned_processes=active,
                 exited=active==0,stdout_sha256=sha(r['stdout']),stderr_sha256=sha(r['stderr']))
        r['log_resource_release'] = {str(path):job.file_release(path) for path in (Path(r['stdout']),Path(r['stderr']))}
        text = Path(r['stdout']).read_text(encoding='utf-8',errors='replace')+'\n'+Path(r['stderr']).read_text(encoding='utf-8',errors='replace')
        r['errors'] = [line for line in text.splitlines() if re.search(r'SCRIPT ERROR|SHADER ERROR|^\s*ERROR:',line)]
        job.close(); self.live.remove(item); self.save(); self.verify(r['label']+'-after')
        if code & 0xffffffff == 0xc0000005:
            self.state['verdict'] = 'FIRST_NATIVE_AV_STOP'; self.save()
            raise RuntimeError('first native AV; no continuation')
        return r,text

    def run(self,label,role,args,user_label=None,stdin=None):
        return self.finish(self.start(label,role,args,user_label,stdin),allow_terminate=True)

