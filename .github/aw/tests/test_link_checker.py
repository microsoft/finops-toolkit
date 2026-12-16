import re
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path


WORKFLOW = Path(__file__).resolve().parents[2] / "workflows" / "link-checker.md"


class LinkCheckerExtractionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = WORKFLOW.read_text(encoding="utf-8")
        script = source.split("      import re, sys\n", 1)[1].split(
            "\n      files = ", 1
        )[0]
        namespace = {"re": re}
        exec(compile(textwrap.dedent(script), str(WORKFLOW), "exec"), namespace)
        cls.extract_urls = staticmethod(namespace["extract_urls"])

    def test_bare_documentation_placeholders_are_not_truncated(self):
        text = (
            "https://aka.ms/ftk/<report-name-no-spaces>\n"
            "https://{your-username}.github.io/finops-toolkit\n"
        )

        self.assertEqual(self.extract_urls(text), [])

    def test_markdown_and_reference_placeholders_are_not_readded_as_bare_urls(self):
        text = (
            "[name](https://aka.ms/ftk/<report-name-no-spaces>)\n"
            "[host](https://{your-username}.github.io/finops-toolkit)\n"
            "[ref]: https://aka.ms/ftk/<report-name-no-spaces>\n"
            "[ref2]: https://{your-username}.github.io/finops-toolkit\n"
        )

        self.assertEqual(self.extract_urls(text), [])

    def test_valid_autolinks_and_markdown_destinations_remain_unchanged(self):
        text = (
            "<https://learn.microsoft.com/azure>\n"
            "[page](https://example.org/path_(part))\n"
            "[ref]: https://example.org/reference \"title\"\n"
            "https://example.org/bare.\n"
        )

        self.assertEqual(self.extract_urls(text), [
            "https://example.org/path_(part)",
            "https://example.org/reference",
            "https://learn.microsoft.com/azure",
            "https://example.org/bare",
        ])

    def test_encoded_placeholders_are_skipped(self):
        text = (
            "https://example.org/%7Bplaceholder%7D\n"
            "https://example.org/%3Cplaceholder%3E\n"
        )

        self.assertEqual(self.extract_urls(text), [])

    def test_powershell_variable_urls_are_skipped_in_code_samples(self):
        text = (
            "```powershell\n"
            "foreach ($f in 'PricingUnits', 'Regions') {\n"
            '  Invoke-WebRequest "https://github.com/microsoft/finops-toolkit/releases/latest/download/$f.csv"'
            "\n}\n```\n"
            "`https://example.org/$FILE`\n"
            "    https://example.org/$env:NAME\n"
        )

        self.assertEqual(self.extract_urls(text), [])

    def test_literal_dollar_urls_are_preserved(self):
        text = (
            "[literal](https://example.org/$amount)\n"
            "https://example.org/price$usd\n"
            "```powershell\n"
            "https://example.org/$5\n"
            "https://example.org/price$usd\n"
            "https://example.org/\\$escaped\n"
            "```\n"
        )

        self.assertEqual(self.extract_urls(text), [
            "https://example.org/$amount",
            "https://example.org/price$usd",
            "https://example.org/$5",
            "https://example.org/price$usd",
            "https://example.org/\\$escaped",
        ])

    def test_documentation_patch_policies_cover_root_files(self):
        for name in ("link-checker", "docs-updater"):
            with self.subTest(name=name):
                workflow = WORKFLOW.with_name(f"{name}.md").read_text(encoding="utf-8")
                for directory in ("docs", "docs-mslearn", "docs-wiki"):
                    self.assertIn(f'      - "{directory}/*.md"', workflow)
                    self.assertIn(f'      - "{directory}/**/*.md"', workflow)
                self.assertIn('      exclude: ["/README.md"]', workflow)

    def test_curl_results_distinguish_broken_and_unverified_links(self):
        source = WORKFLOW.read_text(encoding="utf-8")
        harness = r"""
            curl() {
              printf '%s' "$MOCK_STATUS"
              return "$MOCK_EXIT"
            }
            """
        harness = textwrap.dedent(harness)
        block = textwrap.dedent(
            source.split("      BROKEN_COUNT=0\n", 1)[1].split(
                '\n      cat /tmp/gh-aw/agent/link-check-results.md', 1
            )[0]
        )
        block = "BROKEN_COUNT=0\n" + block
        for status, exit_code, expected in [
            ("302", "6", (0, 1, 0)),
            ("301", "35", (0, 1, 0)),
            ("302000", "0", (0, 1, 0)),
            ("200", "0", (1, 0, 0)),
            ("302", "0", (1, 0, 0)),
            ("404", "0", (0, 1, 0)),
            ("401", "0", (0, 0, 1)),
            ("403", "0", (0, 0, 1)),
            ("429", "0", (0, 0, 1)),
        ]:
            with self.subTest(status=status, exit_code=exit_code), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                (root / "unique-links.txt").write_text("https://test.invalid/path\n", encoding="utf-8")
                command = harness + "\n" + block.replace("/tmp/gh-aw/agent", directory)
                subprocess.run(
                    ["bash", "-c", command], check=True, capture_output=True, text=True,
                    env={"MOCK_STATUS": status, "MOCK_EXIT": exit_code, "GITHUB_OUTPUT": str(root / "outputs")},
                )
                working, broken, unverified = expected
                report = (root / "link-check-results.md").read_text(encoding="utf-8")
                self.assertIn(f"{working} working, {broken} broken, {unverified} unverified", report)
                if unverified:
                    self.assertIn("## Unverified links", report)
                    self.assertNotIn("❌", report)


if __name__ == "__main__":
    unittest.main()
