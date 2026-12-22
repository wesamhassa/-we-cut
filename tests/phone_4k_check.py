"""No phone required. These checks never invoke ADB, Flutter or Gradle."""
from copy import deepcopy
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
from phone_4k import INPUT, MAIN, Usb, exercise, prepare_gradle, verify, verify_badging

PACKAGE=MAIN+".qa012345abcdef"
BADGING=f"package: name='{PACKAGE}' versionCode='3'\napplication-debuggable\nlaunchable-activity: name='{MAIN}.MainActivity'"
GRADLE='applicationId = "com.wecut.we_cut"\nminSdk = flutter.minSdkVersion'


def samples(seconds=300):
    fixtures=[]
    rows=[]
    for height,width,n,kbps in [(1080,1920,4,8000),(2160,3840,seconds,24000)]:
        sha=("a" if height==1080 else "b")*64
        fixtures.append(dict(height=height,seconds=n,frames=n*30,sha256=sha))
        for auto in (False,True):
            rows.append(dict(height=height,width=width,fps=30,video_kbps=kbps,frames=n*30,
                samples=n*48000,auto=auto,hardware_attempted=auto,engine="ffmpeg",
                fast_start=True,ssim=.98,min_frame_ssim=.95,elapsed_ms=n*1000,
                duration_ms=n*1000,bytes=100000,real_time_factor=1.0,watermark_ink=[5000]*(3 if height==1080 else 5),
                audio_windows=[dict(tone=.999,gain=1.0) for _ in range(n)],
                source_sdr_eligible=True,optimized_watermark=True,source_sha256=sha,
                encoder_threads=1,rss_baseline_kib=100,rss_sampled_peak_kib=200,rss_samples=10,
                peak_rss_before_kib=100,peak_rss_after_kib=200,source_audio_rms=.088,
                source_audio_tone_energy=.999,audio_tone_energy=.999,audio_gain_ratio=1.0))
    return (dict(status="passed",encoder="libopenh264",native_notice_registry=True,native_notice_count=72,
        arabic_text_aspect=True,arabic_text_overlay=True,clean_output=True,pre_cancellation=True,
        exports=[dict(watermark_ink=[20]*3) for _ in range(4)],source_unchanged=True,
        high_resolution=dict(fixture_recipe=3,uhd_seconds=seconds,rows=rows,
        active_4k_cancellation=True,source_unchanged=True)),dict(recipe=3,fixtures=fixtures))


class UsbTest(unittest.TestCase):
    def test_wait_recovers_final_report_after_log_rotation(self):
        usb=Usb("unused")
        usb.run=Mock(side_effect=["15148", "", json.dumps({"status":"passed","result":42})])
        with patch("phone_4k.time.monotonic",side_effect=[0,31,31]), patch("phone_4k.time.sleep"):
            self.assertEqual(usb.wait(PACKAGE,3600)["result"],42)
        self.assertIn("report.json",usb.run.call_args.args[-1])

    def test_transport(self):
        usb=Usb("unused")
        usb.run=Mock(side_effect=["device","emulator-5554"])
        with self.assertRaises(ValueError):
            usb.connect()
        usb.run=Mock(side_effect=["device","192.0.2.1:5555"])
        with self.assertRaises(ValueError):
            usb.connect()
        usb.run=Mock(side_effect=["device","TEST_USB_1"])
        usb.connect()
        self.assertEqual(usb.serial,"TEST_USB_1")

    def test_device(self):
        usb=Usb("unused")
        props=["arm64-v8a","Android Phone","Test","35","0","","mtk","phone","data 80000000 40000000 40000000 50% /data"]
        usb.run=Mock(side_effect=props)
        self.assertEqual(usb.inspect(600)["abi"],"arm64-v8a")
        for index,value in [(0,"x86_64"),(3,"21"),(4,"1"),(5,"1"),(6,"ranchu"),(8,"data 80000 40000 40000 50% /data")]:
            bad=props.copy()
            bad[index]=value
            usb.run=Mock(side_effect=bad)
            with self.assertRaises(ValueError):
                usb.inspect(300)

    def test_isolation(self):
        self.assertIn(PACKAGE,prepare_gradle(GRADLE,PACKAGE))
        verify_badging(BADGING,PACKAGE)
        for bad in (MAIN,"",MAIN+".qa123",PACKAGE+"0"):
            with self.assertRaises(ValueError):
                prepare_gradle(GRADLE,bad)
            with self.assertRaises(ValueError):
                verify_badging(BADGING.replace(PACKAGE,bad),PACKAGE)
        with self.assertRaises(ValueError):
            verify_badging(BADGING.replace("application-debuggable",""),PACKAGE)
        with self.assertRaises(ValueError):
            prepare_gradle(GRADLE*2,PACKAGE)

    def test_no_unrelated_uninstall(self):
        usb=Mock()
        usb.run.return_value="package:/data/app/installed/base.apk"
        with self.assertRaises(ValueError):
            exercise(usb,"unused",MAIN,None,None,300,True)
        usb.run.assert_not_called()
        with self.assertRaises(ValueError):
            exercise(usb,"unused",PACKAGE,None,None,300,True)
        self.assertEqual(usb.run.call_count,1)
        usb.run.reset_mock()
        usb.run.side_effect=["","Failure"]
        with self.assertRaises(ValueError):
            exercise(usb,"unused",PACKAGE,None,None,300,True)
        self.assertEqual(usb.run.call_count,2)

    def test_cleanup_on_failure(self):
        usb=Mock()
        usb.run.side_effect=["","Success","package:/data/app/test/base.apk","Success"]
        usb.push.side_effect=ValueError("Transfer mismatch")
        with self.assertRaisesRegex(ValueError,"Transfer"):
            exercise(usb,"unused",PACKAGE,None,None,300,True)
        usb.run.assert_called_with("uninstall",PACKAGE,timeout=120)

    def test_binary_transfer_and_fail_closed_cleanup(self):
        with tempfile.TemporaryDirectory() as temp:
            fixtures=Path(temp)
            manifest={"fixtures":[]}
            for height in (1080,2160):
                data=bytes(range(256))*height  # CR/LF, NUL, 0x1a and all other byte values
                (fixtures/f"source_{height}.mp4").write_bytes(data)
                manifest["fixtures"].append(dict(height=height,sha256=hashlib.sha256(data).hexdigest()))
            for corrupt in (None,"staging","app-private"):
                with self.subTest(corrupt=corrupt):
                    usb=Usb("unused")
                    directories=set()
                    staged_files={}
                    private_files={}
                    def run(*args,**kwargs):
                        if args==("shell","run-as",PACKAGE,"mkdir","-p",INPUT):
                            return ""
                        if args[:2]==("shell","mkdir"):
                            assert re.fullmatch(r"/data/local/tmp/wecut-qa-[0-9a-f]{24}",args[2])
                            assert args[2] not in directories
                            directories.add(args[2])
                        elif args[0]=="push":
                            assert args[2].rsplit("/",1)[0] in directories
                            data=Path(args[1]).read_bytes()
                            staged_files[args[2]]=data+(b"corrupt" if corrupt=="staging" else b"")
                        elif args[:2]==("exec-out","sha256sum"):
                            return hashlib.sha256(staged_files[args[2]]).hexdigest()+"  "+args[2]
                        elif args[:2]==("shell","-T"):
                            assert kwargs["stdin"]==subprocess.DEVNULL
                            match=re.fullmatch(r"cat (/data/local/tmp/wecut-qa-[0-9a-f]{24}/payload.bin) \| run-as "
                                                 +re.escape(PACKAGE)+r" sh -c 'cat > ("+INPUT+r"/source_(?:1080|2160)\.mp4)'",args[2])
                            assert match
                            private_files[match[2]]=staged_files[match[1]]+(b"corrupt" if corrupt=="app-private" else b"")
                        elif args[:4]==("exec-out","run-as",PACKAGE,"sha256sum"):
                            return hashlib.sha256(private_files[args[4]]).hexdigest()+"  "+args[4]
                        elif args[:3]==("shell","rm","-f"):
                            staged_files.pop(args[3],None)
                        elif args[:2]==("shell","rmdir"):
                            assert not any(p.startswith(args[2]+"/") for p in staged_files)
                            directories.remove(args[2])
                        else:
                            self.fail(f"Unexpected command: {args}")
                        return ""
                    usb.run=Mock(side_effect=run)
                    if corrupt:
                        with self.assertRaisesRegex(ValueError,"USB transfer mismatch.*"+corrupt):
                            usb.push(PACKAGE,fixtures,manifest)
                        if corrupt=="staging":
                            self.assertFalse(private_files)
                    else:
                        usb.probe_binary_transfer()
                        usb.push(PACKAGE,fixtures,manifest)
                        for height in (1080,2160):
                            name=f"source_{height}.mp4"
                            self.assertEqual(private_files[INPUT+"/"+name],(fixtures/name).read_bytes())
                    self.assertFalse(staged_files)
                    self.assertFalse(directories)

    def test_reject_non_test_transfer(self):
        usb=Usb("unused")
        usb.run=Mock()
        with self.assertRaisesRegex(ValueError,"non-test package"):
            usb.push(MAIN,None,None)
        usb.run.assert_not_called()

    def test_report(self):
        for n in (300,600):
            r,m=samples(n)
            verify(r,m,n,True)
            with self.assertRaises(ValueError):
                verify(r,m,n,False)
            for mutate in (
                lambda row:row["audio_windows"][-1].update(tone=.02),
                lambda row:row.update(frames=n*30-1),
                lambda row:row["watermark_ink"].pop(),
                lambda row:row.update(duration_ms=n*1000-1000),
                lambda row:row.update(source_sha256="c"*64)):
                bad=deepcopy(r)
                mutate(bad["high_resolution"]["rows"][-1])
                with self.assertRaises(ValueError):
                    verify(bad,m,n,True)


if __name__=="__main__":
    unittest.main()
