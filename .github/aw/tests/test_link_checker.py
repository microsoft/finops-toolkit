import re
import subprocess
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

    def test_curl_failure_after_redirect_is_broken(self):
        source = WORKFLOW.read_text(encoding="utf-8")
        harness = r"""
            url="https://test.invalid/path"
            curl() {
              printf '%s' "$MOCK_STATUS"
              return "$MOCK_EXIT"
            }
            """
        harness = textwrap.dedent(harness)
        extract = source.split("        # Test the link with curl\n", 1)[1]
        block = textwrap.dedent(extract.split("        if [[ \"$HTTP_CODE\"", 1)[0])
        classification = textwrap.dedent(
            '        if [[ "$HTTP_CODE" =~ ^[23][0-9]{2}$ ]]; then\n'
            '          echo working\n'
            '        else\n'
            '          echo broken\n'
            '        fi'
        )
        self.assertIn(classification.strip().splitlines()[0], textwrap.dedent(extract))
        for status, exit_code, expected in [
            ("302", "6", "000:broken"),
            ("301", "35", "000:broken"),
            ("302000", "0", "000:broken"),
            ("200", "0", "200:working"),
            ("302", "0", "302:working"),
            ("404", "0", "404:broken"),
        ]:
            with self.subTest(status=status, exit_code=exit_code):
                command = harness + "\n" + block + '\nprintf "%s:" "$HTTP_CODE"\n' + classification
                result = subprocess.run(
                    ["bash", "-c", command], check=True, capture_output=True, text=True,
                    env={"MOCK_STATUS": status, "MOCK_EXIT": exit_code},
                )
                self.assertEqual(result.stdout.strip(), expected)


if __name__ == "__main__":
    unittest.main()
