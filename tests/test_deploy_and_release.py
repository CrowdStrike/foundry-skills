"""Tests for deploy_and_release.py: one call that deploys, waits, and releases.

The foundry CLI is replaced by a fake runner that replays recorded output, so
no command reaches a tenant. The table and messages match CLI 2.1.2 output.
"""

import pytest

import deploy_and_release as dr

DEPLOY_OUT = """Packaging app...
\t◦ manifest.yml
\t◦ ui/extensions/okta-users/src/app.jsx
\t◦ ui/extensions/okta-users/src/dist/assets/index-CGUYHdVn.js
\t◦ ui/extensions/okta-users/src/dist/index.html
\t◦ workflows/list_okta_users.yml

✅  Deployment v1.0.0-pre-release in progress - see https://falcon.us-2.crowdstrike.com/foundry/app-manager/7f7c?activeTab=deployments for more details
"""


def table(rows):
    lines = [
        "Deployments for App: okta-users (7f7c)",
        "┌──────────────────────────────────┬────────────────────┬───────────────┐",
        "│          DEPLOYMENT ID           │      VERSION       │     STATE     │",
        "├──────────────────────────────────┼────────────────────┼───────────────┤",
    ]
    lines += [f"│ {i} │ {v} │ {s} │" for i, v, s in rows]
    lines.append("└──────────────────────────────────┴────────────────────┴───────────────┘")
    return "\n".join(lines)


# Recorded from `foundry apps logs --deployment-id <id> --level error` (CLI 2.1.2, us-2).
LOGS_OUT = """App Logs: 7f7c (last 24h, 1 records, oldest first)

                     ERROR  deploy  One or more of the app's artifacts failed to distribute.  [artifact=score-agent(AI_AGENT) reason=ARTIFACT_DISTRIBUTION_FAILED fix=unclear version=v1.0.0-pre-release trace=0747a732-adc1-4813-aa79-625baf5e0c6d]
"""


class FakeCLI:
    """Replays deploy output, then one list-deployments table per poll."""

    def __init__(self, polls, deploy=(0, DEPLOY_OUT), release=(0, "✅  Release in progress"),
                 logs=(0, LOGS_OUT)):
        self.polls = list(polls)
        self.deploy = deploy
        self.release = release
        self.logs = logs
        self.calls = []

    def __call__(self, cmd):
        self.calls.append(cmd)
        sub = cmd[2]
        if sub == "deploy":
            return self.deploy
        if sub == "list-deployments":
            return 0, self.polls.pop(0) if len(self.polls) > 1 else self.polls[0]
        if sub == "release":
            return self.release
        if sub == "logs":
            return self.logs
        raise AssertionError(cmd)


@pytest.fixture(name="app_root")
def fixture_app_root(tmp_path, monkeypatch):
    (tmp_path / "manifest.yml").write_text("name: okta-users\n")
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(dr.time, "sleep", lambda _s: None)
    return tmp_path


def test_parse_version():
    assert dr.parse_version(DEPLOY_OUT) == "v1.0.0-pre-release"
    assert dr.parse_version("no version here") is None


def test_find_deployment_matches_version_not_first_row():
    out = table([("aaa", "v1.0.1-pre-release", "🟢 Successful"),
                 ("bbb", "v1.0.0-pre-release", "In progress")])
    assert dr.find_deployment(out, "v1.0.0-pre-release") == ("bbb", "In progress")
    assert dr.find_deployment(out, "v9.9.9") is None


def test_summarize_keeps_dist_lines_and_counts_the_rest():
    text = dr.summarize_deploy(DEPLOY_OUT)
    assert "dist/assets/index-CGUYHdVn.js" in text
    assert "src/app.jsx" not in text
    assert "3 other packaged files" in text
    assert "Deployment v1.0.0-pre-release in progress" in text


def test_waits_then_releases_the_deployed_version(app_root, capsys):
    cli = FakeCLI([table([("bbb", "v1.0.0-pre-release", "In progress")]),
                   table([("bbb", "v1.0.0-pre-release", "🟢 Successful")])])
    assert dr.main(["--change-log", "Initial app"], runner=cli) == 0
    release = cli.calls[-1]
    assert release[:3] == ["foundry", "apps", "release"]
    assert release[release.index("--deployment-id") + 1] == "bbb"
    assert release[release.index("--notes") + 1] == "Initial app"
    assert "--no-prompt" in release
    assert sum(c[2] == "deploy" for c in cli.calls) == 1, "deploy must run exactly once"
    assert "Released" in capsys.readouterr().out


def test_deploy_flags(app_root):
    cli = FakeCLI([table([("bbb", "v1.0.0-pre-release", "🟢 Successful")])])
    dr.main(["--change-log", "x", "--change-type", "Major"], runner=cli)
    deploy = cli.calls[0]
    assert deploy == ["foundry", "apps", "deploy", "--no-prompt",
                      "--change-type", "Major", "--change-log", "x"]


def test_no_release_stops_after_success(app_root):
    cli = FakeCLI([table([("bbb", "v1.0.0-pre-release", "🟢 Successful")])])
    assert dr.main(["--change-log", "x", "--no-release"], runner=cli) == 0
    assert all(c[2] != "release" for c in cli.calls)


def test_failed_deployment_skips_release(app_root):
    cli = FakeCLI([table([("bbb", "v1.0.0-pre-release", "🔴 Failed")])])
    assert dr.main(["--change-log", "x"], runner=cli) == 1
    assert all(c[2] != "release" for c in cli.calls)


def test_failed_deployment_prints_the_failed_artifact_from_its_logs(app_root, capsys):
    cli = FakeCLI([table([("bbb", "v1.0.0-pre-release", "🔴 Failed")]),
                   table([("aaa", "v0.9.0-pre-release", "🔴 Failed")])])
    dr.main(["--change-log", "x"], runner=cli)
    logs = next(c for c in cli.calls if c[2] == "logs")
    assert logs[logs.index("--deployment-id") + 1] == "bbb"
    out = capsys.readouterr().out
    assert "artifact=score-agent(AI_AGENT)" in out
    assert "trace=0747a732-adc1-4813-aa79-625baf5e0c6d" in out
    assert "Show errors" in out, "logs give no cause, so still point to the console"


def test_failed_deployment_still_points_to_console_when_logs_fail(app_root, capsys):
    cli = FakeCLI([table([("bbb", "v1.0.0-pre-release", "🔴 Failed")])],
                  logs=(1, "Error: Internal Server Error"))
    assert dr.main(["--change-log", "x"], runner=cli) == 1
    out = capsys.readouterr().out
    assert "Show errors" in out
    assert "Internal Server Error" not in out


def test_deploy_error_returns_its_exit_code(app_root, capsys):
    cli = FakeCLI([], deploy=(1, "Error: failed to deploy app\nvalidation failed"))
    assert dr.main(["--change-log", "x"], runner=cli) == 1
    assert len(cli.calls) == 1
    assert "validation failed" in capsys.readouterr().out


def test_timeout_reports_how_to_continue(app_root, capsys):
    cli = FakeCLI([table([("bbb", "v1.0.0-pre-release", "In progress")])])
    assert dr.main(["--change-log", "x", "--timeout", "0"], runner=cli) == 3
    out = capsys.readouterr().out
    assert "still in progress" in out
    assert "--deployment-id bbb" in out


def test_requires_app_root(tmp_path, monkeypatch, capsys):
    monkeypatch.chdir(tmp_path)
    assert dr.main(["--change-log", "x"], runner=FakeCLI([])) == 2
    assert "manifest.yml" in capsys.readouterr().out


def test_release_failure_is_reported(app_root):
    cli = FakeCLI([table([("bbb", "v1.0.0-pre-release", "🟢 Successful")])],
                  release=(1, "Error: release failed"))
    assert dr.main(["--change-log", "x"], runner=cli) == 1



def test_default_timeout_fits_one_shell_command(app_root, monkeypatch):
    """Assistants cap one shell command at 600 s; the script stops waiting first so exit 3 prints."""
    waited = {}

    def fake_wait(_runner, _version, timeout, _interval):
        waited["timeout"] = timeout
        return "bbb", "In progress"

    monkeypatch.setattr(dr, "wait_for", fake_wait)
    assert dr.main(["--change-log", "x"], runner=FakeCLI([])) == 3
    assert waited["timeout"] < 600
