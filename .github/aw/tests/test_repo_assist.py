import builtins
import json
import tempfile
import textwrap
import unittest
from datetime import date, timedelta
from pathlib import Path
from unittest.mock import patch


WORKFLOW = Path(__file__).resolve().parents[2] / "workflows" / "repo-assist.md"


def issue(number, issue_type=None, labels=(), comments=()):
    return {
        "number": number,
        "title": f"Issue {number}",
        "labels": [{"name": label} for label in labels],
        "issueType": {"name": issue_type} if issue_type else None,
        "createdAt": f"{date(2026, 11, 1) + timedelta(days=number - 1)}T00:00:00Z",
        "comments": list(comments),
    }


class RepoAssistSnapshotTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = WORKFLOW.read_text(encoding="utf-8")
        cls.script = source.split("      python3 - << 'EOF'\n", 1)[1].split(
            "\n      EOF", 1
        )[0]
        cls.script = textwrap.dedent(cls.script)

    def snapshot(self, issues):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "open-issues.json").write_text(json.dumps(issues), encoding="utf-8")
            (root / "open-prs.json").write_text("[]", encoding="utf-8")

            def open_fixture(path, *args, **kwargs):
                return builtins_open(root / Path(path).name, *args, **kwargs)

            builtins_open = builtins.open
            with patch("builtins.open", side_effect=open_fixture):
                exec(compile(self.script, str(WORKFLOW), "exec"), {"__name__": "__main__"})

            return json.loads((root / "repo-assist-snapshot.json").read_text(encoding="utf-8"))

    def test_bug_type_supplies_bug_queue_without_legacy_labels(self):
        snapshot = self.snapshot([
            issue(1, "Bug", ["Tool: FinOps hubs"]),
            issue(2, None, ["Type: Bug 🐛", "Tool: FinOps hubs"]),
        ])

        self.assertEqual([item["number"] for item in snapshot["bugQueue"]], [1])
        self.assertEqual(snapshot["bugQueue"][0]["issueType"], "Bug")
        self.assertEqual([item["number"] for item in snapshot["untriagedQueue"]], [2])

    def test_missing_issue_type_is_not_replaced_by_legacy_type_labels(self):
        snapshot = self.snapshot([
            issue(1, None, ["Type: Documentation 📃", "Tool: FinOps hubs"]),
            issue(2, "Task", ["Tool: FinOps hubs", "Skill: Documentation"]),
            issue(3, "Feature", ["Tool: FinOps hubs"]),
        ])

        self.assertEqual([item["number"] for item in snapshot["untriagedQueue"]], [1])
        self.assertIsNone(snapshot["untriagedQueue"][0]["issueType"])

    def test_explicit_triage_or_missing_tool_still_requires_triage(self):
        snapshot = self.snapshot([
            issue(1, "Bug", ["Tool: FinOps hubs", "Needs: Triage 🔍"]),
            issue(2, "Task"),
        ])

        self.assertEqual([item["number"] for item in snapshot["untriagedQueue"]], [1, 2])
        self.assertEqual([item["number"] for item in snapshot["bugQueue"]], [1])

    def test_cached_candidates_do_not_hide_newer_candidates_in_the_sample(self):
        older_candidates = [
            issue(number, None, ["Tool: FinOps hubs"]) if number % 2
            else issue(number, "Task")
            for number in range(1, 16)
        ]
        newer_candidates = [
            issue(number, "Task", ["Tool: FinOps hubs", "Needs: Triage 🔍"])
            if number != 50 else issue(number, "Task", ["Tool: FinOps hubs"])
            for number in range(16, 101)
        ]

        snapshot = self.snapshot(list(reversed(older_candidates + newer_candidates)))

        self.assertEqual(snapshot["totalOpenIssuesSampled"], 100)
        self.assertEqual(
            [item["number"] for item in snapshot["untriagedQueue"]],
            [number for number in range(1, 101) if number != 50],
        )

    def test_maintainer_comment_is_preserved(self):
        snapshot = self.snapshot([
            issue(1, "Bug", ["Tool: FinOps hubs"], [{"authorAssociation": "COLLABORATOR"}]),
            issue(2, "Bug", ["Tool: FinOps hubs"], [{"authorAssociation": "CONTRIBUTOR"}]),
        ])

        self.assertEqual([item["hasMaintainerComment"] for item in snapshot["bugQueue"]], [True, False])

    def test_additional_bugs_are_available_after_the_initial_queue(self):
        snapshot = self.snapshot([
            issue(number, "Bug", ["Tool: FinOps hubs"])
            for number in range(1, 19)
        ])

        self.assertEqual([item["number"] for item in snapshot["bugQueue"]], list(range(1, 16)))
        self.assertEqual([item["number"] for item in snapshot["additionalBugQueue"]], [16, 17, 18])

    def test_non_bugs_do_not_displace_additional_bug_candidates(self):
        snapshot = self.snapshot([
            issue(1, "Feature", ["Tool: FinOps hubs"]),
            *(issue(number, "Bug", ["Tool: FinOps hubs"]) for number in range(2, 18)),
        ])

        self.assertEqual(len(snapshot["bugQueue"]), 15)
        self.assertEqual([item["number"] for item in snapshot["additionalBugQueue"]], [17])

    def test_publication_sequence_commits_validated_work_and_saves_memory_first(self):
        source = WORKFLOW.read_text(encoding="utf-8")
        self.assertIn("max: 1", source)
        self.assertIn("Keep `HEAD` unchanged during editing and validation", source)
        self.assertIn("stage only the intended fix", source.lower())
        self.assertIn("commit them locally", source)
        self.assertIn("save state using Step 5, then call `create-pull-request` exactly once", source)
        self.assertIn("stop immediately after that call", source.lower())
        self.assertIn("do not run Step 4", source)
        self.assertIn("save state using Step 5 before calling `create-pull-request` exactly once", source)
        self.assertIn("`pr_requested`", source)


if __name__ == "__main__":
    unittest.main()
