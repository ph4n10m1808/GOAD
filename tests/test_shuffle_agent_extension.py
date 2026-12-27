import json
import unittest
from pathlib import Path


EXTENSION = Path(__file__).resolve().parents[1] / "extensions" / "shuffle_agent"
ROLE = EXTENSION / "ansible" / "roles" / "shuffle_agent_windows"


class ShuffleAgentExtensionTest(unittest.TestCase):
    def test_extension_is_agent_only(self):
        metadata = json.loads((EXTENSION / "extension.json").read_text())
        self.assertEqual(metadata["name"], "shuffle_agent")
        self.assertEqual(metadata["machines"], [])
        self.assertIn("[shuffle_agent_targets:children]", (EXTENSION / "inventory").read_text())
        self.assertTrue((EXTENSION / "ansible" / "uninstall.yml").is_file())

    def test_binary_is_pinned_and_the_default_mode_is_not_full(self):
        defaults = (ROLE / "defaults" / "main.yml").read_text()
        self.assertRegex(defaults, r"(?m)^shuffle_agent_sha256: [0-9a-f]{64}$")
        self.assertIn("or 'controlled'", defaults)

    def test_key_stays_out_of_output_and_arguments(self):
        tasks = (ROLE / "tasks" / "main.yml").read_text().split("\n- name: ")
        using_key = [task for task in tasks if "shuffle_agent_auth" in task]
        self.assertEqual(len(using_key), 2)
        for task in using_key:
            self.assertIn("no_log: true", task)
        self.assertIn("-ArgumentList '--sensor_mode=true'", "".join(tasks))


if __name__ == "__main__":
    unittest.main()
