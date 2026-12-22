"""Mocked report and isolation checks. No device or installation."""
import copy
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
sys.path.insert(0,str(Path(__file__).resolve().parent))
import phone_codec_probe as probe

PACKAGE=probe.PREFIX+"012345abcdef"
DEVICE={"model":"TEST","sdk":35,"abi":"arm64-v8a"}
def sample():
    rows=[]
    for w,h,b in ((1920,1080,8000000),(3840,2160,24000000),(3840,2160,16000000),(3840,2160,12000000)):
        rows.append(dict(codec="test.hw",mime="video/avc",width=w,height=h,bitrate=b,fps=30,trial="encoded",
            frames=12,eos=True,eligible_like_wecut=True))
    return dict(schema=1,status="completed",model="TEST",sdk=35,rows=rows)

class ProbeTest(unittest.TestCase):
    def test_valid_and_negative_capability(self):
        probe.verify(sample(),DEVICE)
        d=sample();d["rows"][1].update(trial="not_attempted")
        probe.verify(d,DEVICE)
    def test_reject_invalid(self):
        changes=[lambda d:d.update(status="error"),lambda d:d.update(model="WRONG"),
          lambda d:d["rows"].pop(),lambda d:d["rows"].append(copy.deepcopy(d["rows"][0])),
          lambda d:d["rows"][1].update(frames=11),lambda d:d["rows"][1].update(eos=False)]
        for f in changes:
            d=sample();f(d)
            with self.assertRaises(ValueError):probe.verify(d,DEVICE)
    def test_usb_isolation_and_cleanup(self):
        def command(*args,**kwargs):
            calls.append(args)
            if args[-1]=="get-state":return "device"
            if args[-1]=="ro.product.model":return "TEST"
            if args[-1]=="ro.build.version.sdk":return "35"
            if args[-1]=="ro.kernel.qemu":return "0"
            if args[-1]=="ro.product.cpu.abi":return "arm64-v8a"
            if args[-3:-1]==("pm","path"):return "" if not any("install" in c for c in calls) else "package:/data/app/probe.apk"
            if "install" in args or "uninstall" in args:return "Success"
            if "start" in args:return "Status: ok"
            if "cat" in args:
                reads.append(args)
                if len(reads)==1:return "cat: files/codec-report.json: No such file or directory"
                if len(reads)==2:return ""
                return json.dumps(sample())
            raise AssertionError(args)
        calls=[];reads=[]
        with patch.object(probe,"run",side_effect=command),patch.object(probe.time,"sleep"):

            r=probe.run_phone("adb",Path("probe.apk"),PACKAGE)
        self.assertEqual(len(reads),3)
        self.assertFalse(r["release_approved"])
        self.assertEqual(calls[-1],("adb","-d","uninstall",PACKAGE))
        self.assertTrue(all("com.wecut.we_cut" not in a for c in calls for a in c))
    def test_report_readiness(self):
        for raw in ("","cat: No such file or directory","run-as: package is unknown","\r\n"):
            self.assertIsNone(probe.read_ready_report(raw))
        self.assertEqual(probe.read_ready_report("\ufeff  "+json.dumps(sample())),sample())
        with self.assertRaises(ValueError):probe.read_ready_report('{"schema":')
    def test_refuse_production(self):
        with patch.object(probe,"run") as r:
            with self.assertRaises(ValueError):probe.run_phone("adb",Path("probe.apk"),"com.wecut.we_cut")
            r.assert_not_called()
    def test_refuse_existing_install(self):
        result=["device","TEST","35","0","arm64-v8a","package:/existing.apk"]
        with patch.object(probe,"run",side_effect=result) as r:
            with self.assertRaises(ValueError):probe.run_phone("adb",Path("probe.apk"),PACKAGE)
            self.assertFalse(any("uninstall" in c.args for c in r.call_args_list))

if __name__=="__main__":unittest.main()
