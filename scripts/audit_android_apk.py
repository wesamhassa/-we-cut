#!/usr/bin/env python3
"""Read-only APK native-library compatibility audit; final gate is strict."""
import argparse
import struct
import zipfile
from pathlib import Path

PAGE=16384
def aligned_elf(reader):
    header=reader.read(64)
    if len(header)<64 or header[:4]!=b"\x7fELF" or header[4]!=2 or header[5] not in (1,2):
        return False
    endian="<" if header[5]==1 else ">"
    offset=struct.unpack_from(endian+"Q",header,32)[0]
    entsize,count=struct.unpack_from(endian+"HH",header,54)
    if entsize<56 or count==0 or count>4096 or offset>1048576:
        return False
    reader.seek(offset)
    found=False
    for _ in range(count):
        row=reader.read(entsize)
        if len(row)!=entsize:return False
        typ,flags,p_offset,vaddr,paddr,filesz,memsz,align=struct.unpack_from(endian+"IIQQQQQQ",row)
        if typ!=1:continue
        found=True
        if align<PAGE or align%PAGE or p_offset%PAGE!=vaddr%PAGE:return False
    return found

def run(apk,strict,expected_abi=None):
    errors=[]
    counts={}
    with zipfile.ZipFile(apk) as z, open(apk,"rb") as raw:
        for info in z.infolist():
            fields=info.filename.split("/")
            if len(fields)!=3 or fields[0]!="lib" or not fields[2].endswith(".so"):continue
            abi=fields[1]
            counts[abi]=counts.get(abi,0)+1
            if abi not in ("arm64-v8a","x86_64"):continue
            with z.open(info) as so:
                if not aligned_elf(so):errors.append("ELF 16KiB: "+info.filename)
            if info.compress_type==zipfile.ZIP_STORED:
                raw.seek(info.header_offset)
                local=raw.read(30)
                if len(local)!=30 or local[:4]!=b"PK\x03\x04":
                    errors.append("Invalid ZIP entry: "+info.filename);continue
                name,extra=struct.unpack_from("<HH",local,26)
                if (info.header_offset+30+name+extra)%PAGE:
                    errors.append("ZIP 16KiB: "+info.filename)
    print("APK native library ABI counts:",counts)
    if expected_abi:
        if set(counts) != {expected_abi}:
            raise SystemExit("Split ABI mismatch: expected " + expected_abi + ", observed " + str(counts))
    elif not counts.get("arm64-v8a"):errors.append("Missing arm64-v8a")
    for error in errors:print("COMPATIBILITY ISSUE:",error)
    if not errors:
        if expected_abi=="armeabi-v7a":print("32-bit ABI package verified; 64-bit alignment test not applicable.")
        else:print("Native 64-bit ELF/ZIP 16KiB alignment checks passed (runtime device testing still required).")
    if errors and strict:raise SystemExit("Final APK blocked by compatibility audit.")
    return errors

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("apk",type=Path)
    parser.add_argument("--strict",action="store_true")
    parser.add_argument("--expected-abi", choices=["armeabi-v7a","arm64-v8a","x86_64"])
    args=parser.parse_args()
    run(args.apk,args.strict,args.expected_abi)
