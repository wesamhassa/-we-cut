import copy
import json
import sys
import unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import check_play_release_review as gate

class GateTest(unittest.TestCase):
    def setUp(self):
        self.pending = json.loads((Path(__file__).resolve().parents[1] / "docs/play_commercial_review.json").read_text())
        self.digest = "1" * 64
        self.good = copy.deepcopy(self.pending)
        self.good.update(status="approved", developer_account="verified", reviewed_by="Test reviewer", approved_inventory_sha256=self.digest, owner_release_authorization={"decision":"authorize-production-after-review","reference":"Synthetic authorization"})
        self.good["evidence"] = {k: {"decision":"accepted","reference":"Synthetic review evidence", "sha256":"2"*64} for k in gate.FIELDS}

    def test_current_record_is_blocked(self):
        self.assertTrue(gate.errors(self.pending, self.digest))

    def test_synthetic_complete_record(self):
        self.assertEqual([], gate.errors(self.good, self.digest))

    def test_wrong_candidate_blocks(self):
        self.assertTrue(gate.errors(self.good, "3"*64))
        self.assertTrue(gate.errors(self.good))

    def test_all_evidence_is_mandatory(self):
        for k in gate.FIELDS:
            bad = copy.deepcopy(self.good)
            bad["evidence"][k] = None
            self.assertTrue(gate.errors(bad, self.digest), k)

    def test_scope_account_key_and_authorization(self):
        for key, value in [("scope",{}), ("developer_account","not_created"), ("original_apk_certificate_sha256","4"*64), ("owner_release_authorization",None)]:
            bad = dict(self.good, **{key:value})
            self.assertTrue(gate.errors(bad,self.digest), key)

if __name__ == "__main__":
    unittest.main()
