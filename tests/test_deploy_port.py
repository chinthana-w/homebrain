"""Health-check port is read from the environment or .env, not executed."""

from __future__ import annotations

import os
import subprocess
import unittest
from pathlib import Path

REPO = Path(__file__).parent.parent
SCRIPT = REPO / "scripts" / "deploy.sh"
SECRET = "refresh-token-must-not-be-printed"


class PublishPortTests(unittest.TestCase):
    def _port(self, checkout: Path, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
        environment = os.environ.copy()
        environment.pop("HOMEBRAIN_PUBLISH_PORT", None)
        environment.pop("HOMEBRAIN_CHECKOUT_PATH", None)
        if env is not None:
            environment.update(env)
        return subprocess.run(
            ["bash", str(SCRIPT), "--print-publish-port", str(checkout)],
            capture_output=True,
            text=True,
            env=environment,
        )

    def test_env_file_port_is_used_and_secrets_stay_unprinted(self) -> None:
        checkout = Path(self.tempdir)
        checkout.joinpath(".env").write_text(
            "# placeholder\n"
            "HOMEBRAIN_API_TOKEN=\n"
            f"HOMEBRAIN_GMAIL_REFRESH_TOKEN={SECRET}\n"
            "HOMEBRAIN_GITHUB_TOKEN=$(printf secret)\n"
            'HOMEBRAIN_PUBLISH_PORT="19096" # host port\n',
            encoding="utf-8",
        )
        result = self._port(checkout)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "19096\n")
        self.assertNotIn(SECRET, result.stdout + result.stderr)
        self.assertNotIn("$(printf", result.stdout + result.stderr)

    def test_process_environment_overrides_the_env_file(self) -> None:
        checkout = Path(self.tempdir)
        checkout.joinpath(".env").write_text(
            f"HOMEBRAIN_PUBLISH_PORT=19096\nHOMEBRAIN_API_TOKEN={SECRET}\n",
            encoding="utf-8",
        )
        result = self._port(checkout, {"HOMEBRAIN_PUBLISH_PORT": "18081"})
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "18081\n")
        self.assertNotIn(SECRET, result.stdout + result.stderr)

    def test_compose_whitespace_around_equals_is_read(self) -> None:
        checkout = Path(self.tempdir)
        checkout.joinpath(".env").write_text(
            f"HOMEBRAIN_API_TOKEN={SECRET}\n"
            "export HOMEBRAIN_PUBLISH_PORT = 19096\n",
            encoding="utf-8",
        )
        result = self._port(checkout)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "19096\n")
        self.assertNotIn(SECRET, result.stdout + result.stderr)

    def test_empty_port_falls_back_to_the_compose_default(self) -> None:
        checkout = Path(self.tempdir)
        checkout.joinpath(".env").write_text(
            f"HOMEBRAIN_PUBLISH_PORT=\nHOMEBRAIN_API_TOKEN={SECRET}\n",
            encoding="utf-8",
        )
        result = self._port(checkout)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "8787\n")
        self.assertNotIn(SECRET, result.stdout + result.stderr)

    def test_invalid_port_is_rejected_without_printing_the_file(self) -> None:
        checkout = Path(self.tempdir)
        checkout.joinpath(".env").write_text(
            f"HOMEBRAIN_PUBLISH_PORT=<HOST_PORT>\nHOMEBRAIN_API_TOKEN={SECRET}\n",
            encoding="utf-8",
        )
        result = self._port(checkout)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertNotIn(SECRET, result.stdout + result.stderr)
        self.assertNotIn("<HOST_PORT>", result.stdout + result.stderr)

    def setUp(self) -> None:
        self.tempdir = Path(os.environ.get("TMPDIR", "/tmp"))
        self.tempdir = Path(
            subprocess.check_output(["mktemp", "-d"], text=True).strip()
        )

    def tearDown(self) -> None:
        subprocess.run(["rm", "-rf", str(self.tempdir)], check=True)


if __name__ == "__main__":
    unittest.main()
