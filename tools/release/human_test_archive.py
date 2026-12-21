"""Human-test-only diagnostics opt-in and exact archive verification."""
import hashlib
from pathlib import Path
import zipfile


class CandidateError(ValueError):
    pass


MARKER = 'server/human-test-feedback.flag'
NOTICE = 'Human test only. Private match diagnostics enabled. Do not share private room files.\n'.encode()


def enable_feedback(root, roles):
    if 'server' in roles:
        with (root / MARKER).open('xb') as target:
            target.write(NOTICE)


def verify_feedback(archive, roles, expected_names):
    if 'server' in roles:
        expected_names.add(MARKER)
        if MARKER not in archive.namelist() or archive.read(MARKER) != NOTICE:
            raise CandidateError('ZIP_FEEDBACK_MARKER_MISMATCH')


def zip_and_verify(root: Path, zip_path: Path, expected_files: dict[str, str]):
    if zip_path.exists():
        raise CandidateError('FRESH_ZIP_REQUIRED')
    with zipfile.ZipFile(zip_path, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
        for rel in sorted(expected_files):
            archive.write(root / Path(rel), rel)
    with zipfile.ZipFile(zip_path, 'r') as archive:
        if sorted(archive.namelist()) != sorted(expected_files):
            raise CandidateError('ZIP_MEMBER_SET_MISMATCH')
        for rel, digest in expected_files.items():
            if hashlib.sha256(archive.read(rel)).hexdigest() != digest:
                raise CandidateError('ZIP_MEMBER_HASH_MISMATCH: ' + rel)
    with zip_path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()
