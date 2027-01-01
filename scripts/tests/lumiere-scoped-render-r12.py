#!/usr/bin/env python3
"""Compile the complete scoped Windows gate/screen source against Linux fakes.

Uses actual prebuilt LumiereCore/Platform/Providers/Runtime modules and the
public C header. No real WinSDK, UIA, GDI, WIC, desktop or model is loaded.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
WINDOWS = 'Sources/LumiereWindows'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--swiftc', default='swiftc')
    parser.add_argument('--root', type=Path, default=ROOT)
    parser.add_argument('--base-project', type=Path, help='Explicit full tree for unchanged files in an isolated patch stage')
    parser.add_argument('--dependency-products', type=Path, required=True, help='Matching Linux Swift build products, not a Windows artifact')
    parser.add_argument('--package-name', help='Exact SwiftPM package name if not inferable from the matching manifest.pif')
    parser.add_argument('--repeat', type=int, default=1)
    parser.add_argument('--lane-tests', action='store_true', help='Also compile/run exact pure package lane tests in the same synthetic module')
    opt = parser.parse_args()
    if not 1 <= opt.repeat <= 100:
        raise ValueError('repeat must be 1..100')
    root = opt.root.resolve(); base = (opt.base_project or root).resolve(); products = opt.dependency_products.resolve()
    swift = Path(shutil.which(str(opt.swiftc)) or str(opt.swiftc)).absolute()
    package_name = opt.package_name
    if not package_name:
        names = set()
        for parent in products.parents:
            manifest = parent / 'manifest.pif'
            if manifest.is_file():
                def walk(value):
                    if isinstance(value, dict):
                        for key, item in value.items():
                            if key == 'SWIFT_PACKAGE_NAME' and isinstance(item, str): names.add(item)
                            walk(item)
                    elif isinstance(value, list):
                        for item in value: walk(item)
                walk(json.loads(manifest.read_text()))
                break
        if len(names) != 1:
            raise ValueError('Specify exact --package-name of the dependency build')
        package_name = names.pop()
    print('Dependency package access:',package_name)
    def source(name):
        candidate = root/name
        return candidate if candidate.is_file() else base/name
    for module in ['LumiereCore','LumierePlatform','LumiereProviders','LumiereRuntime']:
        if not (products/f'{module}.swiftmodule').exists() or not (products/f'lib{module}.a').is_file():
            raise ValueError(f'Missing matching dependency product {module}')
    files = [source(f'{WINDOWS}/{name}.swift') for name in ['WindowsSnapshotReadLane','WindowsScopedRenderLane',
        'WindowsCaptureGate','WindowsCaptureGeometry','WindowsScreenSource','WindowsCaptureLifetime','WindowsLiveVision',
        'WindowsGDIRowConversion','WindowsPixelPrivacy']]
    png = source(f'{WINDOWS}/PNGEncoder.swift')
    gate = source(f'{WINDOWS}/WindowsCaptureGate.swift').read_text()
    screen = source(f'{WINDOWS}/WindowsScreenSource.swift').read_text()
    assert gate.count('WindowsScopedRenderLane.render(') == 1 and 'lane: renderLane, original: checkLifetime, scope: checkScope' in gate
    assert 'verifyPermit: checks.verifyScope' in gate and 'verifyLifetime: checks.verifyLifetime' in gate
    assert 'renderLane: WindowsSnapshotReadLane = WindowsScopedRenderLane.shared' in gate
    raw = screen.split('private func captureRawRect(',1)[1].split('/// Draws the system cursor',1)[0]
    assert 'if let window {\n                // Only this window\'s content: no BitBlt fallback on failure.' in raw
    assert raw.count('PrintWindow(') == 1 and raw.count('BitBlt(') == 1
    assert 'try verifyLifetime()\n                return GetDIBits' in raw
    assert 'try verifyLifetime()\n        if let data = owned' in screen
    fixtures = root/'scripts/tests/fixtures'
    with tempfile.TemporaryDirectory(prefix='lumiere-r12-render-') as name:
        t = Path(name)
        env = os.environ.copy()
        env.update(HOME=str(t), XDG_CACHE_HOME=str(t/'cache'), CLANG_MODULE_CACHE_PATH=str(t/'clang-cache'),
                   LD_LIBRARY_PATH=str(t)+os.pathsep+str(products)+os.pathsep+env.get('LD_LIBRARY_PATH',''))
        inc = t/'include'; inc.mkdir(); (inc/'winsqlite').mkdir()
        (inc/'winsqlite/winsqlite3.h').write_text('// Unused in this fixture.\n')
        header = source('Sources/CWinNative/include/lumiere_win_native.h')
        shutil.copyfile(header, inc/'lumiere_win_native.h')
        (inc/'module.modulemap').write_text('module CWinNative { header "lumiere_win_native.h" export * }\n')
        def run(*args, output=False, timeout=180):
            return subprocess.run([str(x) for x in args],cwd=t,env=env,check=True,
                                  text=True,stdout=subprocess.PIPE if output else None,timeout=timeout)
        common = [str(swift),'-swift-version','6','-package-name',package_name,'-module-cache-path',str(t/'module-cache')]
        run(*common,'-emit-module','-emit-library','-module-name','WinSDK','-emit-module-path',t/'WinSDK.swiftmodule',
            fixtures/'r12-render-fake-winsdk.swift','-o',t/'libWinSDK.so')
        run('cc','-std=c11','-Wall','-Wextra','-Werror','-I',inc,'-c',fixtures/'r12-render-fake-native.c','-o',t/'fake-native.o')
        png_text = png.read_text()
        assert png_text.count('enum PNGEncoder {') == 1 and png_text.count('PNGEncoder.crc32(') == 1
        (t/'FixtureRealPNGEncoder.swift').write_text(png_text.replace('PNGEncoder','FixtureRealPNGEncoder'))
        app_args = [*common,'-parse-as-library','-I',products,'-I',t,'-I',inc,'-L',products,'-L',t,
            *files,t/'FixtureRealPNGEncoder.swift',fixtures/'r12-render-fake-adapters.swift',t/'fake-native.o']
        libraries = ['-lWinSDK','-lLumiereRuntime','-lLumiereProviders','-lLumierePlatform','-lLumiereCore']
        run(*app_args,fixtures/'r12-render-adapter.swift',*libraries,'-o',t/'driver')
        for trial in range(opt.repeat):
            try:
                output = run(t/'driver',output=True,timeout=60).stdout
            except subprocess.CalledProcessError as e:
                print(f'FAILED repetition {trial+1}: exit {e.returncode}',flush=True)
                print(e.stdout or '',end='',flush=True)
                raise
            if trial == 0: print(output,end='',flush=True)
            else: print(f'repetition {trial+1}: {output.strip().splitlines()[-1]}',flush=True)
        if opt.lane_tests:
            # Exact package test bodies, with only self-module import removed
            # because this isolated executable compiles them in the same fake
            # module as the actual gate/lane. Never invoke a native screen API.
            lane_tests = root/'Tests/LumiereWindowsTests/WindowsScopedRenderLaneTests.swift'
            lane_text = lane_tests.read_text()
            assert lane_text.count('@testable import LumiereWindows') == 1
            (t/'LaneTests.swift').write_text(lane_text.replace('@testable import LumiereWindows\n',''))
            (t/'TestMain.swift').write_text('import Testing\n@main struct Runner { static func main() async { await Testing.__swiftPMEntryPoint() as Never } }\n')
            run(*app_args,t/'LaneTests.swift',t/'TestMain.swift',*libraries,'-lTesting','-o',t/'lane-tests')
            run(t/'lane-tests',timeout=70)
            print(hashlib.sha256(lane_tests.read_bytes()).hexdigest(),lane_tests.name)
        print(run(swift,'--version',output=True).stdout.strip())
    for path in files + [png,header, fixtures/'r12-render-fake-winsdk.swift',fixtures/'r12-render-fake-adapters.swift',
                         fixtures/'r12-render-fake-native.c',fixtures/'r12-render-adapter.swift']:
        print(hashlib.sha256(path.read_bytes()).hexdigest(), path.name)


if __name__ == '__main__':
    main()
