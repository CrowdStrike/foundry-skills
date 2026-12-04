"""FalconPy methods the skills and use cases call must exist.

Agents copy these snippets into function handlers, and a method FalconPy
doesn't have passes `foundry apps validate`, then raises AttributeError on the
first call. This is the test form of functions-falcon-api's rule to confirm a
method with dir() before calling it: every `Class().method(` call in a Python
block, every method called on a variable assigned from a FalconPy class, and
every method in the functions-falcon-api scope table is checked against the
installed FalconPy.
"""

import os
import re

import falconpy  # pylint: disable=import-error
import pytest

_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FENCE = re.compile(r"^\s*```python\s*$")
SCOPE_TABLE = os.path.join(_ROOT, "skills", "functions-falcon-api", "SKILL.md")
# RTR command names inside batch_*_command calls, not FalconPy methods
RTR_COMMANDS = {"runscript", "put", "run"}


def _is_falconpy_class(name):
    return isinstance(getattr(falconpy, name, None), type)


def _markdown_files():
    for top in ("skills", "use-cases"):
        for dirpath, _, names in os.walk(os.path.join(_ROOT, top)):
            yield from (os.path.join(dirpath, n) for n in names if n.endswith(".md"))
    yield os.path.join(_ROOT, "AGENTS.md")


def _python_blocks(path):
    with open(path, encoding="utf-8") as f:
        lines = f.read().split("\n")
    i = 0
    while i < len(lines):
        if FENCE.match(lines[i]):
            end = i + 1
            while end < len(lines) and lines[end].strip() != "```":
                end += 1
            yield i + 2, "\n".join(lines[i + 1:end])
            i = end
        i += 1


def _calls_in(block):
    """(class, method) for Class().method( and for x.method( where x = Class(...)."""
    variables = {}
    # `x = Class(...)` and `x, y = ClassA(), ClassB()`
    for targets, values in re.findall(r"^\s*([\w, ]+?)\s*=\s*([A-Z].*)$", block, re.M):
        classes = re.findall(r"\b([A-Z]\w*)\s*\(", values)
        names = [n.strip() for n in targets.split(",")]
        if len(names) == 1 and classes:
            classes = classes[:1]
        for var, cls in zip(names, classes):
            if _is_falconpy_class(cls):
                variables[var] = cls
    for cls, method in re.findall(r"\b([A-Z]\w*)\([^()]*\)\.(\w+)\s*\(", block):
        if _is_falconpy_class(cls):
            yield cls, method
    for var, method in re.findall(r"\b(\w+)\.(\w+)\s*\(", block):
        if var in variables:
            yield variables[var], method


def _snippet_calls():
    calls = set()
    for path in _markdown_files():
        if not os.path.exists(path):
            continue
        for line, block in _python_blocks(path):
            for cls, method in _calls_in(block):
                calls.add((cls, method, f"{os.path.relpath(path, _ROOT)}:{line}"))
    return sorted(calls)


def _scope_table_calls():
    with open(SCOPE_TABLE, encoding="utf-8") as f:
        rows = [l for l in f if l.startswith("| `")]
    calls = set()
    for row in rows:
        cells = [c.strip() for c in row.strip().strip("|").split("|")]
        classes = [c for c in re.findall(r"`(\w+)`", cells[0]) if _is_falconpy_class(c)]
        methods = set(re.findall(r"`(\w+)`", cells[1])) - RTR_COMMANDS
        calls.update((cls, method) for cls in classes for method in methods)
    return sorted(calls)


SNIPPET_CALLS = _snippet_calls()
TABLE_CALLS = _scope_table_calls()


def test_snippets_call_falconpy():
    """Guards the resolver: if it finds almost nothing, the checks below prove nothing."""
    assert len(SNIPPET_CALLS) >= 20, "the call resolver stopped finding FalconPy calls"


@pytest.mark.parametrize("cls,method,where", SNIPPET_CALLS, ids=[f"{c}.{m}" for c, m, _ in SNIPPET_CALLS])
def test_snippet_method_exists(cls, method, where):
    """Each FalconPy method a Python snippet calls exists on its class."""
    assert hasattr(getattr(falconpy, cls), method), f"{where}: FalconPy {cls} has no {method}()"


@pytest.mark.parametrize("cls,method", TABLE_CALLS, ids=[f"{c}.{m}" for c, m in TABLE_CALLS])
def test_scope_table_method_exists(cls, method):
    """Each method in the functions-falcon-api scope table exists on its class."""
    assert hasattr(getattr(falconpy, cls), method), f"functions-falcon-api scope table: {cls} has no {method}()"
