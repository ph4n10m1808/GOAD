import hashlib
import ssl
import unittest
from pathlib import Path

ANSIBLE = Path(__file__).resolve().parents[1] / "ansible"


class SocRootCaTest(unittest.TestCase):
    def test_file_is_the_published_isrg_root_x1(self):
        pem = (ANSIBLE / "roles/settings/soc_root_ca/files/isrg-root-x1.crt").read_text()
        self.assertEqual(
            hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem)).hexdigest(),
            "96bcec06264976f37460779acf28c5a7cfe8a3c0aae11a8ffcee05c0bddf08c6",
        )

    def test_provisioning_calls_the_role(self):
        self.assertIn("name: settings/soc_root_ca", (ANSIBLE / "vulnerabilities.yml").read_text())


if __name__ == "__main__":
    unittest.main()
