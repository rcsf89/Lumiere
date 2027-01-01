#!/usr/bin/env python3
"""Check exact R10 nearest-neighbour RGBA mapping and the original FNV stamp,
compare optimized Swift timings on invented pixels only. No desktop or provider.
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

ROOT = Path(__file__).resolve().parents[2]
SCREEN = "Sources/LumiereWindows/WindowsScreenSource.swift"
PIXELS = "Sources/LumiereWindows/WindowsPixelPrivacy.swift"
STAMP = "Sources/LumiereWindows/WindowsLiveVision.swift"

DRIVER = r'''
import Foundation
import Dispatch
import LumiereCore
struct RawCapture { let rgba: [UInt8]; let width: Int; let height: Int }
private func originalDigest(_ bytes: Data) -> UInt64 {
    bytes.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
}
let iterations = Int(CommandLine.arguments[1])!
func emit(_ object:[String:Any]) throws {
    let encoded=try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys])
    print(String(decoding:encoded,as:UTF8.self))
}
func sourcePixels(_ w:Int,_ h:Int)->[UInt8] {
    var p=(0..<w*h*4).map { UInt8(truncatingIfNeeded: ($0*73) ^ ($0>>3)) }
    for y in 0..<min(11,h) { for x in 0..<min(7,w) {
        let i=(y*w+x)*4; p[i..<i+4]=[0x18,0x18,0x1C,0xFF]
    } }
    return p
}
let cases = [
    (1,1,1),(3,7,3),(7,3,3),(33,33,1),(97,1,13),(1,97,13),(17,19,4),
    (800,533,384),(1280,720,640),(1920,1080,768),(3840,2160,768)
]
for (width,height,limit) in cases {
    let src=sourcePixels(width,height)
    let raw=RawCapture(rgba:src,width:width,height:height)
    let old=R10Resampling.downscaled(raw,maxDimension:limit)
    guard let new=WindowsPixelPrivacy.downscaled(src,width:width,height:height,maxDimension:limit),
          new.0==old.0 && new.1==old.1 && new.2==old.2 else { fatalError("RGBA differs") }
    try emit(["shape":[width,height,limit],"output":[new.1,new.2],"bytes":new.0.count,"exactR10RGBA":true])
    if width>=800 {
        var baseline:[UInt64]=[], candidate:[UInt64]=[], sink:UInt64=0
        func timed(_ optimized:Bool,_ i:Int)->UInt64 {
            let start=DispatchTime.now().uptimeNanoseconds
            let output:([UInt8],Int,Int) = optimized
                ? WindowsPixelPrivacy.downscaled(src,width:width,height:height,maxDimension:limit)!
                : R10Resampling.downscaled(raw,maxDimension:limit)
            let ns=DispatchTime.now().uptimeNanoseconds-start
            sink &+= UInt64(output.0.count) &+ UInt64(output.0[i % output.0.count])
            return ns
        }
        for i in 0..<3 { _=timed(false,i); _=timed(true,i) }
        for i in 0..<iterations {
            if i%2==0 { baseline.append(timed(false,i)); candidate.append(timed(true,i)) }
            else { candidate.append(timed(true,i)); baseline.append(timed(false,i)) }
        }
        try emit(["benchmark":"nearest-"+String(width)+"x"+String(height)+"-"+String(limit),"count":iterations,
                  "bytes":new.0.count,"baselineNanos":baseline,"candidateNanos":candidate,"sink":sink])
    }
}
for length in [1,13,65_539,1_048_576,2_097_152] {
    let data=Data((0..<length).map { UInt8(truncatingIfNeeded: $0*73 ^ ($0>>3)) })
    guard let stamp=WindowsVisualStamp(data), stamp.fingerprint==originalDigest(data), stamp.count==data.count
    else { fatalError("digest differs") }
    try emit(["digestBytes":length,"exactOriginalFNV":true])
    if length>=1_048_576 {
        var baseline:[UInt64]=[], candidate:[UInt64]=[], sink:UInt64=0
        func timed(_ optimized:Bool)->UInt64 {
            let start=DispatchTime.now().uptimeNanoseconds
            let value=optimized ? WindowsVisualStamp(data)!.fingerprint : originalDigest(data)
            let ns=DispatchTime.now().uptimeNanoseconds-start
            sink &+= value
            return ns
        }
        for _ in 0..<3 { _=timed(false);_=timed(true) }
        for i in 0..<iterations {
            if i%2==0 { baseline.append(timed(false)); candidate.append(timed(true)) }
            else { candidate.append(timed(true)); baseline.append(timed(false)) }
        }
        try emit(["benchmark":"fnv-"+String(length),"count":iterations,"bytes":length,
                  "baselineNanos":baseline,"candidateNanos":candidate,"sink":String(sink)])
    }
}
precondition(WindowsPixelPrivacy.downscaled([],width:Int.max,height:2,maxDimension:4)==nil)
precondition(WindowsPixelPrivacy.downscaled([0,1,2],width:1,height:1,maxDimension:1)==nil)
precondition(WindowsVisualStamp(Data())==nil)
precondition(WindowsVisualStamp(Data(repeating:0,count:2_097_153))==nil)
try emit(["invalidInputsRefused":4])
'''

def stats(values):
    return statistics.median(values)/1e6, sorted(values)[(len(values)*95+99)//100-1]/1e6

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline",type=Path,required=True)
    parser.add_argument("--stamp-baseline",type=Path,help="R11 checkpoint before digest optimization (optional source verification)")
    parser.add_argument("--swiftc",default=shutil.which("swiftc"))
    parser.add_argument("--iterations",type=int,default=31)
    parser.add_argument("--temporary-root",type=Path)
    parser.add_argument("--evidence",type=Path)
    opts=parser.parse_args()
    if not opts.swiftc or opts.iterations<25:
        parser.error("Swift and >=25 paired iterations required")
    swiftc=Path(opts.swiftc).absolute()
    with zipfile.ZipFile(opts.baseline) as z:
        old=z.read(SCREEN)
    old_text=old.decode().replace("\r\n","\n")
    start=old_text.index("    private static func downscaled(")
    end=old_text.index("    private static func sampledChangeRatio",start)
    old_func=old_text[start:end].replace("private static func downscaled","static func downscaled",1)
    compiler=subprocess.check_output([str(swiftc),"--version"],text=True).strip()
    evidence={"recordedUTC":datetime.now(timezone.utc).isoformat(),"compiler":compiler,"optimization":"-O",
              "scope":"synthetic CPU nearest-neighbour RGBA and FNV only, not Windows capture or model timing",
              "baselineZipSHA256":hashlib.sha256(opts.baseline.read_bytes()).hexdigest(),
              "baselineScreenSHA256":hashlib.sha256(old).hexdigest(),
              "candidatePixelsSHA256":hashlib.sha256((ROOT/PIXELS).read_bytes()).hexdigest(),
              "candidateStampSHA256":hashlib.sha256((ROOT/STAMP).read_bytes()).hexdigest(),"results":[]}
    if opts.stamp_baseline:
        with zipfile.ZipFile(opts.stamp_baseline) as z:
            stamp=z.read(STAMP)
        expression=b"bytes.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }"
        assert expression in stamp and expression.decode() in DRIVER
        evidence["priorStampCheckpointSHA256"]=hashlib.sha256(opts.stamp_baseline.read_bytes()).hexdigest()
        evidence["priorStampSourceSHA256"]=hashlib.sha256(stamp).hexdigest()
    with TemporaryDirectory(prefix="r11-resample-fixture-",dir=opts.temporary_root) as tmp:
        d=Path(tmp).resolve()
        for source in [PIXELS,STAMP]: shutil.copyfile(ROOT/source,d/Path(source).name)
        (d/"main.swift").write_text(DRIVER+"\nenum R10Resampling {\n"+old_func+"}\n",encoding="utf-8")
        env=os.environ.copy()
        env.update(HOME=str(d),XDG_CACHE_HOME=str(d/"cache"),CLANG_MODULE_CACHE_PATH=str(d/"clang-cache"),
                   LD_LIBRARY_PATH=str(d)+os.pathsep+env.get("LD_LIBRARY_PATH",""))
        core=[str(ROOT/"Sources/LumiereCore/Model"/name) for name in ("Geometry.swift","Media.swift")]
        common=[str(swiftc),"-O","-swift-version","6","-module-cache-path",str(d/"module-cache")]
        subprocess.run(common+["-emit-library","-emit-module","-module-name","LumiereCore",
                               "-emit-module-path",str(d/"LumiereCore.swiftmodule"),"-o",str(d/"libLumiereCore.so")]+core,
                       cwd=d,env=env,check=True)
        executable=d/"fixture"
        subprocess.run(common+["-I",str(d),"-L",str(d),"-lLumiereCore","-o",str(executable),
                              str(d/"WindowsPixelPrivacy.swift"),str(d/"WindowsLiveVision.swift"),str(d/"main.swift")],
                       cwd=d,env=env,check=True)
        run=subprocess.run([str(executable),str(opts.iterations)],cwd=d,env=env,text=True,capture_output=True,check=True)
        samples=benchmarks=digests=invalid=0
        for line in run.stdout.splitlines():
            item=json.loads(line)
            if "benchmark" in item:
                old50,old95=stats(item["baselineNanos"]); new50,new95=stats(item["candidateNanos"])
                assert item["count"]==len(item["baselineNanos"])==len(item["candidateNanos"])==opts.iterations
                item.update(baselineP50Milliseconds=old50,baselineP95Milliseconds=old95,
                            candidateP50Milliseconds=new50,candidateP95Milliseconds=new95)
                print(f"{item['benchmark']}: n={opts.iterations}, bytes={item['bytes']}, "
                      f"p50/p95 {old50:.3f}/{old95:.3f} → {new50:.3f}/{new95:.3f} ms, speedup {old50/new50:.2f}x")
                benchmarks+=1
            elif "shape" in item: samples+=1
            elif "digestBytes" in item: digests+=1
            else: invalid=item["invalidInputsRefused"]
            evidence["results"].append(item)
        assert samples==11 and digests==5 and benchmarks==6 and invalid==4
        if opts.evidence:
            opts.evidence.write_text(json.dumps(evidence,indent=2,sort_keys=True)+"\n",encoding="utf-8")
        print(f"PASS: {samples} exact R10 resamples, {digests} exact original FNV, {invalid} invalid inputs refused.")
    return 0
if __name__=="__main__":
    raise SystemExit(main())
