#!/usr/bin/env python3
"""Actual portable action-start latch, no screen, OS input or native host.
Usage: python3 scripts/tests/lumiere-execution-admission-r11.py /absolute/path/to/swiftc
"""
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
swift = pathlib.Path(sys.argv[1]).absolute()
with tempfile.TemporaryDirectory(prefix="lumiere-start-admission-") as dirname:
    tmp = pathlib.Path(dirname)
    subprocess.run([str(swift), "-swift-version", "6", "-parse-as-library", "-module-cache-path", str(tmp / "modules"),
        str(root / "Sources/LumiereRuntime/Execution/ExecutionAdmissionLatch.swift"),
        str(root / "Tests/Fixtures/r11_execution_admission.swift"), "-o", str(tmp / "smoke")], check=True)
    subprocess.run([str(tmp / "smoke")], check=True, timeout=30)
