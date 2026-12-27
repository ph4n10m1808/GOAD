import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ROLE = ROOT / "ansible/roles/settings/soc_accounts"
SCRIPT = ROOT / "extensions/elastic_agent/ansible/roles/elastic_agent_windows/files/Initialize-SocAD-ServiceAccounts.ps1"


class SocAccountsTest(unittest.TestCase):
    def test_both_domain_controllers_run_the_role(self):
        play = (ROOT / "ansible/vulnerabilities.yml").read_text()
        condition = play.split("name: settings/soc_accounts", 1)[1].splitlines()[1]
        self.assertIn("parent_dc", condition)
        self.assertIn("child_dc", condition)

    def test_soar_gets_only_the_rights_the_workflows_need(self):
        rights = re.findall(r"@\('(\w+)', '([0-9a-f-]{36})', \$(\w+)\)", SCRIPT.read_text())
        self.assertEqual(sorted(rights), sorted([
            ("WriteProperty", "bf967a68-0de6-11d0-a285-00aa003049e2", "user"),
            ("WriteProperty", "bf967a0a-0de6-11d0-a285-00aa003049e2", "user"),
            ("ExtendedRight", "00299570-246d-11d0-a768-00aa006e0529", "user"),
            ("WriteProperty", "bf9679c0-0de6-11d0-a285-00aa003049e2", "group"),
        ]))

    def test_only_the_service_account_keeps_a_password_that_never_expires(self):
        self.assertIn("\nad_password_never_expires=false\n", (ROOT / "ad/GOAD-Light/data/inventory").read_text())
        domains = json.loads((ROOT / "ad/GOAD-Light/data/config.json").read_text())["lab"]["domains"]
        kept = [u for d in domains.values() for u, v in d["users"].items() if v.get("password_never_expires")]
        self.assertEqual(kept, ["sql_svc"])
        # Without the flag, only this policy keeps the lab passwords from expiring by age.
        policy = (ROOT / "ansible/roles/password_policy/tasks/main.yml").read_text()
        self.assertIn('-MaxPasswordAge "10675199.00:00:00"', policy)

    def test_tasks_with_passwords_stay_out_of_output(self):
        tasks = (ROLE / "tasks/main.yml").read_text().split("\n- name: ")
        using = [t for t in tasks if "_password" in t or "soc_accounts_saved" in t]
        self.assertEqual(len(using), 4)
        for task in using:
            self.assertIn("no_log: true", task)


if __name__ == "__main__":
    unittest.main()
