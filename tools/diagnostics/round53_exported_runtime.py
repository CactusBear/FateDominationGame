"""Independent, read-only exported-artifact validation; no source/project overrides.

G05 stable caller API (round56 client-startup owner consumes; do not copy a runner):
    receipt = run_client_startup(root, artifact_manifest, artifact_manifest_sha256,
                                 old_artifact=False)
    validated = validate_client_startup_receipt(receipt, artifact_manifest,
                         artifact_manifest_sha256, require_current=True)
Run only once in a new private E scratch child. Return is the persisted runtime.json
object, including FAIL/native-crash evidence; invalid initial paths/manifest raise.
CLI: python -B -m tools.diagnostics.round53_exported_runtime client-startup
     --root <new-E-scratch-child> --manifest <exact-manifest>
     --manifest-sha256 <sha256> [--old-artifact]
No export, editor, external script/scene, server deployment, or warm retry occurs.
Use only engine flags; default adjacent same-stem PCK loading is mandatory:
--main-pack is NOT allowed (shipped template has path overrides disabled).

Receipt schema = 'round53-client-startup-v1', stage = 'client-startup'.
Only stages['client-startup'] may be PASS/FAIL/NOTRUN. Its exit_code is the real
EXE exit; top-level exit_code is runner success (0/1). runs[0] supplies command,
pid, job_attached_before_resume, active_owned_processes (0 is actual Job query),
exit_code/exit_hex, logs and release proofs. source_bound_run binds manifest SHA,
frozen source_fingerprint, exact EXE/PCK SHA, native_files SHA map, PID and Job0.
source_observations holds pre/post current production closure SHA and exact drift.
The stage logs bind stdout/stderr/engine paths+SHA and checks re-scan full content.
isolated_environment explicitly records APPDATA/LOCALAPPDATA/TEMP/TMP/TMPDIR.
old_artifact=True is evidence-only: validator(require_current=True) MUST reject it.
nonfinal=True always; even a current startup PASS never covers GUI, two clients,
authentication, save/recovery, worker capability readback, or release approval.
This is not a phase-runformal receipt. Consumer wires just its startup stage.
Consumer pins receipt file SHA before loading and preserves original failures;
validate_client_startup_receipt rechecks package/manifest/log hashes, command and
scope without spawning anything. Reuse old runtime.json; NEVER rerun that EXE.

Only this runner's E root is writable. Each root starts suspended and is assigned
before execution to a private Windows Job. A READY unsaved server is never killed
by closing its Job. Console stop/save receipts precede any resource-release claim.
"""
import argparse
import json
from pathlib import Path

from round53_client_startup import (
    ClientStartupRunner,
    run_client_startup,
    validate_client_startup_receipt,
)
from round53_job import (
    AUTH,
    MANIFEST,
    NATIVE,
    REPO,
    Job,
    inventory,
    safe,
    sha,
    startup_checks,
    startup_identity,
)
from round53_runner_base import Runner


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('phase',choices=['client','server','negative','archive','inspect','userroles','audit','client-startup'])
    parser.add_argument('--root',required=True)
    parser.add_argument('--manifest', type=Path)
    parser.add_argument('--manifest-sha256')
    parser.add_argument('--old-artifact', action='store_true')
    args=parser.parse_args()
    if args.phase == 'client-startup':
        if args.manifest is None or args.manifest_sha256 is None:
            parser.error('client-startup requires --manifest and --manifest-sha256')
        try:
            receipt = run_client_startup(args.root, args.manifest, args.manifest_sha256, args.old_artifact)
        except Exception as error:
            print(json.dumps({'ok': False, 'error': str(error), 'phase': args.phase}, ensure_ascii=False))
            return 1
        print(json.dumps({'ok': receipt['exit_code'] == 0, 'phase': args.phase,
            'manifest': str(Path(args.root) / 'runtime.json'), 'old_artifact': receipt['old_artifact'],
            'nonfinal': True, 'status': receipt['stages']['client-startup']['status']}, ensure_ascii=False))
        return receipt['exit_code']
    if args.manifest is not None or args.manifest_sha256 is not None or args.old_artifact:
        parser.error('explicit manifest/old-artifact options are only for client-startup')
    runner=Runner(args.root)
    try:
        getattr(runner,args.phase)()
    except Exception as e:
        runner.state.setdefault('failures',[]).append({'phase':args.phase,'first_cause':str(e)})
        runner.save()
        print(json.dumps({'ok':False,'error':str(e),'manifest':str(runner.mpath)},ensure_ascii=False))
        return 1
    print(json.dumps({'ok':True,'phase':args.phase,'manifest':str(runner.mpath)},ensure_ascii=False))
    return 0


if __name__=='__main__':
    raise SystemExit(main())
