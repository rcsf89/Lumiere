#!/usr/bin/env python3
"""Isolate actual Lumiere locale code/fixtures; no audio, OS actions or providers."""
from __future__ import annotations

import argparse
import ast
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def static_checks() -> None:
    coordinator = (ROOT / 'Sources/LumiereRuntime/Loop/SessionCoordinator.swift').read_text(encoding='utf-8')
    assert 'private var runtimeNoticeSpeechLanguages: [String] {\n        #if os(Windows)\n        [configuration.defaultLocale]\n        #else\n        Locale.preferredLanguages\n        #endif\n    }' in coordinator
    assert coordinator.count('notice.speechText(preferredLanguages: runtimeNoticeSpeechLanguages)') == 2
    assert coordinator.count('interfaceNotice?.text(for: acknowledgedDisplayLanguage) ?? interfaceMessage ?? message') == 2
    assert 'dependencies.currentDisplayLanguage?() ?? .current()' in coordinator
    assert 'await presentFailure(notice: .continuousScrollUnsupported, generation: generation)' in coordinator
    # The scoped forwarders must use the configured speech locale, independently
    # of display. Never infer their behavior from a regex across unrelated functions.
    old_wrappers = coordinator.split('private func presentFailure(notice: RuntimeInterfaceNotice',1)[1].split(
        'private func presentFailure(portuguese:',1)[0]
    assert old_wrappers.count('notice.speechText(preferredLanguages: runtimeNoticeSpeechLanguages)') == 2
    assert old_wrappers.count('interfaceNotice: notice)') == 2
    assert 'appText(' not in old_wrappers and 'text(for:' not in old_wrappers
    assert coordinator.count('await speakReply(reason, generation: generation)') >= 1
    expected_calls = ['display', '.previousReadPending', '.unmatchedReceipt', 'notice', 'notice', 'notice',
                      '.wholeValueAlreadySatisfied', '.selectionAlreadySatisfied', '.unverifiedEffect',
                      'notice', '.changeNotConfirmedInTime', '.screenResultUnverified',
                      '.continuousScrollUnsupported', '.unverifiedEffect']
    assert re.findall(r'await present(?:Notice|Failure)\(notice: ([.a-zA-Z]+), generation: generation', coordinator) == expected_calls
    header = (ROOT / 'Sources/CWinNative/lumiere_interface_catalog.h').read_text(encoding='utf-8')
    row = next(x for x in header.splitlines() if '{"r11.watch.unavailable",' in x)
    cells = [ast.literal_eval(x) for x in re.findall(r'L("(?:[^"\\]|\\.)*")', row)]
    assert len(cells) == 7
    assert cells[4] == 'Beobachtung nicht verfügbar. Verwende /watch gefolgt von der Anfrage, mit sichtbarem Fenster und bereits erlaubter Bildnutzung.'
    assert cells[5] == '観察できません。画像の利用がすでに許可され、対象ウィンドウが表示されている場合は、/watch に続けて依頼を入力してください。'
    assert cells[6] == '无法观察。如果目标窗口可见且图像功能已获授权，请在 /watch 后输入请求。'
    print('PASS 13 original typed status callsites + one typed native-menu outcome, configured-vs-UI locale boundary, 3 exact opt-in translations', flush=True)


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--swift', required=True, type=Path)
    args = p.parse_args()
    swift = args.swift.absolute()
    static_checks()
    with tempfile.TemporaryDirectory(prefix='r11-runtime-notices-') as name:
        d = Path(name)
        core = d / 'Sources/LumiereCore'
        runtime = d / 'Sources/LumiereRuntime'
        tests = d / 'Tests/LumiereRuntimeTests'
        for dest, inputs in [(core, ['Sources/LumiereCore/InterfaceText.swift', 'Sources/LumiereCore/InterfaceCatalog.generated.swift']),
            (runtime, ['Sources/LumiereRuntime/Configuration/AppText.swift', 'Sources/LumiereRuntime/Loop/RuntimeInterfaceNotice.swift']),
            (tests, ['Tests/LumiereRuntimeTests/InterfaceAppTextTests.swift', 'Tests/LumiereRuntimeTests/Loop/RuntimeInterfaceNoticeTests.swift'])]:
            dest.mkdir(parents=True)
            for source in inputs:
                shutil.copyfile(ROOT / source, dest / Path(source).name)
        (d / 'Package.swift').write_text('// swift-tools-version: 6.0\nimport PackageDescription\n'
                'let package = Package(name:"R11RuntimeNoticeFixtures", targets:['
                '.target(name:"LumiereCore"),.target(name:"LumiereRuntime",dependencies:["LumiereCore"]),'
                '.testTarget(name:"LumiereRuntimeTests",dependencies:["LumiereRuntime","LumiereCore"])])\n', encoding='utf-8')
        env = os.environ.copy()
        env.update(HOME=str(d), XDG_CACHE_HOME=str(d/'cache'), CLANG_MODULE_CACHE_PATH=str(d/'clang-cache'),
                   SWIFTPM_MODULECACHE_OVERRIDE=str(d/'module-cache'), PATH=str(swift.parent)+os.pathsep+env['PATH'])
        cmd = [str(swift),'test','--cache-path',str(d/'cache'),'--config-path',str(d/'config'),
               '--security-path',str(d/'security'),'--scratch-path',str(d/'scratch'),'-j','2']
        return subprocess.run(cmd,cwd=d,env=env,check=False).returncode


if __name__ == '__main__':
    raise SystemExit(main())
