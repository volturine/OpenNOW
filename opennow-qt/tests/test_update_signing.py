import base64
import os
from pathlib import Path
import subprocess
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "packaging"))
from update_signing import decode_key


ROOT = Path(__file__).resolve().parents[2]


class UpdateSigningTest(unittest.TestCase):
    public = base64.b64encode(os.urandom(32)).decode()

    def test_preflight_requires_canonical_key_only_for_publication(self):
        script = ROOT / "opennow-qt/packaging/update_signing.py"
        pinned = script.with_name("update-public-key.base64").read_text().strip()
        for key, publish, success in (("", "false", True), ("", "true", False),
                                      (pinned, "true", True), (self.public, "true", False),
                                      (self.public, "false", True), ("invalid", "false", False),
                                      (self.public + "\n", "true", False),
                                      (base64.b64encode(bytes(31)).decode(), "true", False)):
            with self.subTest(key_length=len(key), publish=publish):
                result = subprocess.run([sys.executable, str(script), "preflight"],
                                        env={**os.environ, "OPENNOW_UPDATE_PUBLIC_KEY": key,
                                             "PUBLISH_RELEASE": publish}, capture_output=True)
                self.assertEqual(result.returncode == 0, success)
        with self.assertRaises(ValueError):
            decode_key(self.public[:-1])

    def test_update_signing_secret_is_only_in_the_release_signing_job(self):
        workflows = ROOT / ".github/workflows"
        for path in (workflows / "qt-ci.yml", workflows / "qt-build.yml", workflows / "qt-release.yml",
                     ROOT / ".github/actions/qt-unit-tests/action.yml"):
            self.assertNotIn("OPENNOW_UPDATE_ED25519_PRIVATE_KEY", path.read_text())
        candidate = (workflows / "qt-release-candidate.yml").read_text()
        self.assertEqual(candidate.count("secrets.OPENNOW_UPDATE_ED25519_PRIVATE_KEY"), 1)


if __name__ == "__main__":
    unittest.main()
