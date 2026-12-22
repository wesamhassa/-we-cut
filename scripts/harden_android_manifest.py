#!/usr/bin/env python3
"""Configure the generated main manifest for explicit local-media privacy."""
from pathlib import Path
import argparse
import xml.etree.ElementTree as ET

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument("--isolated-qa",action="store_true",help="Do not register production share or auth callbacks")
isolated=parser.parse_args().isolated_qa

NS = "{http://schemas.android.com/apk/res/android}"
ET.register_namespace("android", NS[1:-1])
root = Path("android/app/src/main")
manifest = root / "AndroidManifest.xml"
tree = ET.parse(manifest)
app = tree.getroot().find("application")
assert app is not None
app.set(NS+"allowBackup", "false")
app.set(NS+"usesCleartextTraffic", "false")
app.set(NS+"fullBackupContent", "@xml/wecut_backup_rules")
app.set(NS+"dataExtractionRules", "@xml/wecut_extraction_rules")
activity=next((a for a in app.findall("activity") if a.get(NS+"name", "").endswith(".MainActivity")),None)
if activity is None:
    raise ValueError("Generated MainActivity missing")
def has_filter(action, **data):
    return any(any(a.get(NS+"name")==action for a in f.findall("action")) and
               any(all(d.get(NS+k)==v for k,v in data.items()) for d in f.findall("data"))
               for f in activity.findall("intent-filter"))
def add_filter(action, categories, **data):
    if has_filter(action,**data):
        return
    f=ET.SubElement(activity,"intent-filter")
    ET.SubElement(f,"action",{NS+"name":action})
    for name in categories:
        ET.SubElement(f,"category",{NS+"name":name})
    ET.SubElement(f,"data",{NS+k:v for k,v in data.items()})
if not isolated:
    for mime in ("audio/*","video/*","text/plain"):
        add_filter("android.intent.action.SEND",("android.intent.category.DEFAULT",),mimeType=mime)
    add_filter("android.intent.action.VIEW",("android.intent.category.DEFAULT","android.intent.category.BROWSABLE"),
               scheme="com.wecut.app",host="login-callback")
    # Let Supabase's app_links handle auth redirects instead of Flutter's router.
    meta=next((m for m in activity.findall("meta-data") if m.get(NS+"name")=="flutter_deeplinking_enabled"),None)
    if meta is None:
        meta=ET.SubElement(activity,"meta-data",{NS+"name":"flutter_deeplinking_enabled"})
    meta.set(NS+"value","false")
# Exclude local media, settings, and all app-owned databases/preferences from
# cloud and device-transfer backup rules, including OEMs with D2D differences.
domains = ("root", "file", "database", "sharedpref", "external",
           "device_root", "device_file", "device_database", "device_sharedpref")
def exclude(parent):
    for domain in domains:
        ET.SubElement(parent,"exclude",{"domain":domain,"path":"."})
xml = root / "res/xml"
xml.mkdir(parents=True, exist_ok=True)
legacy=ET.Element("full-backup-content")
exclude(legacy)
modern=ET.Element("data-extraction-rules")
exclude(ET.SubElement(modern, "cloud-backup"))
exclude(ET.SubElement(modern, "device-transfer"))
ET.ElementTree(legacy).write(xml/"wecut_backup_rules.xml",encoding="utf-8",xml_declaration=True)
ET.ElementTree(modern).write(xml/"wecut_extraction_rules.xml",encoding="utf-8",xml_declaration=True)
tree.write(manifest,encoding="utf-8",xml_declaration=True)
assert app.get(NS+"allowBackup")=="false" and app.get(NS+"usesCleartextTraffic")=="false"
print("Privacy manifest and backup exclusion rules configured.")
