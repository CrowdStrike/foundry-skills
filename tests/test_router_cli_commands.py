"""The router's CLI command pattern matches every Foundry CLI command.

hooks/foundry-skill-router.sh treats a prompt that names a Foundry CLI command
(`foundry apps deploy`, `foundry rtr-scripts run`) as Foundry work. The pattern
lists the CLI's commands, so it has to change when the CLI adds one. When the
CLI is installed, the live test reads the command tree from `foundry --help`.
"""

import os
import re
import shutil
import subprocess

import pytest

_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROUTER = os.path.join(_ROOT, "hooks", "foundry-skill-router.sh")

# Foundry CLI 2.1.3: each command and its subcommands, from `foundry <cmd> --help`
CLI_213 = {
    "login": [],
    "agents": ["create", "delete"],
    "knowledge-bases": ["create", "delete"],
    "api-integrations": ["create", "run", "view"],
    "apps": ["clone", "create", "delete", "deploy", "list", "list-deployments", "list-usecases",
             "logs", "release", "run", "sync", "validate"],
    "auth": ["permissions", "roles", "scopes"],
    "collections": ["create"],
    "docs": ["add", "create"],
    "functions": ["create", "exec", "logs", "run", "test"],
    "logging": ["configure"],
    "profile": ["activate", "create", "delete", "list"],
    "rtr-scripts": ["create", "run"],
    "saved-searches": ["create", "delete", "edit", "list", "upload"],
    "ui": ["extensions", "navigation", "pages", "run", "set-homepage"],
    "workflows": ["actions", "create", "executions", "triggers"],
}


def _router_pattern():
    with open(ROUTER, encoding="utf-8") as f:
        commands = re.search(r"CLI_COMMANDS='([^']+)'", f.read()).group(1)
    posix = r"(^|[^[:alnum:]_-])foundry[[:space:]]+(" + commands + r")([^[:alnum:]_-]|$)"
    return re.compile(posix.replace("[:space:]", r"\s").replace("[:alnum:]", "a-zA-Z0-9"))


def _commands(tree):
    for command, subs in tree.items():
        if not subs:
            yield f"foundry {command}"
        for sub in subs:
            yield f"foundry {command} {sub}"


@pytest.mark.parametrize("command", sorted(_commands(CLI_213)))
def test_router_matches_each_cli_command(command):
    assert _router_pattern().search(f"why does {command} fail?"), command


@pytest.mark.parametrize("command", ["foundry kb create", "foundry ss create", "foundry saved-search list"])
def test_router_matches_cli_aliases(command):
    assert _router_pattern().search(command), command


@pytest.mark.parametrize("prose", ["the foundry function runs daily", "foundry apps are cool",
                                   "my foundry workflows keep failing"])
def test_router_ignores_cli_nouns_in_prose(prose):
    assert not _router_pattern().search(prose)


def _commands_from_help(output):
    """Read command rows only from the CLI's named command groups."""
    commands = []
    in_group = False
    for line in output.splitlines():
        if re.fullmatch(r"(?:[A-Za-z][A-Za-z -]* )?Commands:?[ \t]*", line):
            in_group = True
        elif not line.startswith("  "):
            in_group = False
        elif in_group:
            match = re.match(r"^  ([a-z0-9][a-z0-9-]*)(?:\s|$)", line)
            if match:
                commands.append(match[1])
    return commands


@pytest.mark.parametrize(("output", "expected"), [
    ("""Commands are grouped below.

Usage:
  foundry [command]

Resource Management Commands
  apps Manage apps

Configuration Commands
  login Sign in

Additional Commands:
  help Show help

Aliases:
  f, app-dev

Flags:
  -h Show help
""", ["apps", "login", "help"]),
    ("""Commands for signing in are described in the docs.

Usage:
  foundry login [flags]

Flags:
  -h Show help
""", []),
])
def test_commands_from_help(output, expected):
    assert _commands_from_help(output) == expected


def _help_commands(*args):
    result = subprocess.run(["foundry", *args, "--help"], capture_output=True, text=True, timeout=30,
                            check=False)
    assert result.returncode == 0, f"`foundry {' '.join((*args, '--help'))}` failed: {result.stderr}"
    return _commands_from_help(result.stdout)


def _live_cli_commands():
    """Top-level leaves and immediate subcommands; the router matches deeper paths by prefix."""
    skip = {"completion", "help", "version"}
    top = [cmd for cmd in _help_commands() if cmd not in skip]
    if not top:
        pytest.skip("couldn't read commands from `foundry --help`; its layout may have changed")
    for cmd in top:
        subs = _help_commands(cmd)
        yield from ([f"foundry {cmd} {sub}" for sub in subs] if subs else [f"foundry {cmd}"])


@pytest.mark.skipif(not shutil.which("foundry"), reason="Foundry CLI not installed")
def test_router_matches_every_installed_cli_command():
    """The router recognizes the installed CLI's command paths."""
    pattern = _router_pattern()
    missed = [cmd for cmd in _live_cli_commands() if not pattern.search(f"why does {cmd} fail?")]
    assert not missed, f"foundry-skill-router.sh doesn't route these CLI commands: {missed}"


def test_every_router_phrase_passes_the_early_exit():
    """The router exits early unless a prompt names foundry, falcon, or crowdstrike."""
    with open(ROUTER, encoding="utf-8") as f:
        source = f.read()
    nouns = re.search(r'NOUNS="([^"]+)"', source).group(1).split("|")
    gate = re.compile(r"foundry|falcon|crowdstrike")
    assert all(gate.search(noun) for noun in nouns), [n for n in nouns if not gate.search(n)]
    assert "*foundry*|*falcon*|*crowdstrike*" in source


def _route(prompt):
    """Send a prompt through the router hook and return its stdout."""
    import json
    payload = json.dumps({"hook_event_name": "UserPromptSubmit", "prompt": prompt})
    return subprocess.run([ROUTER], input=payload, capture_output=True, text=True, timeout=30,
                          check=False, env={**os.environ, "CLAUDE_PLUGIN_ROOT": _ROOT}).stdout


@pytest.mark.skipif(not shutil.which("jq"), reason="jq not installed")
@pytest.mark.parametrize("prompt", [
    "why does foundry apps deploy fail?",
    "run foundry functions exec on my handler",
    "foundry rtr-scripts run keeps timing out",
])
def test_hook_routes_prompts_that_name_a_development_command(prompt):
    assert "FOUNDRY PLUGIN DETECTED" in _route(prompt)


@pytest.mark.skipif(not shutil.which("jq"), reason="jq not installed")
@pytest.mark.parametrize("prompt", [
    "foundry apps are cool",
    "refactor the login form validation in src/auth.ts",
    "foundry completion bash",
])
def test_hook_ignores_prose_and_non_development_commands(prompt):
    assert "FOUNDRY PLUGIN DETECTED" not in _route(prompt)
