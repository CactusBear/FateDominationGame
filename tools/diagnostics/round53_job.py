import ctypes
from ctypes import wintypes as w
import hashlib
import json
from pathlib import Path
import re
import stat

REPO = Path(__file__).resolve().parents[2]
MANIFEST = Path('E:/FateCandidates/round52-current-roles-20261010-sa1/manifest.json')
NATIVE = REPO / 'tools/diagnostics/round53_native_readback.gd'
AUTH = REPO / 'tools/diagnostics/round53_authenticated_client.gd'


def sha(p):
    with Path(p).open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def safe(p):
    p = Path(p).absolute()
    for parent in (p, *p.parents):
        if parent.exists() or parent.is_symlink():
            s = parent.lstat()
            if stat.S_ISLNK(s.st_mode) or getattr(s, 'st_file_attributes', 0) & 0x400:
                raise ValueError('reparse/link refused: ' + str(parent))
    if p.resolve().drive.upper() != 'E:':
        raise ValueError('physical E path required: ' + str(p))
    return p


def inventory(root):
    return {p.relative_to(root).as_posix(): sha(safe(p))
            for p in sorted(root.rglob('*')) if p.is_file()}


def startup_identity(document):
    """Bind the exact paired EXE/PCK to round56's frozen source hash map."""
    from tools.release.round56_three_role_freeze import digest_map, fingerprint
    source = digest_map(document['source_files'])
    fp = fingerprint(source)
    row = document['roles']['client']
    if document.get('source_fingerprint') != fp or row.get('source_fingerprint') != fp:
        raise ValueError('CLIENT_STARTUP_SOURCE_BINDING_MISMATCH')
    declaration = row.get('declaration', {})
    exe = declaration.get('executable', '')
    if (declaration.get('role') != 'client' or declaration.get('platform') != 'windows'
            or not exe or Path(exe).name != exe or not exe.endswith('.exe')):
        raise ValueError('CLIENT_STARTUP_EXACT_WINDOWS_EXE_REQUIRED')
    files = digest_map(row['package_files'])
    pck = Path(exe).with_suffix('.pck').name
    if exe not in files or pck not in files:
        raise ValueError('CLIENT_STARTUP_EXACT_EXE_PCK_REQUIRED')
    return {'source_fingerprint': fp, 'executable': exe, 'pck': pck,
            'exe_sha256': files[exe], 'pck_sha256': files[pck]}


def startup_checks(record, logs):
    """Fail closed: exit0/banner alone cannot attest main resource loading."""
    text = '\n'.join(logs.values())
    errors = re.search(r'SCRIPT ERROR|SHADER ERROR|^\s*(?:ERROR|FATAL):|'
                       r'(?:GDExtension|dynamic library|DLL)[^\n]*(?:not found|failed|cannot|could not)',
                       text, re.IGNORECASE | re.MULTILINE)
    normal = (record.get('exit_code') == 0 and record.get('exited') is True
              and record.get('active_owned_processes') == 0
              and not any(record.get(k) for k in ('forced_termination', 'bounded_timeout',
                          'preserved_unsaved_or_unknown_process', 'external_terminal_timeout')))
    releases = record.get('log_resource_release', {})
    return {'normal_exit': normal,
            'private_job_exited': record.get('job_attached_before_resume') is True
                                  and record.get('active_owned_processes') == 0,
            'logs_released': bool(releases) and all(v.get('exclusive_read') is True for v in releases.values()),
            'engine_log_present': bool(logs.get('engine')),
            'engine_banner': 'Godot Engine v' in text,
            'official_main_load_observed': bool(re.search(
                r'Loading resource: res://assets/scenes/main_menu/opening_background\.(?:tscn|scn)|'
                r"^Completed load for: 'res://assets/scenes/main_menu/opening_background\.(?:tscn|scn)'"
                r"(?: remapped 'res://[^'\r\n]+')? at thread -?\d+[ \t]*\r?$",
                text, re.MULTILINE)),
            'no_loader_or_script_errors': errors is None and not record.get('errors')}


class Job:
    def __init__(self):
        self.k = ctypes.WinDLL('kernel32', use_last_error=True)
        for name, args, result in [
            ('CreateJobObjectW',[w.LPVOID,w.LPCWSTR],w.HANDLE),
            ('AssignProcessToJobObject',[w.HANDLE,w.HANDLE],w.BOOL),
            ('SetInformationJobObject',[w.HANDLE,ctypes.c_int,w.LPVOID,w.DWORD],w.BOOL),
            ('QueryInformationJobObject',[w.HANDLE,ctypes.c_int,w.LPVOID,w.DWORD,w.LPVOID],w.BOOL),
            ('TerminateJobObject',[w.HANDLE,w.UINT],w.BOOL),
            ('CloseHandle',[w.HANDLE],w.BOOL),
            ('CreateFileW',[w.LPCWSTR,w.DWORD,w.DWORD,w.LPVOID,w.DWORD,w.DWORD,w.HANDLE],w.HANDLE),
        ]:
            fn = getattr(self.k,name); fn.argtypes = args; fn.restype = result
        self.handle = self.k.CreateJobObjectW(None,None)
        if not self.handle: raise ctypes.WinError(ctypes.get_last_error())
        # No KILL_ON_JOB_CLOSE: an unsaved READY process must survive runner failure.

    def attach(self,p):
        if not self.k.AssignProcessToJobObject(self.handle,int(p._handle)):
            raise ctypes.WinError(ctypes.get_last_error())
        resume = ctypes.WinDLL('ntdll').NtResumeProcess
        resume.argtypes = [w.HANDLE]; resume.restype = ctypes.c_long
        if resume(int(p._handle)) != 0: raise RuntimeError('owned root resume failed')

    def active(self):
        class Accounting(ctypes.Structure):
            _fields_ = [('times',ctypes.c_int64 * 4),('faults',w.DWORD),
                        ('total',w.DWORD),('active',w.DWORD),('terminated',w.DWORD)]
        a = Accounting()
        if not self.k.QueryInformationJobObject(self.handle,1,ctypes.byref(a),ctypes.sizeof(a),None):
            raise ctypes.WinError(ctypes.get_last_error())
        return a.active

    def file_release(self,path):
        h = self.k.CreateFileW(str(path),0x80000000,0,None,3,0x80,None)
        if h == ctypes.c_void_p(-1).value:
            return {'exclusive_read':False,'error':ctypes.get_last_error()}
        self.k.CloseHandle(h)
        return {'exclusive_read':True}

    def close(self):
        self.k.CloseHandle(self.handle)


