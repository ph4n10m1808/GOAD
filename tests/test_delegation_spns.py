"""A lab script must not register a host's own service name on another account."""

import json
import re
import unittest
from pathlib import Path

LAB = Path(__file__).resolve().parents[1] / "ad/GOAD-Light"


class DelegationSpnTest(unittest.TestCase):
    def test_no_script_takes_a_domain_controller_name(self):
        hosts = json.loads((LAB / "data/config.json").read_text())["lab"]["hosts"]
        dcs = {h["hostname"].lower() for h in hosts.values() if h["type"] == "dc"}
        self.assertIn("winterfell", dcs)
        added = []
        for script in (LAB / "scripts").glob("*.ps1"):
            for name in re.findall(r"ServicePrincipalNames\s+@\{Add='[^/']+/([^.'/:]+)", script.read_text()):
                added.append(name.lower())
        self.assertIn("thewall", added)
        self.assertFalse(dcs & set(added))


if __name__ == "__main__":
    unittest.main()
