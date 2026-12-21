#!/usr/bin/env python3
"""Configure the generated main manifest for explicit local-media privacy."""
from pathlib import Path
import xml.etree.ElementTree as ET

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
