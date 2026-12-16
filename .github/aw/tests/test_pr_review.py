import re
import unittest
from pathlib import Path


WORKFLOWS = Path(__file__).resolve().parents[2] / "workflows"


class PrReviewShellPolicyTests(unittest.TestCase):
    def test_generated_shell_permissions_are_limited_to_read_only_git(self):
        lock = (WORKFLOWS / "pr-review.lock.yml").read_text(encoding="utf-8")
        permissions = set(re.findall(r"^        # --allow-tool shell\(([^)]+)\)$", lock, re.MULTILINE))
        self.assertEqual(
            {command for command in permissions if command == "git" or command.startswith(("git ", "git:"))},
            {"git diff", "git ls-files", "git show", "git status"},
        )
        self.assertNotIn("find", permissions)
        self.assertNotIn("git:*", permissions)


if __name__ == "__main__":
    unittest.main()
