#!/usr/bin/env python3
"""Stand-alone old-vs-new optional picture cancellation; no real source."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
ROOT=Path(__file__).resolve().parents[2]

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--swiftc',default='swiftc');p.add_argument('--root',type=Path,default=ROOT);p.add_argument('--repeat',type=int,default=1)
    o=p.parse_args();root=o.root.resolve();swift=Path(shutil.which(str(o.swiftc)) or str(o.swiftc)).absolute()
    if not 1<=o.repeat<=100:raise ValueError('repeat must be 1..100')
    owner=root/'Sources/LumiereRuntime/Observation/ObserverPictureTask.swift';observer=root/'Sources/LumiereRuntime/Observation/ScreenObserver.swift'
    driver=root/'scripts/tests/fixtures/r12-picture-cancellation.swift'
    s=observer.read_text().split('    private func captureSnapshotBody(',1)[1].split('    // MARK: Whether the picture may be sent',1)[0]
    assert s.count('let pictureOwner = needsCapture ? ObserverPictureTask<ScreenFrame>() : nil')==1
    assert 'return try await withTaskCancellationHandler {' in s and 'let picture = pictureOwner?.start' in s
    assert s.count('pictureOwner?.cancel()')==2 and '\n        } onCancel: {\n' in s
    assert 'try Task.checkCancellation()\n                    guard operationEpoch == invalidationEpoch else { throw CancellationError() }\n                    frame = try? await screenSource.capture' in s
    with tempfile.TemporaryDirectory(prefix='r12-picture-cancel-') as name:
        t=Path(name);env=os.environ.copy();env.update(HOME=str(t),XDG_CACHE_HOME=str(t/'cache'),CLANG_MODULE_CACHE_PATH=str(t/'clang-cache'))
        subprocess.run([str(swift),'-swift-version','6','-parse-as-library','-module-cache-path',str(t/'module-cache'),str(owner),str(driver),'-o',str(t/'driver')],cwd=t,env=env,check=True)
        for i in range(o.repeat):
            result=subprocess.run([str(t/'driver')],cwd=t,env=env,check=True,text=True,stdout=subprocess.PIPE,timeout=20).stdout
            if i==0:print(result,end='')
            else:print(f'repetition {i+1}: {result.strip().splitlines()[-1]}')
    for path in [owner,observer,driver]: print(hashlib.sha256(path.read_bytes()).hexdigest(),path.name)
if __name__=='__main__':main()
