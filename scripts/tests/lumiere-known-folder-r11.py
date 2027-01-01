#!/usr/bin/env python3
"""Exercise the actual pure one-shot Swift policy and native matching policy without Win32.
Usage: python3 scripts/tests/lumiere-known-folder-r11.py PATH_TO_SWIFTC PATH_TO_COMPILED_CORE_PLATFORM_PRODUCTS
The product modules can be from the prior immutable Linux snapshot; the new
contract declarations are taken verbatim from current production source.
"""
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
swift, products = pathlib.Path(sys.argv[1]).absolute(), pathlib.Path(sys.argv[2]).resolve()
with tempfile.TemporaryDirectory(prefix="lumiere-known-folder-fixture-") as dirname:
    tmp = pathlib.Path(dirname)
    core = (root / "Sources/LumiereCore/Model/Actions.swift").read_text()
    platform = (root / "Sources/LumierePlatform/InputAndApplications.swift").read_text()
    def enum(source: str, name: str) -> str:
        start = source.index("public enum " + name + ":")
        end = source.index("\n}", start) + len("\n}")
        return source[start:end]
    # The current product module may already have the new types; file-local
    # copies are still used by both the actual helper and fixture in this app.
    (tmp / "contract.swift").write_text("import LumiereCore\n" + enum(core, "KnownSystemFolder")
        + "\n" + enum(platform, "KnownFolderOpenResult") + "\n")
    subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
        "-I", str(root / "Sources/CWinNative"), str(root / "Tests/Fixtures/r11_known_folder_policy.cpp"),
        "-o", str(tmp / "policy")], check=True)
    subprocess.run([str(tmp / "policy")], check=True)
    subprocess.run([str(swift), "-swift-version", "6", "-parse-as-library", "-module-cache-path", str(tmp / "modules"),
        "-I", str(products), str(tmp / "contract.swift"), str(root / "Sources/LumiereWindows/WindowsKnownFolderOpening.swift"),
        str(root / "Tests/Fixtures/r11_known_folder_opening.swift"), str(products / "libLumiereCore.a"),
        str(products / "libLumierePlatform.a"), "-o", str(tmp / "smoke")], check=True)
    subprocess.run([str(tmp / "smoke")], check=True)
