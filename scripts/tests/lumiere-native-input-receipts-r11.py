#!/usr/bin/env python3
"""Exercise the actual portable native-input receipt policy, no Win32 or device.
Usage: python3 scripts/tests/lumiere-native-input-receipts-r11.py /absolute/path/to/swiftc
"""
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
swift = pathlib.Path(sys.argv[1]).absolute()
with tempfile.TemporaryDirectory(prefix="lumiere-native-receipt-") as dirname:
    tmp = pathlib.Path(dirname)
    source = (root / "Sources/LumierePlatform/InputAndApplications.swift").read_text()
    def enum(name: str) -> str:
        start = source.index("public enum " + name + ":")
        end = source.index("\n}", start) + len("\n}")
        return source[start:end]
    (tmp / "contract.swift").write_text("\n".join(enum(name) for name in [
        "InputDispatchRefusal", "InputDispatchUncertainty", "TextInsertionError"
    ]))
    subprocess.run([str(swift), "-swift-version", "6", "-parse-as-library", "-module-cache-path", str(tmp / "modules"),
        str(tmp / "contract.swift"), str(root / "Sources/LumierePlatform/NativeInputBatchReceipt.swift"),
        str(root / "Tests/Fixtures/r11_native_input_receipt.swift"), "-o", str(tmp / "smoke")], check=True)
    subprocess.run([str(tmp / "smoke")], check=True)

# Structural CLI regression: the terminal catches must not flow into the
# generic reported-failure/planner retry loop. This does not compile/run CLI.
cli = (root / "Sources/lumiere-win/main.swift").read_text()
start = cli.index("} catch let refusal as WindowsRunRefusal {")
generic = cli.index('history.append(message)\n            if generator == nil', start)
section = cli[start:generic]
for signature, code in [
    ("catch is CancellationError", 0), ("catch LumiereError.cancelled", 0),
    ("catch InputDispatchUncertainty.effectUnconfirmed, TextInsertionError.effectUnconfirmed", 1),
    ("catch TextInsertionError.inputRefused, TextInsertionError.focusChanged", 1),
    ("catch let refusal as InputDispatchRefusal", 1),
]:
    n = section.index(signature)
    stop = section.index("} catch", n + len(signature))
    body = section[n:stop]
    assert f"return {code}" in body and "history.append" not in body, signature
print("5 CLI terminal catch-order checks passed (static only)")
