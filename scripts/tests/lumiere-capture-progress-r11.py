#!/usr/bin/env python3
"""Pure native packet-progress timer and exact source call order. No WASAPI/audio."""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[2]
AUDIO = 'Sources/CWinNative/audio.cpp'


def section(data: bytes, start: bytes, end: bytes) -> bytes:
    begin = data.index(start)
    return data[begin:data.index(end, begin+len(start))]


def ordered(data: bytes, *anchors: bytes) -> None:
    cursor = 0
    for anchor in anchors:
        cursor = data.index(anchor, cursor) + len(anchor)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline-h', type=Path, help='Exact immutable R11 H source ZIP (optional byte comparison)')
    parser.add_argument('--baseline-r10', type=Path, help='Exact immutable R10 source ZIP (optional protected-source comparison)')
    args = parser.parse_args()
    raw = (ROOT / AUDIO).read_bytes()
    capture = section(raw, b'void captureOnOwner(AudioInputState& state) {', b'DWORD WINAPI audioInputThreadProc(')
    assert capture.count(b'client->Start()') == 1 and capture.count(b'client->Stop()') == 1
    assert capture.count(b'selectedMicrophone(') == 1 and capture.count(b'progress.markDelivery(') == 1
    ordered(capture, b'CaptureLease lease;', b'client->Start()', b'CapturePacketProgress progress(GetTickCount64())',
            b'state.ready.store(true', b'SetEvent(state.startup)', b'while (!state.stop.load(', b'!progress.live(GetTickCount64())', b'capture->GetBuffer(',
            b'if (FAILED(hr))', b'hr == AUDCLNT_S_BUFFER_EMPTY', b'!progress.live(GetTickCount64())',
            b'ReleaseBuffer(0)', b'if (frames == 0)', b'capturePacketInvalid(', b'pcm.resize(',
            b'AUDCLNT_BUFFERFLAGS_SILENT', b'ReleaseBuffer(frames)', b'std::lock_guard<std::mutex> gate(state.callbackGate)',
            b'if (!state.stop.load(', b'progress.markDelivery(GetTickCount64(), frames)', b'state.onChunk(',
            b'if (lateDelivery) { state.fail(11', b'client->Stop();')
    assert b'restart' not in capture.lower() and b'CreateThread' not in capture
    stop = section(raw, b'void lumiere_win_audio_input_stop(void* handle) {', b'int lumiere_win_selected_microphone_available(')
    ordered(stop, b'state->stop.store(true', b'std::lock_guard<std::mutex> gate(state->callbackGate)',
            b'state->onError = nullptr', b'state->onChunk = nullptr', b'state->context = nullptr', b'WaitForSingleObject', b'state->release()')
    fail = section(raw, b'void fail(int32_t code, const char* message) {', b'void captureOnOwner(')
    ordered(fail, b'gate(callbackGate)', b'!stop.load(', b'onError(code, message, context)')
    swift = (ROOT/'Sources/LumiereWindows/WindowsAudio.swift').read_bytes()
    ordered(swift, b'private func retire(_ id:', b'self.active?.id == id', b'self.stopActive()',
            b'if code == 11', b'box.chunks.finish(throwing: LumiereError.providerUnavailable(')
    if args.baseline_h:
        with zipfile.ZipFile(args.baseline_h) as z:
            h = z.read(AUDIO)
            # Everything in the native translation unit except the new include
            # and regular capture function must be byte-identical to H.
            before = h.replace(section(h, b'void captureOnOwner(AudioInputState& state) {', b'DWORD WINAPI audioInputThreadProc('), b'')
            after = raw.replace(capture, b'').replace(b'#include "lumiere_capture_progress.h"\r\n', b'').replace(b'#include "lumiere_capture_progress.h"\n', b'')
            assert before == after, 'Changes outside regular capture'
            assert z.read('Sources/LumiereWindows/WindowsAudio.swift') == swift
            for name in ['Sources/LumiereRuntime/Voice/SharedMicrophone.swift', 'Sources/LumiereRuntime/Voice/MicrophoneTail.swift']:
                assert z.read(name) == (ROOT/name).read_bytes(), f'Unexpected post-H source change: {name}'
        print('PASS H byte comparison: unchanged diagnostic, PTT, startup/Stop, playback/TTS, Swift receiver and protected audio files', flush=True)
    if args.baseline_r10:
        with zipfile.ZipFile(args.baseline_r10) as z:
            shared = 'Sources/LumiereRuntime/Voice/SharedMicrophone.swift'
            assert z.read(shared) == (ROOT/shared).read_bytes()
            tail = 'Sources/LumiereRuntime/Voice/MicrophoneTail.swift'
            # The prior R11 reply gate added a scoped AssistantSpeakers wrapper
            # at the end of this file; preserve that H wrapper AND every original
            # byte of MicrophoneTail itself, without reverting the R11 feature.
            boundary = b'/// The loudspeakers, telling the ``MicrophoneTail`` when the assistant speaks:'
            original, current = z.read(tail), (ROOT/tail).read_bytes()
            assert original[:original.index(boundary)] == current[:current.index(boundary)]
        print('PASS R10 SharedMicrophone and MicrophoneTail implementation bytes unchanged (H reply wrapper retained)', flush=True)
    print('PASS capture source ordering, existing error/lease/Stop fences, no auto-reopen', flush=True)
    with tempfile.TemporaryDirectory(prefix='r11-capture-progress-') as name:
        exe = Path(name)/('fixture.exe' if os.name == 'nt' else 'fixture')
        cmd = ['g++','-std=c++20','-Wall','-Wextra','-Werror','-pedantic','-I',str(ROOT/'Sources/CWinNative'),str(ROOT/'Tests/Fixtures/r11_capture_progress.cpp'),'-o',str(exe)]
        subprocess.run(cmd, check=True)
        subprocess.run([str(exe)], check=True)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
