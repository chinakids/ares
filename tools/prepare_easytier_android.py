"""Build missing default Android EasyTier inputs and verify the three ABIs."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ABIS = ('arm64-v8a', 'armeabi-v7a', 'x86_64')
ROOT = Path(__file__).resolve().parents[1]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def verify_inputs(root=ROOT):
    lock_path = root / 'native/easytier/android-artifacts.lock.json'
    libraries = {}
    for abi in ABIS:
        path = root / 'native/easytier/build/android' / abi / 'libares_easytier.so'
        if not path.is_file() or path.stat().st_size == 0:
            raise ValueError(f'Missing generated {abi} EasyTier library: {path}')
        libraries[abi] = {'sha256': sha(path), 'bytes': path.stat().st_size}
    if lock_path.is_file():
        lock = json.loads(lock_path.read_text())
        for abi, record in lock.get('libraries', {}).items():
            if abi in libraries and libraries[abi]['sha256'] != record['sha256']:
                raise ValueError(f'Stale EasyTier library for {abi}; rebuild or refresh the lock')
    return {'libraries': libraries}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--ndk', type=Path, required=True)
    p.add_argument('--refresh-lock', action='store_true')
    args = p.parse_args()
    paths = [ROOT / 'native/easytier/build/android' / abi / 'libares_easytier.so' for abi in ABIS]
    if not all(path.is_file() for path in paths):
        subprocess.run(
            ['sh', str(ROOT / 'scripts/build_easytier_android.sh'), '--ndk', str(args.ndk),
             '--output', str(ROOT / 'native/easytier/build/android')],
            cwd=ROOT, check=True, timeout=1800,
        )
    result = verify_inputs()
    if args.refresh_lock:
        (ROOT / 'native/easytier/android-artifacts.lock.json').write_text(
            json.dumps(result, indent=2) + '\n')
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    sys.exit(main())
