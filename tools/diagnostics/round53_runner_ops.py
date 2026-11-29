import hashlib
import json
from pathlib import Path
import re
import socket
import time
import zipfile
from round53_job import AUTH, NATIVE, inventory, safe, sha


class RunnerOpsMixin:
    def probe(self,role):
        label = role+'-native'
        r,text = self.run(label,role,['--quit-after','2','--script',NATIVE.as_posix(),'--',self.state['parent_manifest_sha256']])
        receipts = [json.loads(line.split(' ',1)[1]) for line in text.splitlines() if line.startswith('ROUND53_NATIVE ')]
        if r['exit_code'] != 0 or r['errors']:
            raise RuntimeError('native ClassDB probe engine failure: '+label)
        if len(receipts)!=1:
            self.state.setdefault('native_readbacks',{})[role] = {'ok':False,'status':'EXTERNAL_SCRIPT_NOT_EXECUTED','reason':'release ignores requested script/main-loop override; exit0 from official scene is not ClassDB proof','run':label}
            self.save()
            return
        if not receipts[0]['ok']:
            raise RuntimeError('native ClassDB registration failure: '+label)
        receipt = receipts[0]
        safe(receipt['user_root'])
        if not Path(receipt['user_root']).is_relative_to(self.root/'users'/label):
            raise RuntimeError('actual user root outside private E root')
        readback = Path(receipt['user_root'])/'round53-native-readback.json'
        if json.loads(readback.read_text()) != receipt: raise RuntimeError('native persisted readback mismatch')
        if receipt['cfg'].get('sha256') != self.parent['formal_configuration']['server_cfg_sha256'] or receipt['cfg'].get('enabled') is not True or receipt['cfg'].get('budget_sec') != 15 or receipt['pool'] != 20:
            raise RuntimeError('formal packaged cfg/pool mismatch')
        self.state.setdefault('native_readbacks',{})[role] = receipt
        self.save()

    def client(self):
        # The first client-native run timed out with no receipt. Never repeat it.
        if not any(r['label']=='client-native' for r in self.state['runs']):
            self.probe('client')
        else:
            self.state.setdefault('native_readbacks',{})['client'] = {'ok':False,'status':'FIRST_PROBE_NO_RECEIPT_NOT_RETRIED'}
        r,text = self.run('client-official-main','client',['--verbose','--fixed-fps','60','--quit-after','180'])
        produced = inventory(self.root/'users'/'client-official-main')
        r['actual_user_files'] = produced
        r['startup_ok'] = r['exit_code']==0 and not r['errors']
        self.state['client_official_main'] = {'ok':r['startup_ok'],'user_files':produced,
            'scene_chain_boundary':'official main entered; no synthetic scene or replacement --script; GUI interaction not covered'}
        self.save()
        if not r['startup_ok']: raise RuntimeError('official client startup failed')

    def ports(self):
        sockets = []
        result = []
        for _ in range(2):
            s = socket.socket(socket.AF_INET,socket.SOCK_DGRAM)
            s.bind(('127.0.0.1',0)); result.append(s.getsockname()[1]); sockets.append(s)
        for s in sockets:s.close()
        # Release -> production bind is a non-atomic handoff, never retried on error.
        return result

    def config(self,label,extension):
        base = self.root/'deployments'/label
        if base.exists():raise RuntimeError('deployment directory already owned by prior attempt; no overwrite/retry')
        base.mkdir(parents=True,exist_ok=False)
        ports = self.ports()
        cfg = {'roles':['game'],'port':ports[0],'bind_address':'127.0.0.1',
            'data_root':safe(self.parent['roles']['server']['package']+'/data').as_posix(),
            'storage_root':(base/'rooms').as_posix(),'identity_registry':'user://round53_players.json',
            'console_dir':(base/'console').as_posix(),'status_file':(base/'status.json').as_posix(),
            'internal_port_base':ports[1],'internal_port_count':1,
            'startup_seconds':30.0,'shutdown_seconds':30.0,'max_rooms':1,'max_clients':4,
            'p2p_signaling':False,'record_matches':True,'authority_host_mode':'dedicated',
            'transaction_log':True,'recovery_key_mismatch':'reject','recovery_inheritance':'host_select',
            'data':{'random_sim_enabled':True,'random_sim_budget_sec':15.0},'room_runtime':{},
            'broadcast_confirmation_capable':False,'temporary_cleanup':{'enabled':False},
            'heartbeat_publication':{}}
        path = base/('deployment.'+extension)
        if extension=='json':
            path.write_text(json.dumps(cfg,ensure_ascii=False),encoding='utf-8')
        else:
            lines = ['[server]']
            for key,value in cfg.items():
                if key=='data':continue
                lines.append(key+' = '+json.dumps(value,ensure_ascii=False))
            lines += ['','[data]','random_sim_enabled = true','random_sim_budget_sec = 15.0']
            path.write_text('\n'.join(lines)+'\n',encoding='utf-8')
        self.state.setdefault('deployments',{})[label] = {'config':str(path),'config_sha256':sha(path),'configuration':cfg,
            'system_udp_selection_non_atomic_handoff':ports}
        self.save()
        return cfg,path

    def console(self,label,cfg,command):
        r,text = self.run(label,'server',['--','--server-console',cfg['console_dir']],user_label='server-'+label.split('-')[0],stdin=command+'\nexit\n')
        responses = [json.loads(line.split(' ',1)[1]) for line in text.splitlines() if line.startswith('CONSOLE_RESULT ')]
        self.state.setdefault('console_receipts',{})[label] = {'command':command,'responses':responses}
        self.save()
        if r['exit_code']!=0 or r['errors'] or len(responses)!=1:raise RuntimeError('console failed: '+label)
        return responses[0]

    def wait_ready(self,item,cfg):
        p,job,_,_,r,start = item
        while time.monotonic()-start<30:
            status=Path(cfg['status_file'])
            if status.exists():
                report=json.loads(status.read_text())
                if report.get('ok') is not True or report.get('pid')!=p.pid:raise RuntimeError('READY status pid mismatch')
                r['ready_readback']=report; self.save();return
            if p.poll() is not None:
                result,text=self.finish(item)
                raise RuntimeError('server before READY: '+str(result['errors'] or result['exit_hex']))
            time.sleep(.03)
        raise RuntimeError('server no READY within unchanged 30s; no retry')

    def server(self):
        # Actual release --help has no script/scene/main-loop override capability.
        # Do not repeat an ignored fixture or substitute console-created room for RSA.
        self.state.setdefault('native_readbacks',{})['server'] = {'ok':False,'status':'BLOCKED_RELEASE_TEMPLATE_NO_SCRIPT_OVERRIDE','methods_readback':None}
        self.state['authenticated_room'] = {'ok':False,'status':'BLOCKED_RELEASE_TEMPLATE_NO_SCRIPT_OVERRIDE','reason':'cannot execute package-external RSA fixture in official release; no source/engine substitution'}
        self.save()
        for format_name in ('cfg','json'):
            cfg,path=self.config(format_name,format_name)
            item=self.start('server-'+format_name+'-deployment','server',['--verbose','--','--server-gateway','--config',path.as_posix()],user_label='server-'+format_name)
            self.wait_ready(item,cfg)
            status=self.console(format_name+'-status',cfg,'status')
            rooms=self.console(format_name+'-rooms',cfg,'rooms')
            if not status.get('ok') or not rooms.get('ok') or rooms.get('result') != []:
                raise RuntimeError('unexpected room/CLI state; preserve unsaved process')
            response=self.console(format_name+'-stop',cfg,'stop')
            if not response.get('ok'):raise RuntimeError('formal stop rejected')
            r,text=self.finish(item)
            if r['exit_code']!=0 or r['errors'] or r['active_owned_processes']!=0:
                raise RuntimeError('deployed server formal stop failed')
            deployment=self.state['deployments'][format_name]
            deployment['actual_ready']=r['ready_readback']
            deployment['stop_readback']={'exit_code':r['exit_code'],'errors':r['errors'],'active_owned_processes':r['active_owned_processes'],'log_resource_release':r['log_resource_release']}
            deployment['room_settings_lobby_save']='NOT_RUN_BLOCKED_EXTERNAL_SCRIPT'
            deployment['actual_user_files']=inventory(self.root/'users'/('server-'+format_name))
            self.save()
        self.state['verdict']='PARTIAL_CLIENT_OFFICIAL_SERVER_JSON_CFG_READY_STOP_NATIVE_RSA_BLOCKED'
        self.save()

    def userroles(self):
        # Existing package-internal production worker opt-in prints actual user root.
        # Invalid manifest is deliberate, bounded, and cannot initialize game rules.
        base=self.root/'user-receipts';base.mkdir(exist_ok=True)
        manifest=base/'not-an-array.json';manifest.write_text('{}',encoding='utf-8')
        for role in ('client','server'):
            report=base/(role+'-validation-rejection.json')
            data=Path(self.parent['roles'][role]['package'])/'data'
            r,text=self.run(role+'-official-user-worker',role,['--','--room-data-validation-worker',data.as_posix(),manifest.as_posix(),report.as_posix()])
            entries=[json.loads(line.split(' ',1)[1]) for line in text.splitlines() if line.startswith('ROOM_VALIDATION_USER_PROBE ')]
            if r['exit_code']!=1 or r['errors'] or len(entries)!=1:
                raise RuntimeError('production user-root role failed: '+role)
            receipt=entries[0];actual=safe(receipt['path'])
            expected=self.root/'users'/(role+'-official-user-worker')
            if not actual.is_relative_to(expected) or receipt['pid']!=r['pid'] or receipt['worker_pool_max_threads']!=20:
                raise RuntimeError('production user-root/pool readback mismatch')
            persisted=actual/('validation-probe-'+str(r['pid'])+'.json')
            if json.loads(persisted.read_text())!=receipt:
                raise RuntimeError('production persisted user readback mismatch')
            rejected=json.loads(report.read_text())
            if rejected.get('errors')!=['批准清单不是数组'] or rejected.get('ok') is not False:
                raise RuntimeError('unexpected validation negative cause')
            self.state.setdefault('production_user_readbacks',{})[role]={'receipt':receipt,'persisted_path':str(persisted),'sha256':sha(persisted),'negative_report':rejected,'boundary':'official built-in validation role only, not native ClassDB, gateway PID, or scene replacement'}
            self.save()

    def inspect(self):
        r,text = self.run('client-release-help','client',['--help'])
        self.state['release_cli_help'] = {'exit_code':r['exit_code'],'text':text,'script_override_status':'observed no auxiliary script execution; compile/config cause not yet asserted'}
        self.save()

    def negative(self):
        base=self.root/'negatives';base.mkdir(exist_ok=True)
        missing=base/'missing.json'
        r,text=self.run('server-missing-json','server',['--','--server-gateway','--config',missing.as_posix()])
        expected_json = ['ERROR: Parse JSON failed. Error at line 0: Unknown error getting token','ERROR: 服务端配置无效，CFG 只接受 server、data 与 relay 段']
        self.state['missing_json_contract']={'exit_code':r['exit_code'],'errors':r['errors'],
            'contract_matched':r['exit_code']==1 and r['errors']==expected_json and 'SERVER_GATEWAY_READY' not in text,
            'note':'exact unreadable JSON rejection: exit1 plus both known diagnostics, no READY'}
        cfg,path=self.config('missing-root','json')
        cfg.pop('data_root');path.write_text(json.dumps(cfg),encoding='utf-8')
        r,text=self.run('server-missing-approved-root','server',['--','--server-gateway','--config',path.as_posix()])
        self.state['missing_root_contract']={'exit_code':r['exit_code'],'errors':r['errors'],
            'contract_matched':r['exit_code']==1 and r['errors']==['ERROR: 必须显式声明 port；游戏服务还需 data_root、storage_root'] and 'SERVER_GATEWAY_READY' not in text,
            'note':'actual declared CLI requires explicit data_root/storage_root, exact exit1 and single reason'}
        self.state['deployments']['missing-root']['configuration']=cfg
        self.state['deployments']['missing-root']['config_sha256']=sha(path)
        self.save()
        if not self.state['missing_root_contract']['contract_matched'] or not self.state['missing_json_contract']['contract_matched']:
            raise RuntimeError('negative rejection does not match declared cause/exit')

    def audit(self):
        self.verify('audit-final')
        checks=[]
        for r in self.state['runs']:
            if r.get('external_terminal_timeout'):
                checks.append({'label':r['label'],'status':'EXTERNAL_TIMEOUT_NO_NORMAL_EXIT_PROOF'})
                continue
            for stream in ('stdout','stderr'):
                if sha(r[stream])!=r[stream+'_sha256']:raise RuntimeError('changed runtime log')
            if r.get('active_owned_processes')!=0 or not r.get('exited'):
                raise RuntimeError('runtime root/Job not exited')
            checks.append({'label':r['label'],'exit':r['exit_code'],'job_active':0})
        cases=[('missing_json_contract','server-missing-json',['ERROR: Parse JSON failed. Error at line 0: Unknown error getting token','ERROR: 服务端配置无效，CFG 只接受 server、data 与 relay 段']),('missing_root_contract','server-missing-approved-root',['ERROR: 必须显式声明 port；游戏服务还需 data_root、storage_root'])]
        for key,label,expected in cases:
            r=next(r for r in self.state['runs'] if r['label']==label)
            raw=Path(r['stdout']).read_text(encoding='utf-8',errors='replace')+'\n'+Path(r['stderr']).read_text(encoding='utf-8',errors='replace')
            ok=r['exit_code']==1 and r['errors']==expected and 'SERVER_GATEWAY_READY' not in raw
            self.state[key]['contract_matched']=ok
            if not ok:raise RuntimeError('exact negative contract mismatch')
        native=self.state['runs'][0]
        native['stdout_sha256']=sha(native['stdout']);native['stderr_sha256']=sha(native['stderr'])
        self.state['tool_hashes']={p.name:sha(p) for p in (Path(__file__),NATIVE,AUTH)}
        self.state['audit']={'actual_runs':len(checks),'runs':checks,'complete_runtime_green':False,'first_probe_normal_exit_not_proven':True,'no_retry_of_first_probe':True}
        self.save()

    def archive(self):
        if self.live:raise RuntimeError('cannot archive/reclaim while owned processes unresolved')
        self.verify('final')
        members=[p for p in self.root.rglob('*') if p.is_file() and p.name not in ('runtime.json','runtime.tmp','runtime-evidence.zip')]
        target=self.root/'runtime-evidence.zip'
        expected={p.relative_to(self.root).as_posix():sha(p) for p in members}
        with zipfile.ZipFile(target,'w',zipfile.ZIP_DEFLATED) as z:
            for p in members:z.write(p,p.relative_to(self.root).as_posix())
        with zipfile.ZipFile(target) as z:
            if z.testzip() is not None:raise RuntimeError('archive CRC failed')
            actual={name:hashlib.sha256(z.read(name)).hexdigest() for name in z.namelist()}
        if expected!=actual:raise RuntimeError('archive per-file sha mismatch')
        self.state['archive']={'path':str(target),'sha256':sha(target),'files':expected,'verified':True,
            'cleanup':'no candidate copy created; identity/save/user roots retained; no user junction or path edits'}
        self.save()

