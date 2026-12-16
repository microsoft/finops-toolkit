import json
import subprocess
import textwrap
import unittest
from pathlib import Path


WORKFLOWS = Path(__file__).resolve().parents[2] / "workflows"


class ModeratorForkTests(unittest.TestCase):
    def check_author(self, login, permission=None, error_status=None):
        source = (WORKFLOWS / "ai-moderator-fork.yml").read_text(encoding="utf-8")
        script = textwrap.dedent(
            source.split("          script: |\n", 1)[1].split(
                "      - name: Dispatch trusted moderation", 1
            )[0]
        )
        self.assertIn("if: steps.author.outputs.moderate == 'true'", source)
        harness = r"""
const fs = require('fs');
const input = JSON.parse(fs.readFileSync(0, 'utf8'));
const outputs = {};
let queriedAuthor = null;
const context = {
  actor: 'github-actions[bot]',
  repo: { owner: 'test', repo: 'repo' },
  payload: { pull_request: { user: { login: input.login } } },
};
const github = { rest: { repos: { getCollaboratorPermissionLevel: async args => {
  queriedAuthor = args.username;
  if (input.error_status) throw Object.assign(new Error('permission lookup failed'), { status: input.error_status });
  return { data: input.permission };
} } } };
const core = { info() {}, setOutput(key, value) { outputs[key] = value; } };
const run = new (Object.getPrototypeOf(async function(){}).constructor)('context', 'github', 'core', input.script);
run(context, github, core).then(() => {
  console.log(JSON.stringify({ outputs, queriedAuthor }));
}).catch(error => { console.error(error.message); process.exitCode = 1; });
"""
        return subprocess.run(
            ["node", "-e", harness], capture_output=True, text=True,
            input=json.dumps({
                "script": script, "login": login, "permission": permission,
                "error_status": error_status,
            }),
        )

    def test_bot_authors_are_exempt_without_permission_lookup(self):
        for author in (
            "Copilot", "copilot[bot]", "copilot-swe-agent", "copilot-swe-agent[bot]",
            "@app/copilot-swe-agent", "dependabot[bot]",
        ):
            with self.subTest(author=author):
                result = self.check_author(author)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout), {
                    "outputs": {"moderate": "false"}, "queriedAuthor": None,
                })

    def test_role_exemptions_use_original_author_not_dispatcher(self):
        for role, permission in (
            ("admin", "admin"), ("maintain", "write"), ("write", "write"),
            ("triage", "read"), ("custom-team", "write"),
        ):
            with self.subTest(role=role):
                result = self.check_author("original-author", {"role_name": role, "permission": permission})
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout), {
                    "outputs": {"moderate": "false"}, "queriedAuthor": "original-author",
                })

    def test_community_author_is_moderated(self):
        for permission, error_status in (({"permission": "read", "role_name": "read"}, None), (None, 404)):
            with self.subTest(error_status=error_status):
                result = self.check_author("contributor", permission, error_status)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout)["outputs"], {"moderate": "true"})

    def test_unexpected_api_failure_prevents_dispatch(self):
        result = self.check_author("contributor", error_status=403)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("permission lookup failed", result.stderr)


if __name__ == "__main__":
    unittest.main()
