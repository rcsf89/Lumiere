#!/usr/bin/env python3
"""Read-only, offline QA of the candidate Windows interface catalog.

Usage: python -B tools/verify_interface_integration.py PATH/translation-bundle.json
Does not import the generator or the app, alter settings, or access the network.
A pass is structural; native rendering, translations in context, speech, and
end-to-end language selection still require separate qualification.
"""
import argparse
import ast
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import sys
import unicodedata

ROOT = Path(__file__).resolve().parents[1]
LANG = ("pt-PT", "en", "es-ES", "fr-FR", "de-DE", "ja-JP", "zh-CN")
SHA = "e697b56678b065ecfae34b709d520ee19c31807d567ea7ab037b0fd30f561abc"
# Independent of the catalog generator: source code, not just a list of IDs, is checked.
DIRECT_WRITING = "Sources/LumiereRuntime/Loop/DirectWriting.swift"
DRIVER = "Sources/LumiereWindows/WindowsInputDriver.swift"
FMT = re.compile(r"%(?:\d+\$)?[-#+0]*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:ll|l|h)?[diuoxXfFeEgGcs@%]")
SWIFT = re.compile(r"\\\((?:[^()]|\([^()]*\))*\)")
BAD = re.compile(r"[\x00\uFFFD\u202A-\u202E\u2066-\u2069]")

def die_unless(ok, description):
    if not ok:
        raise ValueError(description)

def noduplicates(pairs):
    out = {}
    for key, value in pairs:
        die_unless(key not in out, "Duplicate JSON key: " + key)
        out[key] = value
    return out

def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8-sig")

def invariants(source, target, key):
    die_unless(isinstance(target, str) and target.strip(), f"{key}: empty or non-string")
    die_unless(not BAD.search(target), f"{key}: unsafe control or Unicode replacement")
    for marker in (SWIFT, FMT):
        die_unless(Counter(marker.findall(source)) == Counter(marker.findall(target)), f"{key}: changed format markers")
    die_unless(source.count("\n") == target.count("\n"), f"{key}: changed newlines")
    die_unless(source.count("\t") == target.count("\t"), f"{key}: changed tabs")


def native_artifact(catalog, locales, excluded):
    header = read("Sources/CWinNative/lumiere_interface_catalog.h")
    wires = re.search(r"kLanguageWires\[\]\s*=\s*\{(.*?)\};", header, re.S)
    die_unless(wires and tuple(re.findall(r'"([^"]+)"', wires[1])) == LANG, "Native language wire order drift")
    rows = {}
    for line in header.splitlines():
        m = re.fullmatch(r'\s*\{"([^"]+)",\s*\{(.*)\}\},?\s*', line)
        if not m:
            continue
        key = m[1]
        cells = [ast.literal_eval(v) for v in re.findall(r'L("(?:[^"\\]|\\.)*")', m[2])]
        die_unless(len(cells) == len(LANG), "Native row does not have seven translations: " + key)
        die_unless(key not in rows and key not in excluded, "Duplicate or excluded native row: " + key)
        rows[key] = cells
        if key in catalog:
            die_unless(cells == [locales[lang][key] for lang in LANG], "Native escaped literals differ from approved translations: " + key)
        else:
            die_unless(re.fullmatch(r"[a-z][a-z0-9._-]+",key),"Malformed native supplement ID: " + key)
        for lang, v in zip(LANG, cells):
            invariants(catalog[key]["source"] if key in catalog else cells[0], v, lang + ":" + key)
    die_unless(rows, "Native language catalog not recognised")
    calls = Counter()
    for path in (ROOT / "Sources/CWinNative").rglob("*"):
        if not path.is_file() or path.suffix not in (".h", ".hpp", ".cpp") or path.name == "lumiere_interface_catalog.h":
            continue
        cpp = path.read_text(encoding="utf-8-sig")
        for key in re.findall(r'\b(?:uiText|uiTextUtf8|lumiere_interface::text)\(\s*"([^"]+)"\s*\)', cpp):
            die_unless(key in rows, f"{path.name}: native UI references absent key {key}")
            calls[key] += 1
    original = len(set(rows) & set(catalog))
    print(f"Native artifact: {len(rows)} rows x {len(LANG)} = {len(rows)*len(LANG)} values; {original} original IDs; {len(rows)-original} additional. Verified {sum(calls.values())} literal UI references in C++.")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    opt = parser.parse_args()
    raw = opt.bundle.read_bytes()
    die_unless(hashlib.sha256(raw).hexdigest() == SHA, "Not the approved source bundle")
    bundle = json.loads(raw, object_pairs_hook=noduplicates)
    catalog, locales = bundle["catalog"], bundle["locales"]
    die_unless(len(catalog) == 2071 and set(locales) == set(LANG), "Source inventory mismatch")
    for lang in LANG:
        die_unless(set(locales[lang]) == set(catalog), f"{lang}: different source keys")
        for key, item in catalog.items():
            invariants(item["source"], locales[lang][key], lang + ":" + key)

    classifier = read(DIRECT_WRITING).split("static func blockCode(forMessage", 1)[1].split('return "other"', 1)[0]
    excluded = {key for key, item in catalog.items()
                if any(r["file"] == DIRECT_WRITING and 253 <= r["line"] <= 261 for r in item["references"])}
    die_unless(len(excluded) == 19, "Review baseline classification references before changing guard")
    for key in excluded:
        s = catalog[key]["source"]
        die_unless('"' + s + '"' in classifier, "Classifier operand is no longer literal: " + key)
    die_unless(not re.search(r"\b(?:InterfaceText|interfaceAppText)\b", classifier), "Classifier depends on UI translation")
    keymap = read(DRIVER)
    for name, spec in (("delete", r"0x08,\s*false"), ("forward-delete", r"0x2[Ee],\s*true")):
        die_unless(re.search(r'"' + name + r'":\s*\(' + spec + r'\)', keymap), "Keyboard semantics changed: " + name)
    for lang in LANG:
        die_unless(locales[lang]["e2d0a54968ead24e"] != locales[lang]["d8c32c6cd076443f"],
                   lang + ": Backspace / forward Delete labels collapsed")

    artifact = read("Sources/LumiereCore/InterfaceCatalog.generated.swift")
    match = re.search(r'(?m)^    static let json = (#+)"""\r?\n(.*?)\r?\n"""\1\s*$', artifact, re.S | re.M)
    die_unless(match, "Unknown embedded catalog format; update independent inspector")
    rows = json.loads(match[2], object_pairs_hook=noduplicates)
    die_unless(isinstance(rows, list) and rows, "No embedded presentation rows")
    seen, seen_source = set(), set()
    for row in rows:
        die_unless(isinstance(row, list) and len(row) == len(LANG) + 2, "Malformed embedded row")
        key, src, *values = row
        norm = unicodedata.normalize("NFC", src)
        die_unless(key not in seen and norm not in seen_source, "Duplicate embedded ID/source: " + key)
        die_unless(key not in excluded, "Classifier-only ID in presentation catalog: " + key)
        seen.add(key); seen_source.add(norm)
        if key in catalog:
            die_unless(src == catalog[key]["source"], "Mismatched embedded source: " + key)
            die_unless(values == [locales[lang][key] for lang in LANG], "Embedded translations/column order differ: " + key)
        else:
            die_unless(key.startswith("supplement."), "Unexpected non-source ID: " + key)
        for lang, value in zip(LANG, values):
            invariants(src, value, lang + ":" + key)
    original = len(seen & set(catalog))
    print(f"PASS: source bundle {len(LANG)} languages x {len(catalog)} IDs; 19 classifier operands and two physical key bindings verified.")
    print(f"Embedded Swift artifact: {len(seen)} rows x {len(LANG)} = {len(seen)*len(LANG)} values; {original} original IDs, {len(seen)-original} additional rows.")
    native_artifact(catalog, locales, excluded)
    print("Source IDs are candidates, not a denominator for UI completion. On-device rendering, speech and linguistic review in context are outside this check.")

if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, IndexError, OSError) as exc:
        print("FAIL:", exc, file=sys.stderr)
        sys.exit(1)
