#!/usr/bin/env python3
"""Matched optimized Swift projection for a 20,000-node synthetic UIA tree.
No COM, process enumeration, screenshots, model or desktop access.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
from tempfile import TemporaryDirectory
import zipfile

ROOT=Path(__file__).resolve().parents[2]
HELPER="Sources/LumiereWindows/WindowsSnapshotProjection.swift"
READER="Sources/LumiereWindows/WindowsAccessibilityReader.swift"
DRIVER=r'''
import Foundation
import Dispatch
import LumiereCore
let times=Int(CommandLine.arguments[1])!
let nodes=(0..<20_000).map { i in
    WindowsSnapshotElementJSON(id:"42,"+String(i),name:"Artificial control "+String(i),
        role:i%4==0 ? "Edit" : "Button",rect:[Double(i%500),Double(i%800),35,18],
        privacyRect:i%4==0 ? [Double(i%500),Double(i%800),35,18] : nil,
        enabled:i%7 != 0,focusable:true,focused:i==17,offscreen:i%3==0,
        password:i%8==0,value:"Synthetic sample "+String(i),depth:3,
        parent:i==0 ? nil : (i-1)/3,pid:Int32(100+i%8),className:"Sample",help:"Non-personal fixture",
        selected:i%10==0,actions:["AXPress"],framework:"Synthetic",automationID:String(i),web:false,
        dialog:false,scrolls:false,multiline:false,toggle:nil,range:nil)
}
let apps=(0..<8).map { AppRef(name:"synthetic",pid:Int32(100+$0)) }
func build(_ item:WindowsSnapshotElementJSON,_ id:ElementID,_ parent:ElementID?) -> ScreenElement {
    let frame=item.rect.flatMap { v -> Rect? in
        guard v.count==4 else {return nil}
        return .init(x:v[0],y:v[1],width:v[2],height:v[3])
    }
    return ScreenElement(id:id,role:item.role=="Edit" ? .textField : .button,rawRole:item.role,
        subrole:item.password ? "AXSecureTextField" : nil,title:item.name,value:item.password ? nil : item.value,
        help:item.help,frame:frame,isEnabled:item.enabled,isFocused:item.focused,isSelected:item.selected ?? false,
        actions:item.actions ?? [],parent:parent,depth:item.depth,app:apps[Int(item.pid)-100])
}
func baseline(_ nodes:[WindowsSnapshotElementJSON],_ include:Bool,_ roles:Set<ElementRole>?) -> [ScreenElement] {
    var elements=nodes.enumerated().map { index,element in build(element,ElementID(rawValue:element.id),nil) }
    for (index,element) in nodes.enumerated() {
        if let parent=element.parent,elements.indices.contains(parent) {elements[index].parent=elements[parent].id}
        _=index
    }
    if !include {elements=zip(elements,nodes).filter { !$1.offscreen }.map { $0.0 }}
    if let roles {elements=elements.filter { roles.contains($0.role) }}
    return elements
}
func emit(_ object:[String:Any]) throws {
    print(String(decoding:try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]),as:UTF8.self))
}
for (label,include,roles):(String,Bool,Set<ElementRole>?) in
    [("all-visible-filter",false,nil),("visible-buttons",false,[.button]),
     ("visible-text",false,[.textField]),("unfiltered-ordinary",true,nil)] {
    let expected=baseline(nodes,include,roles)
    let actual=WindowsSnapshotProjection.ordinary(nodes,includeOffscreen:include,roles:roles,build:build)
    precondition(expected==actual)
    var old:[UInt64]=[],new:[UInt64]=[],sink:UInt64=0
    func timed(_ candidate:Bool,_ i:Int)->UInt64 {
        let start=DispatchTime.now().uptimeNanoseconds
        let result=candidate ? WindowsSnapshotProjection.ordinary(nodes,includeOffscreen:include,roles:roles,build:build)
                             : baseline(nodes,include,roles)
        let elapsed=DispatchTime.now().uptimeNanoseconds-start
        sink &+= UInt64(result.count) &+ UInt64(result[i % result.count].id.rawValue.utf8.count)
        return elapsed
    }
    for i in 0..<3 {_=timed(false,i);_=timed(true,i)}
    for i in 0..<times {
        if i%2==0 {old.append(timed(false,i));new.append(timed(true,i))}
        else {new.append(timed(true,i));old.append(timed(false,i))}
    }
    try emit(["benchmark":label,"inputNodes":nodes.count,"outputNodes":actual.count,"exactOldProjection":true,
              "iterations":times,"baselineNanos":old,"candidateNanos":new,"sink":sink])
}
'''

def stats(values):
    return statistics.median(values)/1e6,sorted(values)[(len(values)*95+99)//100-1]/1e6

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline",type=Path,required=True,help="Pre-optimization C checkpoint ZIP")
    parser.add_argument("--swiftc",default=shutil.which("swiftc"))
    parser.add_argument("--temporary-root",type=Path)
    parser.add_argument("--iterations",type=int,default=31)
    parser.add_argument("--evidence",type=Path)
    opt=parser.parse_args()
    if not opt.swiftc or opt.iterations<25:
        parser.error("Swift and >=25 paired iterations required")
    swiftc=Path(opt.swiftc).absolute()
    with zipfile.ZipFile(opt.baseline) as z: old=z.read(READER)
    assert b"zip(elements, decoded.elements).filter" in old and b"elements = elements.filter" in old
    evidence={"recordedUTC":datetime.now(timezone.utc).isoformat(),
      "compiler":subprocess.check_output([str(swiftc),"--version"],text=True).strip(),
      "scope":"synthetic ordinary projection only, 20k wire nodes, identical mock construction/metadata",
      "optimization":"-O","baselineZipSHA256":hashlib.sha256(opt.baseline.read_bytes()).hexdigest(),
      "baselineReaderSHA256":hashlib.sha256(old).hexdigest(),
      "candidateReaderSHA256":hashlib.sha256((ROOT/READER).read_bytes()).hexdigest(),
      "candidateProjectionSHA256":hashlib.sha256((ROOT/HELPER).read_bytes()).hexdigest(),"results":[]}
    with TemporaryDirectory(prefix="r11-uia-projection-fixture-",dir=opt.temporary_root) as tmp:
        d=Path(tmp).resolve()
        shutil.copyfile(ROOT/HELPER,d/"WindowsSnapshotProjection.swift")
        (d/"main.swift").write_text(DRIVER,encoding="utf-8")
        env=os.environ.copy()
        env.update(HOME=str(d),XDG_CACHE_HOME=str(d/"cache"),CLANG_MODULE_CACHE_PATH=str(d/"clang-cache"),
                   LD_LIBRARY_PATH=str(d)+os.pathsep+env.get("LD_LIBRARY_PATH",""))
        common=[str(swiftc),"-O","-swift-version","6","-module-cache-path",str(d/"module-cache")]
        subprocess.run(common+["-emit-library","-emit-module","-module-name","LumiereCore","-emit-module-path",
                               str(d/"LumiereCore.swiftmodule"),"-o",str(d/"libLumiereCore.so"),
                               str(ROOT/"Sources/LumiereCore/Model/Geometry.swift")],cwd=d,env=env,check=True)
        executable=d/"fixture"
        subprocess.run(common+["-I",str(d),"-L",str(d),"-lLumiereCore","-o",str(executable),
                              str(d/"WindowsSnapshotProjection.swift"),str(d/"main.swift")],cwd=d,env=env,check=True)
        run=subprocess.run([str(executable),str(opt.iterations)],cwd=d,env=env,text=True,capture_output=True,check=True)
        for line in run.stdout.splitlines():
            item=json.loads(line)
            base50,base95=stats(item["baselineNanos"]); new50,new95=stats(item["candidateNanos"])
            item.update(baselineP50Milliseconds=base50,baselineP95Milliseconds=base95,
                        candidateP50Milliseconds=new50,candidateP95Milliseconds=new95)
            assert item["exactOldProjection"] and len(item["baselineNanos"])==len(item["candidateNanos"])==opt.iterations
            print(f"{item['benchmark']}: n={opt.iterations}, input={item['inputNodes']}, output={item['outputNodes']}, "
                  f"p50/p95 {base50:.3f}/{base95:.3f} → {new50:.3f}/{new95:.3f} ms, speedup {base50/new50:.2f}x")
            evidence["results"].append(item)
        assert len(evidence["results"])==4
        if opt.evidence:
            opt.evidence.write_text(json.dumps(evidence,indent=2,sort_keys=True)+"\n",encoding="utf-8")
        print("PASS: all projected elements, identity, parent, filtered order and metadata match previous sequence.")
    return 0
if __name__=="__main__":
    raise SystemExit(main())
