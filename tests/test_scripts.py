import datetime
import os
import re
import subprocess
import unittest
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent
DEPLOY_SCRIPT = ROOT_DIR / "scripts" / "deploy.sh"


class TestScriptsAndPipelineConfig(unittest.TestCase):
    """Validates deployment scripts and CI/CD configuration files."""

    def test_deploy_script_resolves_monthly_project_template_dry_run(self):
        expected_yy_mm = datetime.datetime.now(datetime.timezone.utc).strftime("%y-%m")
        expected_project = f"bill-arki1-{expected_yy_mm}"

        env = {k: v for k, v in os.environ.items() if k not in ("PROJECT_ID", "PROJECT_YY_MM")}
        env["ENGINE_ID"] = "5537025383636926464"

        result = subprocess.run(
            ["bash", str(DEPLOY_SCRIPT), "--dry-run", "all"],
            cwd=ROOT_DIR,
            env=env,
            capture_output=True,
            text=True,
            check=True,
        )

        self.assertIn(f"Target project: {expected_project} (region: us-central1)", result.stdout)
        self.assertIn("adk deploy agent_engine", result.stdout)
        self.assertIn(f"--project={expected_project}", result.stdout)
        self.assertIn("--agent_engine_id=5537025383636926464", result.stdout)
        self.assertIn("gcloud run deploy product-designer", result.stdout)

    def test_deploy_script_omits_agent_engine_id_when_empty(self):
        env = dict(os.environ)
        env["PROJECT_YY_MM"] = "26-12"
        env["ENGINE_ID"] = ""
        env.pop("PROJECT_ID", None)

        result = subprocess.run(
            ["bash", str(DEPLOY_SCRIPT), "--dry-run", "agent"],
            cwd=ROOT_DIR,
            env=env,
            capture_output=True,
            text=True,
            check=True,
        )

        self.assertIn("Target project: bill-arki1-26-12", result.stdout)
        self.assertNotIn("--agent_engine_id", result.stdout)

    def test_deploy_script_rejects_missing_target(self):
        result = subprocess.run(
            ["bash", str(DEPLOY_SCRIPT)],
            cwd=ROOT_DIR,
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(result.returncode, 0)

    def test_yaml_configs_exist_and_are_valid(self):
        try:
            import yaml
        except ImportError:
            yaml = None

        required_files = [
            ROOT_DIR / "cloudbuild.yaml",
            ROOT_DIR / ".github" / "workflows" / "ci.yml",
            ROOT_DIR / ".github" / "workflows" / "cd.yml",
        ]
        for path in required_files:
            self.assertTrue(path.exists(), f"Expected CI/CD file missing: {path}")
            content = path.read_text(encoding="utf-8")
            self.assertGreater(len(content.strip()), 0)
            if yaml is not None:
                parsed = yaml.safe_load(content)
                self.assertIsInstance(parsed, dict, f"Invalid YAML object in {path}")

    def test_cloudbuild_escapes_shell_variables(self):
        content = (ROOT_DIR / "cloudbuild.yaml").read_text(encoding="utf-8")
        allowed = {"PROJECT_ID", "BUILD_ID", "LOCATION", "COMMIT_SHA", "SHORT_SHA", "BRANCH_NAME", "TAG_NAME"}
        # Single-$ references (not preceded by another $) must be built-in or _CUSTOM substitutions.
        for match in re.finditer(r"(?<!\$)\$\{([A-Za-z0-9_]+)\}", content):
            name = match.group(1)
            self.assertTrue(
                name.startswith("_") or name in allowed,
                f"Unescaped shell variable ${{{name}}} in cloudbuild.yaml; use $${{{name}}}",
            )


if __name__ == "__main__":
    unittest.main()
