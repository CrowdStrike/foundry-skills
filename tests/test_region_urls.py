"""The scripts' region-to-API-URL maps agree with FalconPy's.

action_search.py and upgrade_manifest.py turn a Foundry CLI profile's
cloud_region into an API base URL with their own maps, so each entry has to
match the base URL FalconPy uses for that region.
"""

import ast
import os
import re

import pytest
from falconpy._util import confirm_base_url  # pylint: disable=import-error

_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCES = [
    "skills/workflows-development/scripts/action_search.py",
    "skills/app-upgrades/scripts/upgrade_manifest.py",
]


def _region_map(path):
    with open(os.path.join(_ROOT, path), encoding="utf-8") as f:
        tree = ast.parse(f.read())
    for node in ast.walk(tree):
        if isinstance(node, ast.Dict) and node.keys and all(
                isinstance(k, ast.Constant) and k.value == "us-1" for k in node.keys[:1]):
            return {k.value: v.value for k, v in zip(node.keys, node.values)}
    raise AssertionError(f"no region map in {path}")


@pytest.mark.parametrize("path", SOURCES)
def test_region_map_matches_falconpy(path):
    regions = _region_map(path)
    assert {"us-1", "us-2", "eu-1", "us-gov-1", "us-gov-2"} <= set(regions)
    for region, url in regions.items():
        assert url == confirm_base_url(region), f"{path}: {region}"


def test_manual_fallback_lists_every_region():
    with open(os.path.join(_ROOT, "skills/workflows-development/references/action-discovery.md"),
              encoding="utf-8") as f:
        hosts = dict(re.findall(r"'(us-1|us-2|eu-1|us-gov-1|us-gov-2)':'([^']+)'", f.read()))
    assert len(hosts) == 5
    for region, host in hosts.items():
        assert f"https://{host}" == confirm_base_url(region), region
