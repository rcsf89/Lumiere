#!/usr/bin/env python3
"""Compare exact R10 stored-PNG bytes with production R11, independently decode,
and interleave matched optimized Swift timings on invented RGBA only.
Requires baseline ZIP and Swift 6+. No screenshots, credentials or providers.
"""
import argparse
import base64
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
import statistics
import struct
import subprocess
from tempfile import TemporaryDirectory
import zipfile
import zlib

ROOT = Path(__file__).resolve().parents[2]
ENCODER = "Sources/LumiereWindows/PNGEncoder.swift"
SWIFT_DRIVER = r'''
import Foundation
import Dispatch

let definitions = [
 ("one",1,1,1), ("odd-masked",7,5,11), ("previous-block",54,302,17),
 ("exact-block",64,255,23), ("two-blocks",64,510,37), ("next-block",16_384,1,41),
 ("odd-cross-block",247,85,51), ("filter-split",1,13_108,73),
 ("noisy",768,432,81), ("large",1920,1080,99)
]
func makePixels(_ w: Int,_ h: Int,_ seed: Int) -> [UInt8] {
    var rgba = (0..<w*h*4).map { UInt8(truncatingIfNeeded: ($0*73) ^ ($0>>3) ^ seed) }
    for y in 0..<min(3,h) {
        for x in 0..<min(2,w) {
            let i=(y*w+x)*4
            rgba[i..<i+4]=[0x18,0x18,0x1C,0xFF]
        }
    }
    return rgba
}
let arguments = Array(CommandLine.arguments.dropFirst())
let iterations = Int(arguments.first ?? "31")!
func emit(_ object:[String:Any]) throws {
  let data=try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys])
  print(String(decoding:data,as:UTF8.self))
}
for (label,w,h,seed) in definitions {
    let source=makePixels(w,h,seed)
    let baseline=PNGEncoderR10.encodeRGBA(width:w,height:h,rgba:source)
    guard let candidate=PNGEncoder.encodeRGBA(width:w,height:h,rgba:source), candidate==baseline else {
        fatalError("PNG bytes differ: " + label)
    }
    try emit(["label":label,"width":w,"height":h,"seed":seed,"encodedBytes":candidate.count,
              "base64":candidate.base64EncodedString()])
    // Time only the encoding operation; alternate ordering and consume the
    // result outside each timed interval. Warm both paths before measurement.
    if label=="noisy" || label=="large" || label=="odd-cross-block" {
        var old:[UInt64]=[], new:[UInt64]=[]
        var sink:UInt64=0
        func measure(_ current: Bool,_ index:Int) -> UInt64 {
            let start=DispatchTime.now().uptimeNanoseconds
            let encoded:Data
            if current { encoded=PNGEncoder.encodeRGBA(width:w,height:h,rgba:source)! }
            else { encoded=PNGEncoderR10.encodeRGBA(width:w,height:h,rgba:source) }
            let elapsed=DispatchTime.now().uptimeNanoseconds-start
            sink &+= UInt64(encoded.count) &+ UInt64(encoded[index % encoded.count])
            return elapsed
        }
        for i in 0..<3 { _=measure(false,i); _=measure(true,i) }
        for i in 0..<iterations {
            if i%2==0 { old.append(measure(false,i)); new.append(measure(true,i)) }
            else { new.append(measure(true,i)); old.append(measure(false,i)) }
        }
        try emit(["benchmark":label,"iterations":iterations,"bytes":candidate.count,"oldNanos":old,
                  "newNanos":new,"sink":sink])
    }
}
// No allocation/overflow from adversarial synthetic shape; valid one-pixel fixture unchanged.
for (w,h) in [(0,1),(-1,1),(1,0),(Int.max,Int.max),(Int(Int32.max)+1,1),
              (Int(Int32.max),Int(Int32.max)),(65_536,65_536),(2,2)] {
    precondition(PNGEncoder.encodeRGBA(width:w,height:h,rgba:[])==nil)
}
precondition(PNGEncoder.encodeRGBA(width:1,height:1,rgba:[0,1,2])==nil)
try emit(["invalidInputsRefused":9])
'''

def decode_reference(item):
    data = base64.b64decode(item["base64"], validate=True)
    assert len(data) == item["encodedBytes"]
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    position = 8
    types, idat = [], b""
    while position < len(data):
        length, = struct.unpack_from(">I", data, position)
        kind = data[position+4:position+8]
        payload = data[position+8:position+8+length]
        crc, = struct.unpack_from(">I", data, position+8+length)
        assert zlib.crc32(kind + payload) == crc
        types.append(kind)
        if kind == b"IHDR":
            assert struct.unpack(">IIBBBBB", payload) == (item["width"], item["height"],8,6,0,0,0)
        elif kind == b"IDAT":
            idat = payload
        position += length + 12
    assert types == [b"IHDR", b"IDAT", b"IEND"] and position == len(data)
    # Independent decoder validates DEFLATE lengths, Adler and zlib.
    raw = zlib.decompress(idat)
    width, height, seed = item["width"], item["height"], item["seed"]
    pixels = bytearray(((i*73) ^ (i>>3) ^ seed) & 255 for i in range(width*height*4))
    for y in range(min(3,height)):
        for x in range(min(2,width)):
            i=(y*width+x)*4
            pixels[i:i+4]=b"\x18\x18\x1c\xff"
    assert len(raw) == height*(1+width*4)
    for y in range(height):
        i = y*(1+4*width)
        assert raw[i] == 0 and raw[i+1:i+1+4*width] == pixels[y*width*4:(y+1)*width*4]
    return len(data)

def percentiles(ns):
    sorted_ns = sorted(ns)
    return (statistics.median(ns)/1e6, sorted_ns[(len(ns)*95+99)//100-1]/1e6)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, required=True)
    parser.add_argument("--swiftc", default=shutil.which("swiftc"))
    parser.add_argument("--temporary-root", type=Path)
    parser.add_argument("--iterations", type=int, default=31)
    parser.add_argument("--evidence", type=Path, help="Optional JSON: source hashes, byte checks and raw timings only")
    opts = parser.parse_args()
    if not opts.swiftc or opts.iterations < 25:
        parser.error("Swift compiler and >=25 paired iterations are required")
    swiftc = Path(opts.swiftc).absolute()
    with zipfile.ZipFile(opts.baseline) as z:
        old_bytes = z.read(ENCODER)
        old_source = old_bytes.decode().replace("enum PNGEncoder {","enum PNGEncoderR10 {",1)
    compiler = subprocess.check_output([str(swiftc),"--version"],text=True).strip()
    evidence = {
        "scope": "synthetic stored-PNG fallback only; no Windows capture, WIC, model or end-to-end latency",
        "recordedUTC": datetime.now(timezone.utc).isoformat(),
        "compiler": compiler, "optimization": "-O", "iterations": opts.iterations,
        "baselineZipSHA256": hashlib.sha256(opts.baseline.read_bytes()).hexdigest(),
        "baselineEncoderSHA256": hashlib.sha256(old_bytes).hexdigest(),
        "candidateEncoderSHA256": hashlib.sha256((ROOT/ENCODER).read_bytes()).hexdigest(),
        "candidateCallerSHA256": hashlib.sha256((ROOT/"Sources/LumiereWindows/WindowsScreenSource.swift").read_bytes()).hexdigest(),
        "fixtureChecks": [], "pairedBenchmarks": []
    }
    with TemporaryDirectory(prefix="r11-png-fixture-",dir=opts.temporary_root) as tmp:
        d=Path(tmp).resolve()
        (d/"PNGEncoderR10.swift").write_text(old_source)
        shutil.copyfile(ROOT/ENCODER,d/"PNGEncoder.swift")
        (d/"main.swift").write_text(SWIFT_DRIVER)
        env=os.environ.copy()
        env.update(CLANG_MODULE_CACHE_PATH=str(d/"clang-cache"),
                   XDG_CACHE_HOME=str(d/"cache"), HOME=str(d))
        exe=d/"png_fixture"
        subprocess.run([str(swiftc),"-O","-swift-version","6","-module-cache-path",str(d/"module-cache"),
                        str(d/"PNGEncoderR10.swift"),str(d/"PNGEncoder.swift"),str(d/"main.swift"),"-o",str(exe)],
                       env=env,cwd=d,check=True)
        run=subprocess.run([str(exe),str(opts.iterations)],env=env,cwd=d,check=True,text=True,capture_output=True)
        cases,benchmarks,invalid=0,0,0
        for line in run.stdout.splitlines():
            item=json.loads(line)
            if "base64" in item:
                count=decode_reference(item)
                print(f"{item['label']}: exact baseline bytes, independent zlib/CRC/RGBA OK ({count:,} bytes)")
                evidence["fixtureChecks"].append({
                    k:item[k] for k in ("label","width","height","seed","encodedBytes")
                } | {
                    "pngSHA256": hashlib.sha256(base64.b64decode(item["base64"])).hexdigest(),
                    "exactR10Bytes": True, "crcZlibAndEveryRGBAPixel": True
                })
                cases+=1
            elif "benchmark" in item:
                assert len(item["oldNanos"])==len(item["newNanos"])==opts.iterations and item["sink"]>0
                old50,old95=percentiles(item["oldNanos"])
                new50,new95=percentiles(item["newNanos"])
                print(f"{item['benchmark']} | n={opts.iterations} matched | bytes={item['bytes']} | "
                      f"R10 p50/p95={old50:.3f}/{old95:.3f} ms | "
                      f"R11 p50/p95={new50:.3f}/{new95:.3f} ms | median speedup={old50/new50:.2f}x")
                evidence["pairedBenchmarks"].append(item | {
                    "r10P50Milliseconds":old50, "r10P95Milliseconds":old95,
                    "r11P50Milliseconds":new50, "r11P95Milliseconds":new95
                })
                benchmarks+=1
            else:
                invalid=item["invalidInputsRefused"]
        assert cases==10 and benchmarks==3 and invalid==9
        evidence["invalidInputsRefused"]=invalid
        if opts.evidence:
            opts.evidence.write_text(json.dumps(evidence,indent=2,sort_keys=True)+"\n",encoding="utf-8")
        print(f"PASS: {cases} byte-identical independent decodes, {invalid} invalid inputs refused, "
              f"{benchmarks} matched {opts.iterations}-iteration -O benchmarks")
    return 0
if __name__=="__main__":
    raise SystemExit(main())
