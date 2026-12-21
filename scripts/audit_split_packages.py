#!/usr/bin/env python3
"""Internal CI size budget; a universal 252 MB previous build is the baseline."""
import argparse
from pathlib import Path
import zipfile

ABIS=("arm64-v8a","armeabi-v7a","x86_64")
BASELINE=252_000_000

def report(directory, baseline=BASELINE):
    sizes={}
    for abi in ABIS:
        apk=directory/f"app-{abi}-release.apk"
        if not apk.is_file():
            raise ValueError("Missing "+abi)
        with zipfile.ZipFile(apk) as z:
            found={x.filename.split("/")[1] for x in z.infolist() if x.filename.startswith("lib/") and x.filename.endswith(".so") and len(x.filename.split("/"))==3}
        if found!={abi}:
            raise ValueError(f"Unexpected ABI payload in {abi}: {found}")
        size=apk.stat().st_size
        if size<=0 or size>=baseline:
            raise ValueError(f"Split {abi} does not improve on universal baseline: {size}")
        sizes[abi]=size
        print(f"WE_CUT_SIZE {abi} {size} bytes ({size/1_000_000:.2f} MB, {(1-size/baseline)*100:.1f}% below 252 MB universal baseline)")
    return sizes

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("directory",type=Path)
    report(parser.parse_args().directory)
