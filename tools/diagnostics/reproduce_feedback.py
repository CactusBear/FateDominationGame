"""Run a trusted feedback archive in a disposable Godot profile."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SCENE = 'res://tools/diagnostics/reproduce_feedback.tscn'


def run(args):
    source = args.folder.resolve(strict=True)
    manifest = json.loads((source / 'reproduction.json').read_text(encoding='utf-8'))
    if not isinstance(manifest, dict) or manifest.get('schema') != 1:
        raise ValueError('无法识别复现清单')
    if manifest.get('available') is not True:
        raise ValueError(manifest.get('reason') or '缺少复现副本')
    archive = source / 'reproduction.fatesave'
    if archive.is_symlink() or archive.resolve(strict=True).parent != source:
        raise ValueError('复现文件必须位于反馈目录内')
    if ROOT.drive.lower() == 'c:':
        raise ValueError('请从非 C 盘的项目运行，确保临时资料不写入 C 盘')
    scratch = ROOT / '.scratch'
    if scratch.resolve() != scratch or scratch.is_symlink():
        raise ValueError('临时目录不能指向其他位置')
    scratch.mkdir(exist_ok=True)
    executable = shutil.which(args.godot)
    if not executable:
        raise ValueError('找不到 Godot，请用 --godot 指定可执行文件')
    # Windows 的 console 包装程序会启动同目录的引擎，直接运行引擎以使超时作用于实际进程。
    if os.name == 'nt' and executable.lower().endswith('_console.exe'):
        engine = executable[:-len('_console.exe')] + '.exe'
        if Path(engine).is_file():
            executable = engine
    with tempfile.TemporaryDirectory(prefix='repro-', dir=scratch) as folder:
        work = Path(folder)
        if work.resolve().drive.lower() == 'c:':
            raise ValueError('临时目录不能指向 C 盘')
        payload = archive.read_bytes()
        if hashlib.sha256(payload).hexdigest() != manifest.get('sha256'):
            raise ValueError('复现文件和清单摘要不一致')
        (work / 'input.fatesave').write_bytes(payload)
        env = dict(os.environ, APPDATA=folder, LOCALAPPDATA=folder, XDG_DATA_HOME=folder,
                   XDG_CONFIG_HOME=folder, XDG_CACHE_HOME=folder, HOME=folder,
                   TEMP=folder, TMP=folder, TMPDIR=folder)
        command = [executable, '--headless', '--path', str(ROOT), SCENE, '--',
                   work.as_posix(), args.mode, str(args.step if args.step is not None else -1)]
        process = subprocess.run(command, env=env, cwd=ROOT, timeout=args.timeout,
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        log = process.stdout.decode('utf-8', errors='replace')
        output = work / 'result.json'
        if 'ERROR:' in log or not output.exists():
            return {'ok': False, 'error': 'Godot 未完成复现', 'log': log[-3200:]}
        report = json.loads(output.read_text(encoding='utf-8'))
        expected_code = 0 if report.get('ok') else 1
        if process.returncode != expected_code:
            return {'ok': False, 'error': 'Godot 异常退出', 'code': process.returncode}
        report.update(feedback_id=manifest.get('id'), capture_gap=manifest.get('reason', ''))
        return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', type=Path, help='权威端私有反馈编号目录')
    parser.add_argument('--godot', default=os.environ.get('GODOT_BIN', 'godot'))
    parser.add_argument('--mode', choices=('list', 'restore', 'retry'), default='retry')
    parser.add_argument('--step', type=int, help='完整步骤序号，0 为初始状态')
    parser.add_argument('--timeout', type=int, default=120)
    args = parser.parse_args()
    try:
        if args.step is not None and (not 0 <= args.step <= 2**63-1 or args.mode == 'list'):
            raise ValueError('请为 restore 或 retry 指定非负步骤序号')
        if args.timeout <= 0:
            raise ValueError('超时时间必须为正数')
        report = run(args)
    except (ValueError, OSError, subprocess.SubprocessError) as exc:
        report = {'ok': False, 'error': str(exc)}
    sys.stdout.reconfigure(encoding='utf-8')
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 2 if report.get('equal') is False else (0 if report.get('ok') else 1)


if __name__ == '__main__':
    sys.exit(main())
