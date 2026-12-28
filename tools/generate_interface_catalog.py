#!/usr/bin/env python3
"""Regenerate the embedded seven-language catalog from the separately reviewed bundle.
Usage: python tools/generate_interface_catalog.py PATH/translation-bundle.json [--check]
Only explicit presentation calls or documented allowlisted presentation IDs are activated.
The third-party app under review is not an input. No network, runtime profile or resources.
"""
import argparse
from collections import Counter
import hashlib
import json
import os
import tempfile
from pathlib import Path
import re
import sys
import unicodedata

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "Sources/LumiereCore/InterfaceCatalog.generated.swift"
SHA = "e697b56678b065ecfae34b709d520ee19c31807d567ea7ab037b0fd30f561abc"
LOCALES = ("pt-PT", "en", "es-ES", "fr-FR", "de-DE", "ja-JP", "zh-CN")
# DirectWriting compares these as classification inputs, never as translated operands.
DENIED = set("""49378d5d56018ca1 75cc4b8e2fd102c2 e50c5cd38e69a06f 9d1049267d814b29
b8676c045adecac1 4df2263ff6e32794 95383314814ad194 0f24b04bd70ecaa2 69f9d2a9b32f7436
ccbbf681832ecc17 16433fe64841d346 40ac7cca90d88982 10693f7718fdb218 1b9235a344fe2d3d
54ce43d4586e87d5 5aaa4fa2635e2ac2 7f90992cba8d8df0 8559dd3d6920313e d8188a0e4dc117e0""".split())
# Fixed proof fixtures from the reviewed presentation catalog.
FIXTURES = {"13e51a210f45ed1b", "ec9211f98c5f4388", "19766ed6ccb2f4a3", "7c630f0a342af892"}
CALL = re.compile(r'\b(?:interfaceAppText|InterfaceText\s*\.\s*(?:localized|formatted))\s*\(\s*')
def literal(text, offset):
    """Plain or raw Swift literals; never evaluate interpolations or model/user text."""
    m = re.match(r'(#+)?"', text[offset:])
    if not m:
        return None, offset
    hashes = m[1] or ""
    i = offset + len(m[0])
    a = []
    end = '"' + hashes
    marker = "\\" + hashes
    while i < len(text):
        if text.startswith(end, i):
            return "".join(a), i + len(end)
        if text.startswith(marker, i):
            j = i + len(marker)
            if j == len(text) or text[j] == "(":
                return None, offset
            if text[j] in '\\\"nrt0':
                a.append({'n': '\n', 't': '\t', 'r':'\r', '0': '\0'}.get(text[j], text[j])); i = j+1; continue
            return None, offset
        if text[i] in "\r\n":
            return None, offset
        a.append(text[i]); i += 1
    return None, offset

def load_json(path):
    def pairs(items):
        d={}
        for k,v in items:
            if k in d: raise ValueError(f"duplicate JSON key {k!r}")
            d[k]=v
        return d
    return json.loads(path.read_text(encoding="utf-8-sig"), object_pairs_hook=pairs)

def tokens(s):
    out=Counter(); pos=0
    while (j:=s.find(r"\(",pos))>=0:
        k=j+2; depth=1; quoted=False
        while k<len(s) and depth:
            ch=s[k]
            if ch=="\\" and k+1<len(s): k+=2;continue
            if ch=='"': quoted=not quoted
            if not quoted:
                if ch=="(":depth+=1
                if ch==")":depth-=1
            k+=1
        if depth:raise ValueError("unbalanced Swift marker")
        out[s[j:k]]+=1;pos=k
    for m in re.finditer(r'%(?:\d+\$)?[-+#0 ]*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|ll|I64|[hlLzjt])?[@diuoxXfFeEgGcsSp]|%%|\$\{[A-Za-z_][\w.:-]*\}|\{(?:cm:|#|[A-Za-z_])[A-Za-z0-9_.:-]*\}',s):
        out[m.group()]+=1
    return out

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("bundle", type=Path)
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--audit", action="store_true",help="Show switch coverage gaps in explicit literal calls")
    args = ap.parse_args()
    b = args.bundle.read_bytes()
    if hashlib.sha256(b).hexdigest() != SHA:
        raise SystemExit("Unreviewed bundle hash")
    obj = json.loads(b)
    cats, trans = obj["catalog"], obj["locales"]
    assert len(cats)==2071 and set(LOCALES)==set(trans) and all(set(t)==set(cats) for t in trans.values())
    assert DENIED <= cats.keys()
    if any(key!=hashlib.sha256(row["source"].encode()).hexdigest()[:16] for key,row in cats.items()):
        raise SystemExit("Catalog ID/source mismatch")
    srcmap={}
    for id,row in cats.items():
        key=unicodedata.normalize("NFC",row["source"])
        if key in srcmap and srcmap[key]!=id:
            srcmap[key]=None
        else:
            srcmap[key]=id
    ids=set(FIXTURES)
    sites=0; misses=[]; badids=[]; deferred_ids=set(); verified_ids=set(); matched_english=0; indirect=Counter(); manifest_refs=0
    for p in sorted((ROOT/"Sources").rglob("*.swift")):
        if p.name in {"InterfaceText.swift", OUT.name}: continue
        t=p.read_text(encoding="utf-8-sig")
        matcher=CALL
        if p.relative_to(ROOT).as_posix()=="Sources/LumiereWindows/WindowsSessionAssembly.swift":
            matcher=re.compile(CALL.pattern+r'|\bsettingsText\s*\(\s*')
        for m in matcher.finditer(t):
            start=m.end()
            if t[start:].startswith("id:"):
                id_,end = literal(t, start+len(re.match(r'id:\s*',t[start:])[0]))
                if id_ is None:
                    indirect[p.relative_to(ROOT).as_posix()]+=1;continue
                more=re.match(r'\s*,\s*fallback:\s*',t[end:])
                fallback,_=literal(t,end+len(more[0])) if more else (None,end)
                if id_ in cats and id_ not in DENIED and cats[id_]["source"]==fallback: ids.add(id_);sites+=1
                elif id_ in cats and id_ not in DENIED and more and fallback is None:
                    deferred_ids.add((id_,p.relative_to(ROOT).as_posix()))
                else: badids.append((id_,p.relative_to(ROOT).as_posix(),t.count("\n",0,m.start())+1))
                continue
            source, end = literal(t, start)
            if source is None:
                indirect[p.relative_to(ROOT).as_posix()]+=1;continue
            id_=srcmap.get(unicodedata.normalize("NFC",source))
            if not id_:
                more=re.match(r'\s*,\s*(?:english:\s*)?',t[end:])
                if more:
                    other,_=literal(t,end+len(more[0]))
                    if other:
                        id_=srcmap.get(unicodedata.normalize("NFC",other))
                        if id_: matched_english+=1
            if id_ and id_ not in DENIED: ids.add(id_);sites+=1
            else: misses.append((source,p.relative_to(ROOT).as_posix(),t.count("\n",0,m.start())+1))
    if badids: raise SystemExit("Unknown, excluded or mismatched literal ID/fallback: "+repr(badids))
    # Extra call sites that use a verified allowlist or native callback, rather than literal args.
    for overrides in sorted((ROOT/"tools").glob("interface_catalog_occurrences*.json")):
        unique_refs=set()
        for entry in load_json(overrides):
            id_,where=entry["id"],entry["occurrence"]
            if id_ not in cats or id_ in DENIED or not where or not isinstance(where,str):
                raise SystemExit("Bad or excluded occurrence record")
            if (id_,where) in unique_refs:raise SystemExit("Duplicate occurrence record: "+id_)
            unique_refs.add((id_,where))
            def source_file(relative):
                p=(ROOT / relative).resolve()
                if not p.is_relative_to((ROOT/"Sources").resolve()) or not p.is_file():
                    raise SystemExit("No repository source for manifest occurrence: "+id_)
                return p
            consumer=source_file(where.split(":",1)[0].strip())
            origin=source_file(entry["source_file"]) if "source_file" in entry else consumer
            body=origin.read_text(encoding="utf-8-sig"); literal_source=cats[id_]["source"]
            forms=(literal_source,literal_source.replace('"','\\"'),literal_source.replace("\\","\\\\").replace('"','\\"'))
            if not any(x in body for x in forms):
                raise SystemExit("Manifest source no longer present for "+id_+" in "+origin.name)
            ids.add(id_);manifest_refs+=1;verified_ids.add((id_,consumer.relative_to(ROOT).as_posix()))
    if deferred_ids-verified_ids:
        raise SystemExit("A dynamic fallback needs a reviewed matching occurrence and source_file: "+repr(sorted(deferred_ids-verified_ids)))
    rows=[[key,cats[key]["source"],*(trans[lang][key] for lang in LOCALES)] for key in sorted(ids)]
    supplements=set()
    for extra in sorted((ROOT/"tools").glob("interface_catalog_supplement_*.json")):
        for source,langs in sorted(load_json(extra).items()):
            if not isinstance(source,str) or not source or set(langs)!=set(LOCALES) or source in srcmap or source in supplements:
                raise SystemExit("Invalid or already catalogued supplement: "+source)
            supplements.add(source)
            if any(not isinstance(value,str) or not value.strip() or tokens(value)!=tokens(source) or source.count("\n")!=value.count("\n") or any(ord(c)<32 and c not in "\r\n\t" for c in value) for value in langs.values()):
                raise SystemExit("Invalid supplement placeholders, controls or newlines: "+source)
            sid="supplement."+hashlib.sha256(source.encode()).hexdigest()[:16]
            rows.append([sid,source,*(langs[lang] for lang in LOCALES)])
    if not all(all(isinstance(x,str) and x for x in row) for row in rows):raise SystemExit("Invalid value")
    for row in rows:
        src=row[1]
        if any(tokens(v)!=tokens(src) or v.count("\n")!=src.count("\n") or any(ord(c)<32 and c not in "\r\n\t" for c in v) for v in row[2:]):
            raise SystemExit("Unsafe marker, line break or control in "+row[0])
    unmapped=[m for m in misses if m[0] not in supplements]
    if args.audit:
        for source,path,line in unmapped:
            print(f"UNMAPPED {path}:{line} {source!r}")
    if args.audit:
        print(f"Literal fallback: {len(unmapped)} unmapped, {matched_english} looked up by their catalogued English template; {manifest_refs} checked indirect occurrence references. Indirect helper/forwarder expressions are not counted as guarded literal sites.")
        print("Exact-source values (not necessarily untranslated; also normal labels, shared terms or commands): "+", ".join(f"{lang}={sum(row[n+2]==row[1] for row in rows)}" for n,lang in enumerate(LOCALES)))
    if args.check and unmapped:
        raise SystemExit(f"{len(unmapped)} explicitly migrated literal calls would fall back; inspect with --audit")
    # JSON inside a Swift raw multiline literal. Choose enough hashes to preclude interpolation and escapes.
    data="[\n"+",\n".join(json.dumps(row,ensure_ascii=False,separators=(",",":")) for row in rows)+"\n]"
    hashes="#"
    while '"""'+hashes in data or '\\'+hashes in data: hashes+="#"
    doc='// Generated by tools/generate_interface_catalog.py; do not edit by hand.\n// Source SHA-256: '+SHA+'\n// Rows: '+str(len(rows))+'; column order: id, reference source, '+', '.join(LOCALES)+'.\n'
    doc+='enum EmbeddedInterfaceCatalog {\n    static let json = '+hashes+'"""\n'+data+'\n"""'+hashes+'\n}\n'
    # Git on Windows can present tracked text as CRLF. Generated canonical output is UTF-8 / LF.
    current=OUT.read_bytes().replace(b"\r\n",b"\n") if OUT.exists() else None
    if args.check:
        if current!=doc.encode():raise SystemExit("Catalog out of date")
    elif current!=doc.encode():
        # Readers must never see a partially written catalog during parallel QA.
        new=None
        try:
            with tempfile.NamedTemporaryFile(dir=OUT.parent,prefix=".interface-catalog-",delete=False) as f:
                new=Path(f.name);f.write(doc.encode())
            os.replace(new,OUT)
        finally:
            if new is not None:new.unlink(missing_ok=True)
    print(f"{len(rows)} presentation rows, {len(rows)*len(LOCALES)} localized values, {sites} literal call sites; {len(DENIED)} denied classification IDs")
if __name__=="__main__":
    main()
