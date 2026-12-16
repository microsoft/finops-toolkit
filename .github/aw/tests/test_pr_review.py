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

    def test_docs_shell_keeps_publication_commands_without_unrestricted_git(self):
        lock = (WORKFLOWS / "docs-updater.lock.yml").read_text(encoding="utf-8")
        permissions = set(re.findall(r"^        # --allow-tool shell\(([^)]+)\)$", lock, re.MULTILINE))
        for command in ("git diff", "git status", "git checkout -b", "git add", "git commit"):
            self.assertIn(command, permissions)
        for command in ("git:*", "git", "find", "sed"):
            self.assertNotIn(command, permissions)

    def test_docs_activity_search_is_scoped_to_dev(self):
        source = (WORKFLOWS / "docs-updater.md").read_text(encoding="utf-8")
        query = re.search(r'`search_pull_requests` with `query: "([^"]+)"', source).group(1)
        self.assertIn("base:dev", query.split())
        self.assertIn("is:merged", query.split())


if __name__ == "__main__":
    unittest.main()
