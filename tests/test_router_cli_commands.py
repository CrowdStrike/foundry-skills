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


def _help_commands(*args):
    out = subprocess.run(["foundry", *args, "--help"], capture_output=True, text=True, timeout=30,
                         check=False).stdout
    # Commands sit under one or more "... Commands" headings, before "Flags:"
    start = out.find("Commands")
    block = out[start:].split("\nFlags:", 1)[0] if start >= 0 else ""
    return [line.split()[0] for line in block.splitlines() if line.startswith("  ") and line.split()]


def _live_cli_commands():
    """Every `foundry <command> [<subcommand>]` the installed CLI's --help lists."""
    skip = {"completion", "help", "version"}
    top = [cmd for cmd in _help_commands() if cmd not in skip]
    if not top:
        pytest.skip("couldn't read commands from `foundry --help`; its layout may have changed")
    for cmd in top:
        subs = _help_commands(cmd)
        yield from ([f"foundry {cmd} {sub}" for sub in subs] if subs else [f"foundry {cmd}"])


@pytest.mark.skipif(not shutil.which("foundry"), reason="Foundry CLI not installed")
def test_router_matches_every_installed_cli_command():
    """The router recognizes each command the installed CLI offers, so a new CLI command
    fails here until it's added to CLI_COMMANDS in foundry-skill-router.sh."""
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
