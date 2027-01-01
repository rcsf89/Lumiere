#!/usr/bin/env python3
"""Run the known synthetic, portable native Lumière policy fixtures.

This is NOT a Windows build, an app startup, or a full Swift test. It does not
open a desktop, microphone, account, credentials, or network connection. It
compiles an explicit allowlist into a disposable temporary directory and runs
only those standalone fixtures. Every command has a deadline. JSON output can
be saved with a candidate's SHA-256 manifest for comparison.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
# (path, executable) -- syntax-only fixtures have static_asserts, no main.
FIXTURES = (
    ('Tests/Fixtures/hold_to_talk_fixture.cpp', True),
    ('Tests/Fixtures/local_ptt_session_fixture.cpp', True),
    ('Tests/Fixtures/r9_capsule_gesture_fixture.cpp', True),
    ('Tests/Fixtures/r11_reply_latency.cpp', True),
    ('Tests/Fixtures/r13_motion_fixture.cpp', True),
    ('Tests/Fixtures/r14_themes_fixture.cpp', True),
    ('Tests/Fixtures/r14_adaptive_reply_contrast.cpp', True),
    ('Tests/Fixtures/r14_reply_size_preference.cpp', True),
    ('Tests/Fixtures/r13_pixel_diff_fixture.cpp', True),
    ('Tests/Fixtures/r13_uia_a11y_wakeup.cpp', True),
    ('Tests/Fixtures/r13_uia_cache_policy.cpp', True),
    ('scripts/tests/fixtures/lumiere-invocation-hotkey-r9.cpp', False),
    ('scripts/tests/fixtures/lumiere-objective-progress.cpp', True),
    ('scripts/tests/fixtures/lumiere-pointer-layout.cpp', True),
    ('scripts/tests/fixtures/lumiere-settings-presentation.cpp', True),
    ('scripts/tests/fixtures/lumiere-winevent-lifetime.cpp', True),
)


def run(cmd: list[str], seconds: int) -> dict:
    start = time.monotonic()
    try:
        result = subprocess.run(cmd, cwd=ROOT, stdin=subprocess.DEVNULL, capture_output=True,
                                timeout=seconds, text=True, errors='replace', check=False)
        return {'exit': result.returncode, 'seconds': round(time.monotonic()-start, 3),
                'stdout': result.stdout[-4000:], 'stderr': result.stderr[-4000:]}
    except subprocess.TimeoutExpired:
        return {'exit': None, 'seconds': round(time.monotonic()-start, 3), 'error': 'deadline exceeded'}
    except OSError as error:
        return {'exit': None, 'seconds': round(time.monotonic()-start, 3), 'error': type(error).__name__}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cxx', default='g++', help='GCC/Clang compatible C++ compiler (not MSVC)')
    args = parser.parse_args()
    cxx = shutil.which(args.cxx)
    if cxx is None:
        print(json.dumps({'status': 'unavailable', 'reason': 'C++ compiler not found', 'tests': []}))
        return 2
    report = {'compiler': run([cxx, '--version'], 10), 'tests': []}
    with tempfile.TemporaryDirectory(prefix='lumiere-r11-portable-') as td:
        for path, executable in FIXTURES:
            source = ROOT / path
            item = {'path': path, 'kind': 'executable' if executable else 'syntax-only'}
            report['tests'].append(item)
            if not source.is_file() or source.is_symlink() or not source.resolve().is_relative_to(ROOT):
                item['status'] = 'missing-or-unsafe-path'
                continue
            item['sourceSha256'] = hashlib.sha256(source.read_bytes()).hexdigest()
            out = Path(td)/Path(path).stem
            command = [cxx, '-std=c++17', '-pthread', '-I'+str(ROOT/'Sources/CWinNative'),
                       '-I'+str(ROOT/'Sources/CWinUIA'), '-I'+str(ROOT/'Sources/CWinUIA/include'), str(source)]
            command += ['-o', str(out)] if executable else ['-fsyntax-only']
            item['compile'] = run(command, 90)
            if item['compile']['exit'] != 0:
                item['status'] = 'compile-failed'
                continue
            if executable:
                item['execution'] = run([str(out)], 30)
                item['status'] = 'passed' if item['execution']['exit'] == 0 else 'run-failed'
            else:
                item['status'] = 'passed'
    report['passed'] = sum(t['status']=='passed' for t in report['tests'])
    report['failed'] = len(report['tests'])-report['passed']
    report['status'] = 'passed' if report['failed']==0 else 'failed'
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return int(report['failed'] != 0)

if __name__ == '__main__':
    raise SystemExit(main())
