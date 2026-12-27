import json
import unittest
from pathlib import Path


EXTENSION = Path(__file__).resolve().parents[1] / "extensions" / "wazuh_agent"
ROLE = EXTENSION / "ansible" / "roles" / "wazuh_agent_windows"


class WazuhAgentExtensionTest(unittest.TestCase):
    def test_extension_is_agent_only(self):
        metadata = json.loads((EXTENSION / "extension.json").read_text())
        self.assertEqual(metadata["name"], "wazuh_agent")
        self.assertEqual(metadata["machines"], [])
        self.assertFalse((EXTENSION / "providers").exists())
        self.assertFalse((EXTENSION.parent / "wazuh").exists())
        self.assertIn("[wazuh_agent_targets:children]", (EXTENSION / "inventory").read_text())
        self.assertTrue((EXTENSION / "ansible" / "uninstall.yml").is_file())

    def test_package_is_pinned_and_secrets_stay_out_of_output_and_arguments(self):
        self.assertRegex((ROLE / "defaults" / "main.yml").read_text(), r"(?m)^wazuh_agent_sha512: [0-9a-f]{128}$")
        tasks = (ROLE / "tasks" / "main.yml").read_text().split("\n- name: ")
        self.assertNotIn("WAZUH_REGISTRATION_PASSWORD", "".join(tasks))
        copies = [t for t in tasks if "src: '{{ wazuh_agent_password_file" in t or "/client.keys'\n    dest" in t]
        self.assertEqual(len(copies), 2)
        for task in copies:
            self.assertIn("no_log: true", task)

    def test_saved_key_never_replaces_an_existing_one(self):
        self.assertIn("wazuh_agent_key.stat.size | default(0) == 0", (ROLE / "tasks" / "main.yml").read_text())


if __name__ == "__main__":
    unittest.main()
