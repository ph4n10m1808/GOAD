"""SRV02 must stay exposed to CVE-2026-142748 (NemesIIS) after a rebuild."""

import configparser
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

LAB = Path(__file__).resolve().parents[1] / "ad/GOAD-Light"


class Srv02NemesiisTest(unittest.TestCase):
    def test_site_uses_legacy_path_handling(self):
        root = ET.parse(LAB / "files/srv02/wwwroot/Web.config").getroot()
        for tag in ("compilation", "httpRuntime"):
            self.assertEqual("4.5", root.find(f"system.web/{tag}").get("targetFramework"))
        switches = root.find("runtime/AppContextSwitchOverrides").get("value")
        self.assertIn("Switch.System.IO.UseLegacyPathHandling=true", switches)

    def test_provisioning_does_not_patch_srv02(self):
        inventory = configparser.ConfigParser(allow_no_value=True, delimiters=("=",), strict=False, interpolation=None)
        inventory.read(LAB / "data/inventory")
        self.assertNotIn("srv02", inventory["update"])
        # Windows Update must stay available for the IIS install and be switched off at the end.
        self.assertNotIn("srv02", inventory["no_update"])
        self.assertIn("srv02", inventory["no_update_after_install"])


if __name__ == "__main__":
    unittest.main()
