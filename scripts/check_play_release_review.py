#!/usr/bin/env python3
"""Fail closed on unreviewed Google Play production distribution.
Records evidence, not a legal decision. Never set approved automatically.
"""
import argparse
import json
import re
from pathlib import Path

CERT = "2e51204497ade7e7c61221464e3746ab67edc1c3eade58da31477a31a585921c"
SHA = re.compile(r"[0-9a-f]{64}")
FIELDS = (
    "open_source_and_license_compatibility",
    "corresponding_source_and_relinking",
    "patents_and_codec_rights_worldwide",
    "third_party_content_and_link_download_rights",
    "privacy_policy_and_data_safety",
    "account_deletion_in_app_and_web",
    "security_and_asset_review",
    "play_signing_certificate_continuity",
    "play_upload_key_and_console_access",
    "paid_distribution_and_store_declarations",
    "signed_device_update_and_regression_QA",
)

def nonempty(value):
    return isinstance(value, str) and bool(value.strip()) and value.strip().lower() not in {
        "pending", "tbd", "unknown", "n/a", "none", "placeholder", "approved"
    }

def errors(review, inventory_digest=None):
    problems = []
    if review.get("schema") != 1 or review.get("status") != "approved":
        problems.append("Commercial review is not approved")
    scope = review.get("scope") or {}
    if not isinstance(scope, dict) or (scope.get("territories"), scope.get("channel"), scope.get("commercial")) != ("worldwide", "google-play", True):
        problems.append("Commercial review does not match worldwide Google Play distribution")
    if review.get("developer_account") != "verified":
        problems.append("Google Play developer account not verified")
    if review.get("original_apk_certificate_sha256") != CERT:
        problems.append("Original signing certificate mismatch")
    if not nonempty(review.get("reviewed_by")):
        problems.append("Qualified review identity missing")
    digest = review.get("approved_inventory_sha256")
    if not isinstance(digest, str) or SHA.fullmatch(digest) is None:
        problems.append("Exact reviewed Play candidate inventory SHA-256 missing")
    if inventory_digest is None or not SHA.fullmatch(inventory_digest) or digest != inventory_digest:
        problems.append("Actual Play candidate inventory does not match reviewed inventory")
    approval = review.get("owner_release_authorization")
    if not isinstance(approval, dict) or not nonempty(approval.get("reference")) or approval.get("decision") != "authorize-production-after-review":
        problems.append("Explicit production authorization missing")
    evidence = review.get("evidence") or {}
    if not isinstance(evidence, dict):
        evidence = {}
    for field in FIELDS:
        row = evidence.get(field)
        if not isinstance(row, dict) or row.get("decision") != "accepted" or not nonempty(row.get("reference")) or not isinstance(row.get("sha256"), str) or SHA.fullmatch(row["sha256"]) is None:
            problems.append("Unresolved evidence: " + field)
    return problems

def main():
    p = argparse.ArgumentParser()
    p.add_argument("--review", type=Path, default=Path("docs/play_commercial_review.json"))
    p.add_argument("--inventory-sha256")
    p.add_argument("--report-only", action="store_true")
    args = p.parse_args()
    review = json.loads(args.review.read_text())
    problems = errors(review, args.inventory_sha256)
    if problems:
        print("PLAY PRODUCTION BLOCKED:")
        for problem in problems:
            print(" - " + problem)
        if not args.report_only:
            raise SystemExit(1)
    else:
        print("PLAY REVIEW RECORD MATCHES: independent verification of documentation and console approval still required")

if __name__ == "__main__":
    main()
