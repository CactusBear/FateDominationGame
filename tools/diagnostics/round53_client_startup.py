import json
from pathlib import Path
import re
from round53_job import safe, sha, startup_checks, startup_identity
from round53_runner_base import Runner


class ClientStartupRunner(Runner):
    """G05 path adapter only; Runner owns process launch, Job and 180s budget."""
    def __init__(self, root, manifest, manifest_sha256, old_artifact=False):
        self.root = safe(root)
        approved = safe('E:/Hermes/cache-store/cache/scratch')
        if self.root == approved or not self.root.is_relative_to(approved):
            raise ValueError('explicit private child of approved E scratch required')
        self.manifest = safe(manifest)
        if not re.fullmatch('[0-9a-f]{64}', manifest_sha256 or '') or sha(self.manifest) != manifest_sha256:
            raise ValueError('CLIENT_STARTUP_MANIFEST_HASH_MISMATCH')
        self.parent = json.loads(self.manifest.read_text(encoding='utf-8'))
        self.identity = startup_identity(self.parent)
        self.source = safe(self.parent['source'])
        self.package = safe(self.parent['roles']['client']['package'])
        if self.root.is_relative_to(self.source) or self.root.is_relative_to(self.package):
            raise ValueError('CLIENT_STARTUP_READONLY_SOURCE_PACKAGE_REQUIRED')
        # Fresh owned directory is the no-retry boundary, including native crashes.
        self.root.mkdir(parents=True, exist_ok=False)
        self.mpath = self.root / 'runtime.json'
        self.live = []
        self.state = {'owner': 'round53-client-startup', 'schema': 'round53-client-startup-v1',
            'root': self.root.as_posix(), 'stage': 'client-startup',
            'artifact_manifest': self.manifest.as_posix(),
            'artifact_manifest_sha256': manifest_sha256, 'parent_manifest_sha256': manifest_sha256,
            'identity': self.identity, 'old_artifact': bool(old_artifact), 'nonfinal': True,
            'classification': 'STARTUP_ONLY_NOT_FINAL', 'runs': [],
            'tool_sha256': sha(__file__),
            'stages': {'client-startup': {'status': 'NOTRUN'}},
            'not_covered': ['GUI', 'two-client-network', 'save', 'recovery', 'cross-machine',
                            'native-ClassDB-method-readback'], 'source_observations': {}}
        self.save()

    def verify(self, label):
        from tools.release.round56_three_role_freeze import validate_artifact, current_inventory
        if sha(self.manifest) != self.state['artifact_manifest_sha256']:
            raise ValueError('CLIENT_STARTUP_MANIFEST_DRIFT')
        validate_artifact('client', self.parent['roles']['client'])
        self.state.setdefault('package_verifications', {})[label] = {
            'manifest_sha256': self.state['artifact_manifest_sha256'],
            'exact_client_package_verified': True, **self.identity}
        current = current_inventory(self.source)
        actual = current['source_files']; frozen = self.parent['source_files']
        differences = {'added': sorted(set(actual) - set(frozen)),
                       'removed': sorted(set(frozen) - set(actual)),
                       'changed': {k: {'frozen': frozen[k], 'current': actual[k]}
                                   for k in frozen if k in actual and frozen[k] != actual[k]}}
        self.state['source_observations'][label] = {
            'current_source_fingerprint': current['source_fingerprint'],
            'frozen_source_fingerprint': self.identity['source_fingerprint'],
            'matches_artifact': actual == frozen, 'differences': differences}
        self.save()
        if actual != frozen and not self.state['old_artifact']:
            raise ValueError('CLIENT_STARTUP_CURRENT_SOURCE_MISMATCH_USE_EXPLICIT_OLD_ARTIFACT')

    def environment(self, label):
        env = Runner.environment(self, label)
        self.state['isolated_environment'] = {key: env[key] for key in
            ('APPDATA', 'LOCALAPPDATA', 'TEMP', 'TMP', 'TMPDIR')}
        self.save()
        return env

    def command(self, role, args):
        if role != 'client' or any(flag in args for flag in
                ('--', '--script', '--path', '--scene', '--main-pack', '--editor',
                 '--server-gateway', '--server-room-worker')):
            raise ValueError('CLIENT_STARTUP_ONLY_OFFICIAL_HEADLESS_MAIN')
        # Official template loads its manifest-verified adjacent same-stem PCK.
        # --main-pack is a forbidden path override in shipped release templates.
        return Runner.command(self, role, args)

    def client_startup(self):
        if self.state['runs'] or self.state.get('startup_attempted'):
            raise RuntimeError('CLIENT_STARTUP_NO_RETRY')
        self.state['startup_attempted'] = True; self.save()
        failure = None
        item = None
        try:
            item = self.start('client-startup', 'client',
                              ['--verbose', '--fixed-fps', '60', '--quit-after', '180'])
            # Unknown descendants/unsaved workers are preserved on timeout, never killed.
            self.finish(item, allow_terminate=False)
        except Exception as error:
            failure = str(error)
        logs = {}; evidence = {}
        record = self.state['runs'][0] if self.state['runs'] else {}
        for stream in ('stdout', 'stderr', 'engine'):
            path = self.root / 'logs' / ('client-startup.' + stream + '.log')
            if path.is_file():
                logs[stream] = path.read_text(encoding='utf-8', errors='replace')
                evidence[stream] = {'path': path.as_posix(), 'sha256': sha(path)}
                if item is not None and record.get('exited'):
                    record.setdefault('log_resource_release', {})[str(path)] = item[1].file_release(path)
        checks = startup_checks(record, logs)
        checks['package_verified_before_and_after'] = all(
            self.state.get('package_verifications', {}).get('client-startup-' + suffix,
                {}).get('exact_client_package_verified') is True for suffix in ('before', 'after'))
        checks['source_identity_recorded_before_and_after'] = all(
            'client-startup-' + suffix in self.state['source_observations'] for suffix in ('before', 'after'))
        checks['runner_completed_without_exception'] = failure is None
        ok = all(checks.values())
        self.state['stages']['client-startup'] = {'status': 'PASS' if ok else 'FAIL',
            'exit_code': record.get('exit_code'), 'checks': checks, 'logs': evidence,
            'first_cause': failure, 'scope': 'official exported client headless startup/normal quit only'}
        self.state['exit_code'] = 0 if ok else 1
        self.state['source_bound_run'] = {
            'artifact_manifest_sha256': self.state['artifact_manifest_sha256'], **self.identity,
            'native_files': self.parent['roles']['client'].get('native_files', {}),
            'pid': record.get('pid'), 'active_owned_processes': record.get('active_owned_processes')}
        if record.get('exit_code', 0) & 0xffffffff >= 0x80000000:
            self.state['classification'] = 'FIRST_NATIVE_CRASH_STOP_NONFINAL'
        self.save()
        if not ok:
            raise RuntimeError(failure or 'CLIENT_STARTUP_CHECKS_FAILED')
        return self.state


def validate_client_startup_receipt(receipt, artifact_manifest, artifact_manifest_sha256,
                                    require_current=False):
    """Read-only PASS consumption; no launch. Old proof cannot enter current gate."""
    from tools.release.round56_three_role_freeze import validate_artifact
    manifest = safe(artifact_manifest)
    if (not re.fullmatch('[0-9a-f]{64}', artifact_manifest_sha256 or '')
            or sha(manifest) != artifact_manifest_sha256):
        raise ValueError('CLIENT_STARTUP_MANIFEST_HASH_MISMATCH')
    document = json.loads(manifest.read_text(encoding='utf-8'))
    identity = startup_identity(document)
    if (receipt.get('schema') != 'round53-client-startup-v1'
            or receipt.get('stage') != 'client-startup'
            or receipt.get('nonfinal') is not True
            or type(receipt.get('old_artifact')) is not bool
            or receipt.get('classification') != 'STARTUP_ONLY_NOT_FINAL'
            or set(receipt.get('stages', {})) != {'client-startup'}):
        raise ValueError('CLIENT_STARTUP_RECEIPT_SCOPE_MISMATCH')
    if (safe(receipt['artifact_manifest']) != manifest
            or receipt.get('artifact_manifest_sha256') != artifact_manifest_sha256
            or receipt.get('identity') != identity):
        raise ValueError('CLIENT_STARTUP_RECEIPT_IDENTITY_MISMATCH')
    root = safe(receipt['root'])
    approved = safe('E:/Hermes/cache-store/cache/scratch')
    if root == approved or not root.is_relative_to(approved):
        raise ValueError('CLIENT_STARTUP_RECEIPT_ROOT_MISMATCH')
    stage = receipt['stages']['client-startup']
    runs = receipt.get('runs', [])
    if (stage.get('status') != 'PASS' or stage.get('exit_code') != 0
            or receipt.get('exit_code') != 0 or len(runs) != 1):
        raise ValueError('CLIENT_STARTUP_PASS_PROOF_REQUIRED')
    record = runs[0]
    if (record.get('label') != 'client-startup' or record.get('role') != 'client'
            or not isinstance(record.get('pid'), int) or record['pid'] <= 0
            or record.get('timeout_seconds') != 180):
        raise ValueError('CLIENT_STARTUP_EXACT_RUN_REQUIRED')
    adapter = ClientStartupRunner.__new__(ClientStartupRunner)
    adapter.parent = document; adapter.identity = identity
    adapter.package = safe(document['roles']['client']['package'])
    expected_command = adapter.command('client', ['--verbose', '--fixed-fps', '60',
        '--quit-after', '180', '--log-file', str(root / 'logs/client-startup.engine.log')])
    if (record.get('command') != expected_command
            or safe(record['env_root']) != root / 'users/client-startup/appdata'):
        raise ValueError('CLIENT_STARTUP_COMMAND_OR_USER_ROOT_MISMATCH')
    bound = {'artifact_manifest_sha256': artifact_manifest_sha256, **identity,
             'native_files': document['roles']['client'].get('native_files', {}),
             'pid': record['pid'], 'active_owned_processes': 0}
    if receipt.get('source_bound_run') != bound:
        raise ValueError('CLIENT_STARTUP_SOURCE_BOUND_RUN_MISMATCH')
    expected_env = {key: (root / 'users/client-startup' / sub).as_posix() for key, sub in
        [('APPDATA', 'appdata'), ('LOCALAPPDATA', 'localappdata'),
         ('TEMP', 'tmp'), ('TMP', 'tmp'), ('TMPDIR', 'tmp')]}
    if receipt.get('isolated_environment') != expected_env:
        raise ValueError('CLIENT_STARTUP_ISOLATED_ENVIRONMENT_MISMATCH')
    logs = {}
    if set(stage.get('logs', {})) != {'stdout', 'stderr', 'engine'}:
        raise ValueError('CLIENT_STARTUP_THREE_LOGS_REQUIRED')
    for stream, entry in stage['logs'].items():
        path = safe(entry['path'])
        if path != root / 'logs' / ('client-startup.' + stream + '.log') or sha(path) != entry['sha256']:
            raise ValueError('CLIENT_STARTUP_LOG_HASH_MISMATCH')
        logs[stream] = path.read_text(encoding='utf-8', errors='replace')
    checks = startup_checks(record, logs)
    matches_current = True
    for suffix in ('before', 'after'):
        label = 'client-startup-' + suffix
        package = receipt.get('package_verifications', {}).get(label, {})
        source = receipt.get('source_observations', {}).get(label, {})
        if (package.get('exact_client_package_verified') is not True
                or package.get('manifest_sha256') != artifact_manifest_sha256
                or any(package.get(k) != v for k, v in identity.items())
                or source.get('frozen_source_fingerprint') != identity['source_fingerprint']
                or not re.fullmatch('[0-9a-f]{64}', source.get('current_source_fingerprint', ''))):
            raise ValueError('CLIENT_STARTUP_PRE_POST_IDENTITY_REQUIRED')
        matches_current &= (source.get('matches_artifact') is True
            and source['current_source_fingerprint'] == identity['source_fingerprint']
            and source.get('differences') == {'added': [], 'removed': [], 'changed': {}})
    checks.update(package_verified_before_and_after=True,
                  source_identity_recorded_before_and_after=True,
                  runner_completed_without_exception=stage.get('first_cause') is None)
    if stage.get('checks') != checks or not all(checks.values()):
        raise ValueError('CLIENT_STARTUP_CHECK_READBACK_MISMATCH')
    validate_artifact('client', document['roles']['client'])
    eligible = not receipt['old_artifact'] and matches_current
    if require_current and not eligible:
        raise ValueError('CLIENT_STARTUP_OLD_OR_SOURCE_DRIFT_NONFINAL')
    return {'stage': 'client-startup', 'status': 'PASS', 'nonfinal': True,
            'old_artifact': receipt['old_artifact'], 'eligible_for_current_candidate': eligible,
            'source_fingerprint': identity['source_fingerprint'], 'job_active': 0,
            'artifact_manifest_sha256': artifact_manifest_sha256}


def run_client_startup(root, artifact_manifest, artifact_manifest_sha256, old_artifact=False):
    """Single real EXE attempt. Return persisted PASS/FAIL; never retry after failure."""
    runner = ClientStartupRunner(root, artifact_manifest, artifact_manifest_sha256, old_artifact)
    try:
        runner.client_startup()
    except Exception as error:
        runner.state.setdefault('failures', []).append({'phase': 'client-startup', 'first_cause': str(error)})
        runner.state['exit_code'] = 1
        runner.save()
    return runner.state


