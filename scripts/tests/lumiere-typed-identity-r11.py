"""Compile the production pre-dispatch identity guard and a pure fixture.

Pass the directory of an already-built portable LumiereCore/Platform
swiftmodule and static-library pair. No native desktop API is linked.
"""
import shutil, subprocess, sys, tempfile
from pathlib import Path
if len(sys.argv) != 2:
    raise SystemExit("Usage: lumiere-typed-identity-r11.py <portable build products>")
products = Path(sys.argv[1]).resolve()
root = Path(__file__).resolve().parents[2]
source = (root / "Sources/LumiereWindows/WindowsAccessibilityReader.swift").read_text()
guard = source[source.index("    static func verifyTypedMutationIdentity("):
              source.index("    private func authorizeMutation(")]
compiler = shutil.which("swiftc")
if not compiler:
    raise SystemExit("swiftc required on PATH")
with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)
    (folder / "Guard.swift").write_text("import LumiereCore\nimport LumierePlatform\nstruct ReaderIdentity {\n"+guard+"\n}\n")
    exe = folder / "test"
    subprocess.run([compiler, "-swift-version", "6", "-module-cache-path", str(folder/"modules"),
        "-parse-as-library", "-I", str(products), str(folder/"Guard.swift"),
        str(root/"Tests/Fixtures/r11_typed_identity.swift"), str(products/"libLumiereCore.a"),
        str(products/"libLumierePlatform.a"), "-o", str(exe)], check=True)
    subprocess.run([str(exe)], check=True, timeout=15)
