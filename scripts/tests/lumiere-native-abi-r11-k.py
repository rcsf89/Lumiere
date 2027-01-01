#!/usr/bin/env python3
"""Read exact R10/K ZIPs: C export definitions, actual Clang imports and x64 layouts; never call native OS APIs."""
from __future__ import annotations
import argparse, hashlib, os, re, subprocess, tempfile, zipfile
from pathlib import Path

R10_SHA='c5505af9db893b179f7a53a90ee42d65e629419c25a954dc7fce4e19bdc3c33a'
K_SHA='fd5f72b8e2b2687b29a851aa7f37d4e83dfec76f7ed2148816ac473f79c48161'
HEADERS={'Sources/CWinNative/include/lumiere_win_native.h':'Sources/CWinNative/', 'Sources/CWinUIA/include/lumiere_uia.h':'Sources/CWinUIA/'}

def declarations(z, hdr):
    src=z.read(hdr).decode();src=re.sub(r'/\*.*?\*/','',src,flags=re.S);src=re.sub(r'//[^\n]*','',src)
    return {f:(ret,args) for ret,f,args in re.findall(r'(?m)^\s*([\w:* ]+)\s+(lumiere_[a-zA-Z0-9_]+)\s*\(([^;{}]*)\)\s*;',src)}

def signature(ret,args):
    def param(s):
        s=s.strip()
        if s!='void': s=re.sub(r'\b[A-Za-z_][A-Za-z0-9_]*$','',s).strip()
        return re.sub(r'\s+','',s)
    return re.sub(r'\s+','',ret), tuple(map(param,args.split(',')))

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--r10',type=Path,required=True);p.add_argument('--k',type=Path,required=True);p.add_argument('--swiftc',type=Path,required=True);a=p.parse_args();swift=a.swiftc.absolute()
    assert hashlib.sha256(a.r10.read_bytes()).hexdigest()==R10_SHA
    assert hashlib.sha256(a.k.read_bytes()).hexdigest()==K_SHA
    with zipfile.ZipFile(a.r10) as r10, zipfile.ZipFile(a.k) as k:
        total=0
        for hdr,prefix in HEADERS.items():
            previous,new=declarations(r10,hdr),declarations(k,hdr)
            changed=[f for f,s in new.items() if f not in previous or signature(*s)!=signature(*previous[f])]
            for f in changed:
                hits=[]
                for n in k.namelist():
                    if n.startswith(prefix) and n.endswith('.cpp'):
                        txt=k.read(n).decode()
                        m=re.search(r'(?m)^\s*(?:extern\s+"C"\s+)?([\w:* ]+)\s+'+re.escape(f)+r'\s*\(([^;{}]*)\)\s*\{',txt)
                        if m: hits.append((n,m[1],m[2]))
                assert len(hits)==1,(f,hits)
                assert signature(*new[f])==signature(hits[0][1],hits[0][2]),(f,new[f],hits[0])
                total+=1
            print(f'PASS {len(changed)} exact changed C export declarations/definitions: {hdr}', flush=True)
        assert total==29,total
        # Incidental header stubs only for unrelated unavailable WinSQLite; none
        # of these declarations or struct layouts depend on its content.
        with tempfile.TemporaryDirectory(prefix='r11-k-abi-') as name:
            d=Path(name);(d/'winsqlite').mkdir();(d/'winsqlite/winsqlite3.h').write_text('// Unused WinSQLite API, unavailable on Linux.\n')
            for hdr,module in [('Sources/CWinNative/include/lumiere_win_native.h','CWinNative'),('Sources/CWinUIA/include/lumiere_uia.h','CWinUIA')]:
                (d/Path(hdr).name).write_bytes(k.read(hdr))
            (d/'module.modulemap').write_text('module CWinNative { header "lumiere_win_native.h" export * }\nmodule CWinUIA { header "lumiere_uia.h" export * }\n')
            (d/'lumiere_capture_progress.h').write_bytes(k.read('Sources/CWinNative/lumiere_capture_progress.h'))
            (d/'Fixture.cpp').write_text('''#include "lumiere_uia.h"
#include "lumiere_win_native.h"
#include "lumiere_capture_progress.h"
#include <cstddef>
#include <type_traits>
#include <iostream>
static_assert(sizeof(void*) == 8 && sizeof(size_t) == 8);
static_assert(sizeof(lumiere_uia_selected_identity) == 24 && offsetof(lumiere_uia_selected_identity,raw_role)==16 && offsetof(lumiere_uia_selected_identity,subrole)==20);
static_assert(sizeof(lumiere_uia_whole_identity) == 24 && offsetof(lumiere_uia_whole_identity,raw_role)==16 && offsetof(lumiere_uia_whole_identity,subrole)==20);
static_assert(sizeof(lumiere_uia_media_slider_identity)==40 && offsetof(lumiere_uia_media_slider_identity,name_length)==8 && offsetof(lumiere_uia_media_slider_identity,compare_help)==16 && offsetof(lumiere_uia_media_slider_identity,help)==24 && offsetof(lumiere_uia_media_slider_identity,help_length)==32);
static_assert(sizeof(lumiere_uia_media_slider_reading)==56 && offsetof(lumiere_uia_media_slider_reading,left)==32 && offsetof(lumiere_uia_media_slider_reading,handle_generation)==48);
static_assert(sizeof(lumiere_reply_latency_summary)==32 && offsetof(lumiere_reply_latency_summary,p50_ms)==16 && offsetof(lumiere_reply_latency_summary,p95_ms)==24);
static_assert(std::is_same_v<lumiere_uia_mutation_check,int(*)(void*)>);
static_assert(std::is_same_v<decltype(&lumiere_uia_media_slider_read),int(*)(const char*,uintptr_t,int32_t,const lumiere_uia_media_slider_identity*,lumiere_uia_media_slider_reading*)>);
static_assert(std::is_same_v<decltype(&lumiere_uia_media_slider_step_checked),int(*)(const char*,uintptr_t,int32_t,const lumiere_uia_media_slider_identity*,const lumiere_uia_media_slider_reading*,int,double,double,lumiere_uia_mutation_check,void*)>);
static_assert(std::is_same_v<decltype(&lumiere_win_audio_input_start),void*(*)(const char*,int,int,lumiere_win_audio_chunk_callback,lumiere_win_audio_error_callback,void*)>);
constexpr bool guardTest(){ lumiere::CapturePacketProgress p(0); return p.live(4999) && !p.live(5000); }
static_assert(guardTest());
int main(){ std::cout << "PASS C++20 x64 struct layout and typed ABI declarations plus I capture progress header\\n"; }
''')
            (d/'Fixture.swift').write_text('''import CWinUIA
import CWinNative
// Type-check the exact imported signatures without linking or invoking them.
func scopedReceipts(_ id: String, _ token: UInt, _ pid: Int32, _ root: UnsafeMutableRawPointer?) {
    var generation: UInt64 = 0, type: Int32 = 0
    let check: lumiere_uia_mutation_check = { _ in 0 }
    let name: [UInt16] = [65], help: [UInt16] = [], value: [UInt16] = [66]
    _ = lumiere_uia_checkbox_state(id, token, pid, &generation)
    _ = lumiere_uia_checkbox_toggle_checked(id, token, pid, 0, generation, check, root)
    _ = lumiere_uia_selection_state(id, token, pid, 0, &generation, &type)
    _ = lumiere_uia_selection_select_checked(id, token, pid, 0, generation, type, check, root)
    name.withUnsafeBufferPointer { n in
        help.withUnsafeBufferPointer { h in
            value.withUnsafeBufferPointer { v in
                var selected = lumiere_uia_selected_identity()
                _ = lumiere_uia_selection_confirm_selected(id, token, pid, 0, generation, type,
                    n.baseAddress, n.count, 0, h.baseAddress, h.count, 0, v.baseAddress, v.count, &selected)
                var whole = lumiere_uia_whole_identity()
                _ = lumiere_uia_whole_value_confirm_equal(id, token, pid, 0, generation, type,
                    n.baseAddress, n.count, 0, h.baseAddress, h.count, v.baseAddress, v.count, &whole)
                _ = lumiere_uia_whole_value_compare(id, token, pid, 0, v.baseAddress, v.count, &generation, &type)
                _ = lumiere_uia_whole_value_set_checked(id, token, pid, 0, n.baseAddress, n.count,
                    v.baseAddress, v.count, generation, type, check, root)
                var identity = lumiere_uia_media_slider_identity()
                identity.name = n.baseAddress; identity.name_length = n.count; identity.compare_help = 0
                identity.help = h.baseAddress; identity.help_length = h.count
                var reading = lumiere_uia_media_slider_reading()
                _ = lumiere_uia_media_slider_read(id, token, pid, &identity, &reading)
                _ = lumiere_uia_media_slider_step_checked(id, token, pid, &identity, &reading, 1, 0.1, 0.5, check, root)
                let left: Int32 = selected.left, subrole: Int32 = whole.subrole
                let g: UInt64 = reading.handle_generation
                _ = (left,subrole,g)
            }
        }
    }
}
func nativeAudioAndVisual(_ id: String, _ handle: UnsafeMutableRawPointer?, _ token: UInt64, _ context: UnsafeMutableRawPointer?) {
    let chunk: lumiere_win_audio_chunk_callback = { _,_,_,_,_,_ in }
    let error: lumiere_win_audio_error_callback = { _,_,_ in }
    _ = lumiere_win_audio_input_start(id,16_000,1,chunk,error,context)
    lumiere_win_audio_input_stop(handle)
    lumiere_win_audio_output_request_stop(handle)
    lumiere_win_ui_bind_visual_mark(handle,token,token,token)
    lumiere_win_ui_end_visual_mark(handle,token,token,token)
    lumiere_win_ui_overlay_highlight(handle,1,2,3,4,0,token,token,token)
    lumiere_win_ui_overlay_pointer_intent(handle,1,2,token,token,token)
    lumiere_win_ui_pointer_update(handle,1,2,1,token,token,token)
    lumiere_win_ui_bind_reply_turn(handle,token,token,1)
    lumiere_win_ui_overlay_answer(handle,id,1,token,token)
}
''')
            subprocess.run(['g++','-std=c++20','-Wall','-Wextra','-Werror','-pedantic','-I',str(d),str(d/'Fixture.cpp'),'-o',str(d/'fixture')],check=True)
            subprocess.run([str(d/'fixture')],check=True)
            env=dict(os.environ,HOME=name,XDG_CACHE_HOME=str(d/'cache'),CLANG_MODULE_CACHE_PATH=str(d/'modules'))
            subprocess.run([str(swift),'-swift-version','6','-typecheck','-I',str(d),'-module-cache-path',str(d/'modules'),str(d/'Fixture.swift')],cwd=d,env=env,check=True)
            print('PASS Swift 6.4.4 actual archived headers imported + checked call signatures, no link/native call',flush=True)
if __name__=='__main__': main()
