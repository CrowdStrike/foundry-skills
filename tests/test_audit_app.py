"""Tests for skills/app-audit/scripts/audit_app.py."""

import json
import os
import time

import pytest
import yaml

from audit_app import FUNCTION_COUNT_WARN, PYCACHE_PATTERN, Audit, main


def write_app(root, manifest, files=None):
    """Write manifest.yml plus any extra files (str content, or dict/list as JSON)."""
    (root / "manifest.yml").write_text(yaml.safe_dump(manifest, sort_keys=False))
    for rel, content in (files or {}).items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content if isinstance(content, str) else json.dumps(content))
    return root


def function(name, handlers, language="python", path=None):
    return {"name": name, "language": language, "path": path or f"functions/{name}", "handlers": handlers}


def handler(name, request_schema=None, response_schema=None, workflow=True):
    return {
        "name": name, "method": "POST", "api_path": f"/{name.replace(' ', '-')}",
        "request_schema": request_schema, "response_schema": response_schema,
        "workflow_integration": {"id": "", "disruptive": False, "system_action": False} if workflow else None,
    }


def checks(app_dir):
    return [f.check for f in Audit(app_dir).run()]


def schema(*props):
    return {"type": "object", "properties": {p: {"type": "string"} for p in props}}


# ── functions ─────────────────────────────────────────────────


def test_clean_app_has_no_findings(tmp_path):
    write_app(tmp_path, {"name": "clean", "functions": [function("lookup", [handler("lookup_host")])]})
    assert checks(tmp_path) == []


def test_function_count_warns_above_threshold(tmp_path):
    funcs = [function(f"fn_{i:02d}", [handler("collect")]) for i in range(FUNCTION_COUNT_WARN + 1)]
    write_app(tmp_path, {"name": "big", "functions": funcs})
    assert "function-count" in checks(tmp_path)


def test_function_count_at_threshold_is_fine(tmp_path):
    funcs = [function(f"fn_{i:02d}", [handler("collect")]) for i in range(FUNCTION_COUNT_WARN)]
    write_app(tmp_path, {"name": "ok", "functions": funcs})
    assert "function-count" not in checks(tmp_path)


def test_handler_name_length_matches_cli_bounds(tmp_path):
    write_app(tmp_path, {"name": "names", "functions": [
        function("short", [handler("read")]),
        function("exact", [handler("merge")]),
        function("long", [handler("x" * 65)]),
    ]})
    found = [f for f in Audit(tmp_path).run() if f.check == "handler-name-length"]
    assert sorted(f.message.split("'")[3] for f in found) == ["read", "x" * 65]


def test_duplicate_handler_names_in_one_function(tmp_path):
    write_app(tmp_path, {"name": "dups", "functions": [function("grouped", [handler("collect"), handler("collect")])]})
    assert checks(tmp_path) == ["handler-name-duplicate"]


def test_same_handler_name_in_different_functions_is_fine(tmp_path):
    write_app(tmp_path, {"name": "ok", "functions": [function("a_func", [handler("collect")]),
                                                     function("b_func", [handler("collect")])]})
    assert checks(tmp_path) == []


def test_stray_pycache_is_reported_once(tmp_path):
    write_app(tmp_path, {"name": "cache", "functions": [function("one_fn", [handler("handle")]),
                                                        function("two_fn", [handler("handle")])]},
              {"functions/one_fn/__pycache__/main.cpython-314.pyc": "",
               "functions/two_fn/__pycache__/main.cpython-314.pyc": ""})
    found = [f for f in Audit(tmp_path).run() if f.check == "pycache-not-ignored"]
    assert len(found) == 1 and found[0].fixable and "2 __pycache__/ directories" in found[0].message


def test_pycache_covered_by_any_matching_pattern(tmp_path):
    # The CLI searches each pattern anywhere in the path, like the samples' ".+/__pycache__/.+".
    write_app(tmp_path, {"name": "cache", "ignored": [".+/__pycache__/.+"],
                         "functions": [function("one_fn", [handler("handle")])]},
              {"functions/one_fn/__pycache__/main.cpython-314.pyc": ""})
    assert checks(tmp_path) == []


def test_hidden_directories_are_never_deployed(tmp_path):
    write_app(tmp_path, {"name": "venv", "functions": [function("one_fn", [handler("handle")])]},
              {"functions/one_fn/.venv/lib/__pycache__/x.pyc": "",
               "functions/one_fn/.venv/lib/settings.py": "KEY = os.environ['API_KEY']\n"})
    assert checks(tmp_path) == []


def test_credential_from_environment(tmp_path):
    write_app(tmp_path, {"name": "env", "functions": [function("caller", [handler("call_api")])]},
              {"functions/caller/main.py": "import os\ntoken = os.environ.get('VENDOR_API_TOKEN')\n"
                                           "level = os.environ.get('LOG_LEVEL')\n"})
    found = [f for f in Audit(tmp_path).run() if f.check == "secret-in-env"]
    assert [f.file for f in found] == ["functions/caller/main.py:2"]


# ── workflows ─────────────────────────────────────────────────


def workflow_app(tmp_path, actions, wf_extra=None, handlers=None, files=None):
    doc = {"name": "wf", "provision_on_install": True, "trigger": {"name": "On demand", "type": "On demand"},
           "actions": actions, **(wf_extra or {})}
    all_files = {"workflows/wf.yml": yaml.safe_dump(doc, sort_keys=False), **(files or {})}
    return write_app(tmp_path, {
        "name": "wf-app",
        "functions": [function("collector", handlers or [handler("collect_data", "request_schema.json",
                                                                  "response_schema.json")])],
        "workflows": [{"name": "wf", "path": "workflows/wf.yml"}],
    }, all_files)


SCHEMAS = {"functions/collector/request_schema.json": schema("source"),
           "functions/collector/response_schema.json": schema("device_count")}


def test_undeclared_request_property(tmp_path):
    workflow_app(tmp_path, {"run": {"id": "functions.collector.collect_data",
                                    "properties": {"source": "devices", "client_id": "x"}}}, files=SCHEMAS)
    found = [f for f in Audit(tmp_path).run() if f.check == "request-property-undeclared"]
    assert len(found) == 1 and "client_id" in found[0].message and "source" not in found[0].message


def test_handler_without_request_schema_drops_every_property(tmp_path):
    workflow_app(tmp_path, {"run": {"id": "functions.collector.collect_data", "properties": {"source": "x"}}},
                 handlers=[handler("collect_data")])
    assert checks(tmp_path) == ["request-property-undeclared"]


def test_handler_name_with_spaces_in_action_id(tmp_path):
    workflow_app(tmp_path, {"run": {"id": "functions.collector.Collect all data", "properties": {"source": "x"}}},
                 handlers=[handler("Collect all data", "request_schema.json")], files=SCHEMAS)
    assert checks(tmp_path) == []


def test_unknown_function_action(tmp_path):
    workflow_app(tmp_path, {"run": {"id": "functions.collector.nope_handler", "properties": {}}}, files=SCHEMAS)
    assert checks(tmp_path) == ["unknown-function-action"]


def test_function_without_workflow_integration(tmp_path):
    workflow_app(tmp_path, {"run": {"id": "functions.collector.collect_data", "properties": {}}},
                 handlers=[handler("collect_data", workflow=False)])
    assert checks(tmp_path) == ["missing-workflow-integration"]


def test_output_key_missing_from_response_schema(tmp_path):
    actions = {"run": {"id": "functions.collector.collect_data", "properties": {"source": "x"}, "next": ["out"]},
               "out": {"id": "aadbf530e35fc452a032f5f8acaaac2a",
                       "properties": {"text_data": "${data['run.FaaS.collector.collect_data.host_count']}"}}}
    workflow_app(tmp_path, actions, files=SCHEMAS)
    found = [f for f in Audit(tmp_path).run() if f.check == "response-key-missing"]
    assert len(found) == 1 and "host_count" in found[0].message
    assert found[0].severity == "error"


def test_additional_properties_true_does_not_prevent_finding(tmp_path):
    """additionalProperties: true lets a function return extra fields at runtime, but the
    workflow validator only reads declared properties — undeclared fields cause install failure."""
    schema_with_additional = {
        "type": "object", "additionalProperties": True,
        "properties": {"device_count": {"type": "string"}}
    }
    actions = {"run": {"id": "functions.collector.collect_data", "properties": {"source": "x"}, "next": ["out"]},
               "out": {"id": "aadbf530e35fc452a032f5f8acaaac2a",
                       "properties": {"text_data": "${data['run.FaaS.collector.collect_data.host_count']}"}}}
    files = {"functions/collector/request_schema.json": schema("source"),
             "functions/collector/response_schema.json": schema_with_additional}
    workflow_app(tmp_path, actions, files=files)
    found = [f for f in Audit(tmp_path).run() if f.check == "response-key-missing"]
    assert len(found) == 1 and "host_count" in found[0].message


def test_multiple_missing_response_keys_all_reported(tmp_path):
    """When a workflow references several undeclared fields, each one is flagged."""
    actions = {"run": {"id": "functions.collector.collect_data", "properties": {"source": "x"}, "next": ["a", "b"]},
               "a": {"id": "aadbf530e35fc452a032f5f8acaaac2a",
                     "properties": {"x": "${data['run.FaaS.collector.collect_data.host_count']}"}},
               "b": {"id": "aadbf530e35fc452a032f5f8acaaac2a",
                     "properties": {"y": "${data['run.FaaS.collector.collect_data.failed_actions']}"}}}
    workflow_app(tmp_path, actions, files=SCHEMAS)
    found = [f for f in Audit(tmp_path).run() if f.check == "response-key-missing"]
    fields = {f.message.split("'")[1] for f in found}
    assert fields == {"host_count", "failed_actions"}


def test_declared_response_key_is_not_flagged(tmp_path):
    """A field that IS declared in response_schema properties should produce no finding."""
    actions = {"run": {"id": "functions.collector.collect_data", "properties": {"source": "x"}, "next": ["out"]},
               "out": {"id": "aadbf530e35fc452a032f5f8acaaac2a",
                       "properties": {"text_data": "${data['run.FaaS.collector.collect_data.device_count']}"}}}
    workflow_app(tmp_path, actions, files=SCHEMAS)
    found = [f for f in Audit(tmp_path).run() if f.check == "response-key-missing"]
    assert len(found) == 0


def test_faas_ref_in_yaml_comment_not_flagged(tmp_path):
    """A FaaS reference that only appears in a YAML comment is not a real variable binding."""
    workflow_app(tmp_path, {}, files=SCHEMAS)
    path = tmp_path / "workflows/wf.yml"
    text = path.read_text()
    path.write_text(text + "# old ref: ${data['run.FaaS.collector.collect_data.host_count']}\n")
    found = [f for f in Audit(tmp_path).run() if f.check == "response-key-missing"]
    assert len(found) == 0


def test_faas_ref_in_description_not_flagged(tmp_path):
    """A FaaS path mentioned in a description field (not inside ${data[...]}) is prose, not a binding."""
    actions = {"run": {"id": "functions.collector.collect_data", "properties": {"source": "x"}}}
    workflow_app(tmp_path, actions, wf_extra={
        "description": "reads run.FaaS.collector.collect_data.host_count from the function"}, files=SCHEMAS)
    found = [f for f in Audit(tmp_path).run() if f.check == "response-key-missing"]
    assert len(found) == 0


def test_response_key_missing_downgraded_when_provision_false(tmp_path):
    """Install doesn't create a workflow with provision_on_install: false, so severity is warn."""
    actions = {"run": {"id": "functions.collector.collect_data", "properties": {"source": "x"}, "next": ["out"]},
               "out": {"id": "aadbf530e35fc452a032f5f8acaaac2a",
                       "properties": {"text_data": "${data['run.FaaS.collector.collect_data.host_count']}"}}}
    workflow_app(tmp_path, actions, wf_extra={"provision_on_install": False}, files=SCHEMAS)
    found = [f for f in Audit(tmp_path).run() if f.check == "response-key-missing"]
    assert len(found) == 1
    assert found[0].severity == "warn"


def test_response_key_missing_error_when_provision_missing(tmp_path):
    """When provision_on_install is absent, --fix adds true, so the field would block install."""
    actions = {"run": {"id": "functions.collector.collect_data", "properties": {"source": "x"}, "next": ["out"]},
               "out": {"id": "aadbf530e35fc452a032f5f8acaaac2a",
                       "properties": {"text_data": "${data['run.FaaS.collector.collect_data.host_count']}"}}}
    workflow_app(tmp_path, actions, files=SCHEMAS)
    path = tmp_path / "workflows/wf.yml"
    doc = yaml.safe_load(path.read_text())
    del doc["provision_on_install"]
    path.write_text(yaml.safe_dump(doc, sort_keys=False))
    found = [f for f in Audit(tmp_path).run() if f.check == "response-key-missing"]
    assert len(found) == 1
    assert found[0].severity == "error"


def test_output_path_matches_handler_with_spaces_removed(tmp_path):
    actions = {"run": {"id": "functions.collector.Collect data", "properties": {"source": "x"}},
               "out": {"id": "aadbf530e35fc452a032f5f8acaaac2a",
                       "properties": {"text_data": "${data['run.FaaS.collector.Collectdata.device_count']}"}}}
    workflow_app(tmp_path, actions, handlers=[handler("Collect data", "request_schema.json", "response_schema.json")],
                 files=SCHEMAS)
    assert checks(tmp_path) == []


def test_missing_provision_on_install(tmp_path):
    workflow_app(tmp_path, {}, files=SCHEMAS)
    path = tmp_path / "workflows/wf.yml"
    doc = yaml.safe_load(path.read_text())
    del doc["provision_on_install"]
    path.write_text(yaml.safe_dump(doc, sort_keys=False))
    assert checks(tmp_path) == ["provision-on-install-missing"]


def test_multi_instance_does_not_exempt_provision_on_install(tmp_path):
    # multi_instance lets the same workflow name exist more than once in a CID; it says
    # nothing about whether installing creates the workflow.
    workflow_app(tmp_path, {}, files=SCHEMAS)
    path = tmp_path / "workflows/wf.yml"
    doc = yaml.safe_load(path.read_text())
    del doc["provision_on_install"]
    doc["multi_instance"] = True
    path.write_text(yaml.safe_dump(doc, sort_keys=False))
    assert checks(tmp_path) == ["provision-on-install-missing"]


def test_provision_on_install_false_is_info(tmp_path):
    workflow_app(tmp_path, {}, wf_extra={"provision_on_install": False}, files=SCHEMAS)
    assert [(f.check, f.severity) for f in Audit(tmp_path).run()] == [("provision-on-install-false", "info")]


# ── API integrations ─────────────────────────────────────────


def spec_app(tmp_path, servers):
    return write_app(tmp_path, {"name": "api", "api_integrations": [{"name": "Vendor", "path": "api-integrations/v.json"}]},
                     {"api-integrations/v.json": {"openapi": "3.0.0", "servers": servers, "paths": {}}})


def test_server_url_with_protocol_and_variables(tmp_path):
    spec_app(tmp_path, [{"url": "https://{domain}", "variables": {"domain": {"description": "Your domain"}}}])
    assert checks(tmp_path) == ["server-url-protocol"]


def test_variable_default_without_enum(tmp_path):
    spec_app(tmp_path, [{"url": "{domain}", "variables": {"domain": {"default": "acme.okta.com"}}}])
    assert checks(tmp_path) == ["server-variable-default"]


def test_variable_default_with_enum_is_fine(tmp_path):
    spec_app(tmp_path, [{"url": "{host}", "variables": {"host": {"default": "api.crowdstrike.com",
                                                                 "enum": ["api.crowdstrike.com"]}}}])
    assert checks(tmp_path) == []


def test_fixed_https_url_is_fine(tmp_path):
    spec_app(tmp_path, [{"url": "https://api.vendor.com"}])
    assert checks(tmp_path) == []


# ── UI ───────────────────────────────────────────────────────


def ui_app(tmp_path, built, src_newer=False):
    files = {"ui/pages/home/src/App.js": "export default 1\n"}
    if built:
        files["ui/pages/home/dist/index.html"] = "<html></html>"
    write_app(tmp_path, {"name": "ui", "ui": {"pages": {"home": {
        "name": "home", "path": "ui/pages/home/dist", "entrypoint": "ui/pages/home/dist/index.html"}}}}, files)
    if built:
        old, new = time.time() - 100, time.time()
        os.utime(tmp_path / "ui/pages/home/dist/index.html", (old, old) if src_newer else (new, new))
        os.utime(tmp_path / "ui/pages/home/src/App.js", (new, new) if src_newer else (old, old))
    return tmp_path


def test_ui_never_built(tmp_path):
    assert checks(ui_app(tmp_path, built=False)) == ["ui-not-built"]


def test_ui_built_before_last_source_change(tmp_path):
    assert checks(ui_app(tmp_path, built=True, src_newer=True)) == ["ui-stale-build"]


def test_ui_built_after_source_is_fine(tmp_path):
    assert checks(ui_app(tmp_path, built=True)) == []


def test_json_defined_extension_needs_no_build(tmp_path):
    write_app(tmp_path, {"name": "ui", "ui": {"extensions": [{"name": "TI", "path": "ui/extensions/ti/ti.json",
                                                              "entrypoint": "", "sockets": ["activity.detections.details"]}]}},
              {"ui/extensions/ti/ti.json": {}})
    assert checks(tmp_path) == []


# ── --fix and CLI ────────────────────────────────────────────


MANIFEST_WITH_COMMENT = """# keep this comment
name: fixme
ignored:
  - e2e
functions:
  - name: one_fn
    language: python
    path: functions/one_fn
    handlers:
      - name: handle
        method: POST
        api_path: /handle
workflows:
  - name: wf
    path: workflows/wf.yml
"""


def test_fix_edits_lines_and_keeps_formatting(tmp_path):
    (tmp_path / "manifest.yml").write_text(MANIFEST_WITH_COMMENT)
    (tmp_path / "functions/one_fn/__pycache__").mkdir(parents=True)
    (tmp_path / "functions/one_fn/__pycache__/main.pyc").write_text("")
    (tmp_path / "workflows").mkdir()
    (tmp_path / "workflows/wf.yml").write_text("name: wf\ntrigger:\n    type: On demand\nactions: {}\n")

    assert main([str(tmp_path), "--fix"]) == 0
    manifest = (tmp_path / "manifest.yml").read_text()
    assert manifest.startswith("# keep this comment\n")
    assert yaml.safe_load(manifest)["ignored"] == ["e2e", PYCACHE_PATTERN]
    workflow = (tmp_path / "workflows/wf.yml").read_text()
    assert workflow == "name: wf\nprovision_on_install: true\ntrigger:\n    type: On demand\nactions: {}\n"
    assert checks(tmp_path) == []


def test_fix_adds_ignored_when_absent(tmp_path):
    write_app(tmp_path, {"name": "fixme", "functions": [function("one_fn", [handler("handle")])]},
              {"functions/one_fn/__pycache__/main.pyc": ""})
    main([str(tmp_path), "--fix"])
    assert yaml.safe_load((tmp_path / "manifest.yml").read_text())["ignored"] == [PYCACHE_PATTERN]


def test_fix_leaves_judgment_calls_alone(tmp_path):
    workflow_app(tmp_path, {"run": {"id": "functions.collector.collect_data", "properties": {"client_id": "x"}}},
                 files=SCHEMAS)
    before = (tmp_path / "workflows/wf.yml").read_text()
    assert main([str(tmp_path), "--fix"]) == 1
    assert (tmp_path / "workflows/wf.yml").read_text() == before


def test_json_output_and_exit_codes(tmp_path, capsys):
    write_app(tmp_path, {"name": "names", "functions": [function("short", [handler("read")])]})
    assert main([str(tmp_path), "--json"]) == 1
    out = json.loads(capsys.readouterr().out)
    assert out[0]["check"] == "handler-name-length" and out[0]["skill"].startswith("functions-development")


def test_missing_manifest(tmp_path):
    assert checks(tmp_path) == ["no-manifest"]


def test_fix_appends_to_flow_style_ignored(tmp_path):
    (tmp_path / "manifest.yml").write_text(
        "name: fixme\nignored: [e2e]\nfunctions:\n  - name: one_fn\n    language: python\n"
        "    path: functions/one_fn\n    handlers:\n      - {name: handle, method: POST, api_path: /handle}\n")
    (tmp_path / "functions/one_fn/__pycache__").mkdir(parents=True)
    (tmp_path / "functions/one_fn/__pycache__/main.pyc").write_text("")
    main([str(tmp_path), "--fix"])
    assert yaml.safe_load((tmp_path / "manifest.yml").read_text())["ignored"] == ["e2e", PYCACHE_PATTERN]


def test_unparseable_manifest_is_an_error(tmp_path):
    (tmp_path / "manifest.yml").write_text("name: x\nfunctions:\n  - name: f\n   bad: [\n")
    assert checks(tmp_path) == ["invalid-file"]
    assert main([str(tmp_path)]) == 1


def test_unparseable_workflow_is_an_error(tmp_path):
    workflow_app(tmp_path, {}, files={**SCHEMAS, "workflows/wf.yml": "name: wf\n  bad: [\n"})
    assert checks(tmp_path) == ["invalid-file"]


def test_function_action_inside_loop_is_checked(tmp_path):
    workflow_app(tmp_path, {}, wf_extra={"loops": {"Loop": {"actions": {
        "run": {"id": "functions.collector.collect_data", "properties": {"client_id": "x"}}}}}}, files=SCHEMAS)
    assert checks(tmp_path) == ["request-property-undeclared"]


def _secret_messages(tmp_path, source):
    write_app(tmp_path, {"name": "env", "functions": [function("caller", [handler("call_api")])]},
              {"functions/caller/main.py": source})
    return [f.message for f in Audit(tmp_path).run() if f.check == "secret-in-env"]


def test_graphql_credential_points_to_graphql_guidance(tmp_path):
    messages = _secret_messages(tmp_path, "import os\nsecret = os.environ.get('WIZ_CLIENT_SECRET')\n"
                                          "URL = 'https://api.us1.app.wiz.io/graphql'\n")
    assert len(messages) == 1
    assert "GraphQL" in messages[0] and "Use an API integration" not in messages[0]


def test_rest_credential_still_suggests_api_integration(tmp_path):
    messages = _secret_messages(tmp_path, "import os\ntoken = os.environ.get('VENDOR_API_TOKEN')\n"
                                          "requests.get('https://api.example.com/v1/alerts')\n")
    assert len(messages) == 1
    assert "Use an API integration" in messages[0] and "GraphQL" not in messages[0]


def test_go_credential_from_environment(tmp_path):
    write_app(tmp_path, {"name": "go", "functions": [function("caller", [handler("call_api")], language="go")]},
              {"functions/caller/main.go": 'package main\nvar k = os.Getenv("API_KEY")\n'})
    found = [f for f in Audit(tmp_path).run() if f.check == "secret-in-env"]
    assert [f.file for f in found] == ["functions/caller/main.go:2"]


def test_http_server_url_with_variables(tmp_path):
    spec_app(tmp_path, [{"url": "http://{domain}", "variables": {"domain": {"description": "Your domain"}}}])
    assert checks(tmp_path) == ["server-url-protocol"]


def test_ui_stale_build_with_dist_inside_src(tmp_path):
    files = {"ui/pages/home/src/App.js": "export default 1\n", "ui/pages/home/src/dist/index.html": "<html></html>"}
    write_app(tmp_path, {"name": "ui", "ui": {"pages": {"home": {
        "name": "home", "path": "ui/pages/home/src/dist", "entrypoint": "ui/pages/home/src/dist/index.html"}}}}, files)
    old, new = time.time() - 100, time.time()
    os.utime(tmp_path / "ui/pages/home/src/dist/index.html", (old, old))
    os.utime(tmp_path / "ui/pages/home/src/App.js", (new, new))
    assert checks(tmp_path) == ["ui-stale-build"]
    os.utime(tmp_path / "ui/pages/home/src/App.js", (old - 100, old - 100))
    assert checks(tmp_path) == []


def test_fix_provision_skips_past_block_scalar(tmp_path):
    workflow_app(tmp_path, {}, files={**SCHEMAS, "workflows/wf.yml":
                                      "description: |\n  two\n  lines\nname: wf\nactions: {}"})
    main([str(tmp_path), "--fix"])
    doc = yaml.safe_load((tmp_path / "workflows/wf.yml").read_text())
    assert doc["description"] == "two\nlines\n" and doc["provision_on_install"] is True


@pytest.mark.parametrize("workflow", [
    "{name: wf, actions: {}}\n",
    "{\n  name: wf,\n  actions: {}\n}\n",
    "# comment\nactions: {}\ntrigger: {type: On demand}\n",
], ids=["flow-one-line", "flow-multiline", "no-name-or-description"])
def test_fix_provision_leaves_unsupported_layouts_untouched(tmp_path, workflow):
    workflow_app(tmp_path, {}, files={**SCHEMAS, "workflows/wf.yml": workflow})
    main([str(tmp_path), "--fix"])
    assert (tmp_path / "workflows/wf.yml").read_text() == workflow
    assert "provision-on-install-missing" in checks(tmp_path)


def test_fix_provision_skips_name_inside_a_flow_mapping(tmp_path):
    """A line starting with name: inside a multiline flow mapping is not a top-level key."""
    workflow = "{\nname: wf,\nactions: {}\n}\n"
    workflow_app(tmp_path, {}, files={**SCHEMAS, "workflows/wf.yml": workflow})
    main([str(tmp_path), "--fix"])
    assert (tmp_path / "workflows/wf.yml").read_text() == workflow


def _pycache_app(tmp_path, ignored_line):
    (tmp_path / "manifest.yml").write_text(
        f"name: fixme\n{ignored_line}\nfunctions:\n  - name: one_fn\n    language: python\n"
        "    path: functions/one_fn\n    handlers:\n      - {name: handle, method: POST, api_path: /handle}\n")
    (tmp_path / "functions/one_fn/__pycache__").mkdir(parents=True)
    (tmp_path / "functions/one_fn/__pycache__/main.pyc").write_text("")
    main([str(tmp_path), "--fix"])
    return (tmp_path / "manifest.yml").read_text()


def test_fix_ignored_with_comment_or_null_keeps_one_key(tmp_path):
    text = _pycache_app(tmp_path, "ignored: # patterns\n  - e2e")
    assert text.count("ignored:") == 1 and yaml.safe_load(text)["ignored"] == ["e2e", PYCACHE_PATTERN]


def test_fix_ignored_null(tmp_path):
    text = _pycache_app(tmp_path, "ignored: null")
    assert text.count("ignored:") == 1 and yaml.safe_load(text)["ignored"] == [PYCACHE_PATTERN]


def test_fix_leaves_multiline_flow_ignored_alone(tmp_path):
    text = _pycache_app(tmp_path, "ignored: [\n  e2e\n]")
    assert text.count("ignored:") == 1 and yaml.safe_load(text)["ignored"] == ["e2e"]


def test_falcon_client_fallback_is_not_a_secret_finding(tmp_path):
    write_app(tmp_path, {"name": "go", "functions": [function("caller", [handler("call_api")], language="go")]},
              {"functions/caller/main.go": 'package main\nvar s = os.Getenv("FALCON_CLIENT_SECRET")\n'})
    assert checks(tmp_path) == []


# ── blueprint leftovers ──────────────────────────────────────

BLUEPRINT_FILES = {
    "README.md": "# foundry-js-blueprint-react\n\nReact blueprint for Foundry UI application development.\n",
    "LICENSE": "MIT License\n\nCopyright (c) 2023-Present CrowdStrike\n",
    ".github/dependabot.yml": "version: 2\n",
    ".github/workflows/main.yml": "name: Blueprint CI\non: [ push, pull_request ]\n",
}


def scaffolded(root, folder="ui/pages/home", overrides=None):
    """An app whose page folder holds what `foundry ui pages create` copies in today."""
    files = {f"{folder}/{rel}": text for rel, text in {**BLUEPRINT_FILES, **(overrides or {})}.items()}
    return write_app(root, {"name": "ui"}, files)


def leftovers(app_dir):
    return sorted((f.file, f.fixable) for f in Audit(app_dir).run() if f.check == "blueprint-leftover")


def test_blueprint_leftovers_flagged_in_a_page(tmp_path):
    assert leftovers(scaffolded(tmp_path)) == [
        ("ui/pages/home/.github", True), ("ui/pages/home/LICENSE", True), ("ui/pages/home/README.md", True)]


def test_blueprint_leftovers_flagged_in_an_extension(tmp_path):
    found = leftovers(scaffolded(tmp_path, folder="ui/extensions/okta"))
    assert [f for f, _ in found] == [
        "ui/extensions/okta/.github", "ui/extensions/okta/LICENSE", "ui/extensions/okta/README.md"]


def test_fix_deletes_blueprint_leftovers_and_keeps_the_rest(tmp_path):
    scaffolded(tmp_path, overrides={"src/App.jsx": "export default 1;\n"})
    assert main([str(tmp_path), "--fix"]) == 0
    page = tmp_path / "ui/pages/home"
    assert sorted(p.name for p in page.iterdir()) == ["src"]
    assert (page / "src/App.jsx").read_text() == "export default 1;\n"


@pytest.mark.parametrize("rel, text", [
    ("README.md", "# Okta users\n\nShows the users from Okta.\n"),
    ("LICENSE", "Apache License\nVersion 2.0\n"),
    (".github/workflows/main.yml", "name: My app CI\n"),
], ids=["own-readme", "other-license", "own-workflow"])
def test_fix_keeps_a_file_that_does_not_match_the_blueprint(tmp_path, rel, text):
    scaffolded(tmp_path, overrides={rel: text})
    main([str(tmp_path), "--fix"])
    kept = tmp_path / "ui/pages/home" / rel
    assert kept.read_text() == text
    finding = next(f for f in Audit(tmp_path).run() if f.check == "blueprint-leftover")
    assert not finding.fixable and "check it first" in finding.message


def test_fix_keeps_a_github_folder_with_extra_files(tmp_path):
    scaffolded(tmp_path, overrides={".github/CODEOWNERS": "* @team\n"})
    main([str(tmp_path), "--fix"])
    assert (tmp_path / "ui/pages/home/.github/CODEOWNERS").is_file()


def test_readme_at_the_app_root_is_not_a_leftover(tmp_path):
    write_app(tmp_path, {"name": "ui"}, {"README.md": "# foundry-js-blueprint-react\n", "ui/pages/home/src/a.js": ""})
    assert leftovers(tmp_path) == []
# ── FalconPy version ─────────────────────────────────────────


def python_app(root, requirements):
    return write_app(root, {"name": "py", "functions": [function("lookup", [handler("lookup_host")])]},
                     {"functions/lookup/main.py": "", "functions/lookup/requirements.txt": requirements})


@pytest.mark.parametrize("line, spec", [
    ("crowdstrike-falconpy==1.6.6", "==1.6.6"),
    ("crowdstrike-falconpy==1.6.7", "==1.6.7"),
    ("crowdstrike-falconpy>=1.4.7", ">=1.4.7"),
    ("crowdstrike-falconpy ~= 1.5", "~= 1.5"),
    ("CrowdStrike-FalconPy[dev]>=1.5,<2", ">=1.5,<2"),
], ids=["exact-old", "exact-latest", "floor", "compatible", "extras-and-range"])
def test_falconpy_with_any_version_is_flagged(tmp_path, line, spec):
    python_app(tmp_path, f"crowdstrike-foundry-function==1.1.4\n{line}\n")
    found = [f for f in Audit(tmp_path).run() if f.check == "falconpy-pinned"]
    assert [(f.file, f.fixable) for f in found] == [("functions/lookup/requirements.txt:2", True)]
    assert f"'{spec}'" in found[0].message


@pytest.mark.parametrize("requirements", [
    "crowdstrike-foundry-function==1.1.4\ncrowdstrike-falconpy\n",
    "crowdstrike-falconpy  # latest SDK\n",
    "crowdstrike-falconpy-extra==1.0\n",
    "# crowdstrike-falconpy==1.6.6\ncrowdstrike-falconpy\n",
], ids=["unpinned", "unpinned-with-comment", "other-package", "commented-out-pin"])
def test_unpinned_falconpy_is_fine(tmp_path, requirements):
    assert "falconpy-pinned" not in checks(python_app(tmp_path, requirements))


@pytest.mark.parametrize("line, fixed", [
    ("crowdstrike-falconpy==1.6.6", "crowdstrike-falconpy"),
    ("crowdstrike-falconpy >= 1.4.7  # min for Alerts", "crowdstrike-falconpy  # min for Alerts"),
    ("crowdstrike-falconpy[dev]>=1.5", "crowdstrike-falconpy[dev]"),
], ids=["exact", "floor-with-comment", "extras"])
def test_fix_strips_the_falconpy_version_only(tmp_path, line, fixed):
    python_app(tmp_path, f"crowdstrike-foundry-function==1.1.4\n{line}\nrequests==2.32.5\n")
    assert main([str(tmp_path), "--fix"]) == 0
    req = (tmp_path / "functions/lookup/requirements.txt").read_text()
    assert req == f"crowdstrike-foundry-function==1.1.4\n{fixed}\nrequests==2.32.5\n"
    assert "falconpy-pinned" not in checks(tmp_path)


def test_falconpy_pin_in_a_go_function_folder_is_ignored(tmp_path):
    write_app(tmp_path, {"name": "go", "functions": [function("lookup", [handler("lookup_host")], language="go")]},
              {"functions/lookup/main.go": "package main\n", "functions/lookup/requirements.txt": "crowdstrike-falconpy==1.6.6\n"})
    assert "falconpy-pinned" not in checks(tmp_path)
