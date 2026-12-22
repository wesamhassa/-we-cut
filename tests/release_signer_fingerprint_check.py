#!/usr/bin/env python3
import importlib.util
from pathlib import Path
import unittest

path = Path(__file__).resolve().parents[1] / "scripts" / "release_signer_fingerprint.py"
spec = importlib.util.spec_from_file_location("signer", path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class SignerTests(unittest.TestCase):
    def test_old_and_new(self):
        a = "ab" * 32
        self.assertEqual(module.fingerprint("Signer #1 certificate SHA-256 digest: " + a), a)
        self.assertEqual(module.fingerprint("V2 Signer: certificate SHA-256 digest: " + a.upper()), a)
        self.assertEqual(module.fingerprint("V2 Signer: certificate SHA-256 digest: " + a +
            "\nV3 Signer: certificate SHA-256 digest: " + a), a)
    def test_reject_unverified_or_multiple(self):
        for s in ["", "source stamp certificate SHA-256 digest: " + "ab"*32,
                  "Signer #1 certificate SHA-256 digest: " + "ab"*32 +
                  "\nSigner #2 certificate SHA-256 digest: " + "cd"*32]:
            with self.assertRaises(ValueError):
                module.fingerprint(s)

if __name__ == "__main__":
    unittest.main()
