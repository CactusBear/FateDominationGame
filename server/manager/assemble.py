"""Assemble a Windows server with its management UI from an audited Godot server ZIP."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
SOURCES = ['ConfigDocument.cs', 'ManagedGateway.cs', 'ManagerWindow.cs', 'ServerEntry.cs']
GUIDE = 'Windows服务端使用指南.md'
ICON = HERE.parents[1] / 'assets' / 'fate-icon-red.ico'


def assemble(source, expected, destination):
    with source.open('rb') as src, tempfile.TemporaryDirectory() as tmp:
        if hashlib.file_digest(src, 'sha256').hexdigest() != expected.lower():
            raise ValueError('Input server ZIP digest mismatch')
        src.seek(0)
        stage = Path(tmp)
        compiler = Path(os.environ['WINDIR']) / 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
        for name, flags in [('FateServer.exe', ['/target:winexe']), ('FateServer.console.exe', ['/target:exe', '/define:CONSOLE_ENTRY'])]:
            subprocess.run([str(compiler), '/nologo', '/codepage:65001', '/optimize+', '/platform:x64', *flags,
                            '/win32icon:' + str(ICON),
                            '/r:System.Drawing.dll', '/r:System.Windows.Forms.dll', '/r:System.Web.Extensions.dll',
                            '/out:' + str(stage / name), *(str(HERE / f) for f in SOURCES)], check=True)
        with zipfile.ZipFile(src) as original:
            names = original.namelist()
            if not {'FateServer.exe', 'FateServer.pck', 'server.cfg'}.issubset(names) or 'FateServer.bin' in names or GUIDE in names:
                raise ValueError('Expected a stock Windows server ZIP')
            if len(set(n.casefold() for n in names)) != len(names):
                raise ValueError('Duplicate archive paths')
            archive = stage / 'integrated.zip'
            with zipfile.ZipFile(archive, 'x', zipfile.ZIP_DEFLATED, compresslevel=6) as out:
                for item in original.infolist():
                    if item.filename == 'FateServer.console.exe': continue
                    path = 'FateServer.bin' if item.filename == 'FateServer.exe' else item.filename
                    with original.open(item) as reader, out.open(path, 'w') as writer:
                        shutil.copyfileobj(reader, writer)
                for name in ['FateServer.exe', 'FateServer.console.exe']: out.write(stage / name, name)
                out.write(HERE.parents[1] / 'docs' / GUIDE, GUIDE)
            with zipfile.ZipFile(archive) as result:
                if result.testzip() is not None: raise ValueError('ZIP verification failed')
            destination.parent.mkdir(parents=True, exist_ok=True)
            with archive.open('rb') as reader, destination.open('xb') as writer:
                shutil.copyfileobj(reader, writer)


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('server_zip', type=Path)
    cli.add_argument('sha256')
    cli.add_argument('output_zip', type=Path)
    args = cli.parse_args()
    assemble(args.server_zip, args.sha256, args.output_zip)
