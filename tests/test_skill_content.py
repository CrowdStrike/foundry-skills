"""Content evals for Foundry skill documentation.

These tests verify that critical guidance is present in skill files —
acting as regression guards against accidental removal of hard-won lessons.
No network or credentials needed; tests read skill files directly.
"""

import os
import re
import sys
import types

import pytest
import yaml

_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _read_skill(relative_path: str) -> str:
    """Read a skill file and return its content as a string."""
    path = os.path.join(_ROOT, relative_path)
    with open(path) as f:
        return f.read()


# ── LogScale/NGSIEM query recipe (functions-falcon-api) ─────────────────────


class TestNGSIEMQueryRecipe:
    """Verify the NGSIEM query recipe covers Jeevan's Problem 1 and 2."""

    SKILL = "skills/functions-falcon-api/SKILL.md"

    def test_class_disambiguation_present(self):
        """Must state which class to use for querying vs ingestion."""
        content = _read_skill(self.SKILL)
        # Anchor on the disambiguation callout, not the bare class names —
        # both appear in the scope table on main.
        assert "Class Disambiguation" in content
        assert "ingest_data" in content, "must name FoundryLogScale's ingestion method"

    def test_foundry_logscale_search_methods_listed(self):
        """FalconPy's FoundryLogScale has execute and execute_dynamic; the class note lists them."""
        content = _read_skill(self.SKILL)
        assert "does NOT have the search methods" not in content
        assert "`execute`" in content and "execute_dynamic" in content

    def test_search_all_repository_documented(self):
        """Must document 'search-all' as the required repository value."""
        content = _read_skill(self.SKILL)
        assert re.search(r'repository="search-all".{0,200}specific repository name.{0,120}403', content, re.S), \
            "must tie the 403 to passing a specific repository name instead of search-all"

    def test_start_search_method_shown(self):
        """Must show the NGSIEM start_search method."""
        content = _read_skill(self.SKILL)
        assert "start_search" in content
        assert "get_search_status" in content
        # Must use the NGSIEM class, not FoundryLogScale, for searching
        assert "ngsiem.start_search" in content.lower() or \
               "NGSIEM()" in content

    def test_query_scope_documented(self):
        """Must document humio-auth-proxy:read for queries."""
        content = _read_skill(self.SKILL)
        assert "humio-auth-proxy:read" in content

    def test_repo_filter_in_query_string(self):
        """Must show how to filter to a specific repo within the query string."""
        content = _read_skill(self.SKILL)
        assert "#repo=" in content

    def test_start_search_uses_search_keyword(self):
        """start_search must be called with search=, never body=.

        FalconPy's guard reads only kwargs["search"], so a body= call returns a
        locally-generated error and never issues a request. See falconpy#1491.
        """
        content = _read_skill(self.SKILL)
        assert "start_search(repository=REPO, search=" in content, \
            "start_search must be called with search=, not body="
        assert "start_search(repository=REPO, body=" not in content, \
            "body= never reaches the API — see falconpy#1491"

    def test_start_search_reads_resources_key(self):
        """The job id must be read from 'resources', not 'body'.

        start_search renames its success payload to 'resources';
        get_search_status does not. Reading 'body' yields None every time.
        """
        content = _read_skill(self.SKILL)
        assert 'started.get("resources")' in content, \
            "job id must be read from the resources key"
        assert 'started.get("body")' not in content, \
            "start_search renames body -> resources on success"

    def test_method_names_checked_before_calling(self):
        """An eval agent called the nonexistent query_combined_policies; the skill says to check dir() first."""
        content = _read_skill(self.SKILL)
        assert "Check a method exists before calling it" in content
        assert "AttributeError" in content, "say how a guessed name fails, since validate passes"
        assert 'print(dir(falconpy.' in content, "give the agent the command, not just the advice"
        assert "not `query_combined_policies`" in content

    def test_blog_reference_included(self):
        """Must link to the Tech Hub blog post as reference."""
        content = _read_skill(self.SKILL)
        assert "exporting-falcon-next-gen-siem-query-results-to-csv" in content


# ── Function I/O schema requirements (functions-development) ────────────────


class TestNGSIEMQueryUseCase:
    """Agents that picked this use case copied FoundryLogScale.execute_dynamic and failed the query eval.

    functions-falcon-api and the published samples query with NGSIEM on search-all.
    """

    USE_CASE = "use-cases/ngsiem-query-export.md"

    def _python(self):
        return re.findall(r"```python\n(.*?)```", _read_skill(self.USE_CASE), re.S)

    def test_query_examples_use_ngsiem_on_search_all(self):
        queries = [block for block in self._python() if "start_search" in block]
        assert queries, f"{self.USE_CASE}: no NGSIEM start_search example"
        assert all('repository="search-all"' in block for block in queries)

    @pytest.mark.parametrize("payload_key", ["resources", "body"])
    def test_start_error_surfaces_the_sdk_message(self, monkeypatch, payload_key):
        # Imported here so this PR doesn't edit the shared import block.
        import sys  # pylint: disable=import-outside-toplevel
        from types import SimpleNamespace  # pylint: disable=import-outside-toplevel
        from unittest.mock import Mock  # pylint: disable=import-outside-toplevel

        client = Mock()
        client.start_search.return_value = {
            "status_code": 403, payload_key: {"errors": [{"message": "Forbidden"}]},
        }
        monkeypatch.setitem(sys.modules, "falconpy", SimpleNamespace(NGSIEM=lambda: client))
        query_example = next(block for block in self._python() if "def query_ngsiem" in block)
        with pytest.raises(RuntimeError, match=r"start_search failed \(403\).*Forbidden"):
            exec(query_example, {})
        client.get_search_status.assert_not_called()

    def test_no_example_queries_with_foundry_logscale(self):
        for block in self._python():
            assert "execute_dynamic" not in block, f"{self.USE_CASE}: query with NGSIEM, not FoundryLogScale.execute_dynamic"

    def test_description_names_the_ngsiem_search_api(self):
        description = re.search(r"^description: (.*)$", _read_skill(self.USE_CASE), re.M)[1]
        assert "NGSIEM" in description and "FoundryLogScale" not in description



class TestFunctionSchemaRequirements:
    """Verify function schema guidance covers Jeevan's Problem 3."""

    SKILL = "skills/functions-development/SKILL.md"

    def test_output_schema_requirement_documented(self):
        """Must state output schema is required at creation time."""
        content = _read_skill(self.SKILL)
        assert "Function I/O Schemas" in content
        assert "--output-schema" in content

    def test_missing_schema_consequence_explained(self):
        """Must explain what happens without an output schema."""
        content = _read_skill(self.SKILL)
        assert "no visible output" in content or "zero output" in content

    def test_uses_real_manifest_field_names(self):
        """Must use the field names the CLI actually writes.

        The CLI records schemas as request_schema/response_schema on the
        handler. An earlier draft used input_schema/output_schema nested under
        workflow_integration, which does not exist in a real manifest.
        """
        content = _read_skill(self.SKILL)
        assert "request_schema" in content
        assert "response_schema" in content

    def test_wf_expose_alone_is_insufficient(self):
        """Must warn that --wf-expose does not generate schemas."""
        content = _read_skill(self.SKILL)
        assert "Passing `--wf-expose` alone is not enough" in content
        assert re.search(r"`--wf-expose`.{0,120}schema fields are still written as `null`", content, re.S), \
            "must state schema fields are null with --wf-expose alone"

    def test_does_not_claim_manifest_edit_binds_schemas(self):
        """Must state that hand-editing the manifest does not bind schemas."""
        content = _read_skill(self.SKILL)
        schema_section_start = content.find("## Function I/O Schemas")
        assert schema_section_start != -1
        schema_section = content[schema_section_start:schema_section_start + 3000]
        assert "does NOT bind" in schema_section or "does not bind" in schema_section.lower()

    def test_creation_time_requirement_emphasized(self):
        """Must show both CLI schema flags."""
        content = _read_skill(self.SKILL)
        assert "--input-schema" in content and "--output-schema" in content


# ── Workflow deletion warning (workflows-development) ───────────────────────


class TestWorkflowDeletionWarning:
    """Verify workflow deletion danger covers Jeevan's Problem 4."""

    SKILL = "skills/workflows-development/SKILL.md"

    def test_deletion_warning_present(self):
        """Must have a dedicated warning about workflow deletion dangers."""
        content = _read_skill(self.SKILL)
        assert "NEVER Delete and Recreate Workflows" in content or \
               "NEVER delete and recreate" in content.lower()

    def test_duplicate_name_trap_documented(self):
        """Must explain the 'duplicate name' / 409 error that results."""
        content = _read_skill(self.SKILL)
        assert "409" in content or "duplicate name" in content.lower() or \
               "name must be unique" in content

    def test_recovery_cost_explained(self):
        """A 400 dependent-artifact failure still means a fresh app; a 409 doesn't."""
        content = _read_skill(self.SKILL)
        assert "fresh app" in content or \
               "delete the entire app" in content or \
               "deleting the entire app" in content

    def test_dependent_artifact_error_documented(self):
        """Must document the cascading 'dependent artifact failed' error."""
        content = _read_skill(self.SKILL)
        assert "dependent artifact" in content

    def test_alternatives_provided(self):
        """Must direct the reader to update in place rather than recreate."""
        content = _read_skill(self.SKILL)
        # Anchor on the specific instruction — "edit"/"deploy" appear all over
        # this file for unrelated reasons and pass even without the warning.
        assert "update in place" in content.lower()

    def test_old_delete_advice_removed(self):
        """Must NOT advise 'delete and re-create' as a fix for missing workflow_integration."""
        content = _read_skill(self.SKILL)
        # The old advice was exactly this sentence:
        assert "delete and re-create it with the appropriate flags" not in content


# ── AI agents and knowledge bases (ai-agents-development) ───────────────────


class TestWorkflowLoopsAndFunctionOutputs:
    """Loop linking, function output paths, and what mock executions can test."""

    SKILL = "skills/workflows-development/SKILL.md"

    def test_loop_must_be_linked_from_previous_action(self):
        """An unlinked loop deploys and never runs."""
        content = _read_skill(self.SKILL)
        assert "must name it in its `next:` list" in content
        assert "deploys but never runs" in content

    def test_function_output_path(self):
        """Function outputs live under `.FaaS.<function>.<handler>`, loop items under `.#.`."""
        content = _read_skill(self.SKILL)
        assert "${data['action_key.FaaS.<function>.<handler>.<field>']}" in content
        assert "...<field>.#.<item field>" in content

    def test_mock_executions_do_not_resolve_app_references(self):
        """`executions start` fails app function actions with `action not found`."""
        ref = _read_skill("skills/workflows-development/references/advanced-patterns.md")
        assert "always runs a mock execution" in ref
        assert "error code 1202: action not found" in ref


class TestAIAgentsSkill:
    """Verify the AI skill keeps the facts that cost a round trip to rediscover.

    Every assertion here maps to something the CLI does NOT tell you clearly:
    a name length floor that rejects the obvious short names, a build order
    enforced only at manifest-save time, three fields with no CLI flag at all,
    and a --system-prompt that turns a typo into the agent's instructions.
    """

    SKILL = "skills/ai-agents-development/SKILL.md"
    SCHEMA = "skills/ai-agents-development/references/manifest-schema.md"
    KB = "skills/ai-agents-development/references/knowledge-bases.md"

    def test_manifest_path_is_nested_under_ai(self):
        """Agents live at ai.agents, NOT a top-level agents: key.

        The untracked manifest-specification.md in foundrycli documents a
        top-level `agents:` key, which does not match the Go structs. An early
        draft sourced from that doc and produced manifests the CLI rejects.
        """
        content = _read_skill(self.SKILL)
        assert re.search(r"^ai:\n(?:  .*\n|\s*\n)*?  agents:", content, re.M), "agents must be nested under ai:"
        assert re.search(r"^ai:\n(?:  .*\n|\s*\n)*?  knowledge_bases:", content, re.M), \
            "manifest key is knowledge_bases (underscore), nested under ai:"
        assert not re.search(r"^(agents|knowledge_bases):", content, re.M), "no top-level agents/knowledge_bases keys"
        # The on-disk directory is hyphenated while the manifest key is not —
        # getting these backwards is the single easiest mistake to make here.
        assert "knowledge-bases/" in content, "on-disk dir is knowledge-bases (hyphen)"

    def test_build_order_kb_before_agent(self):
        """Must state knowledge bases come first, and name the error if not."""
        content = _read_skill(self.SKILL)
        assert "Build Order Is Mandatory" in content
        assert "which is not defined in the manifest" in content, \
            "must quote the actual failure so it is recognizable"

    def test_name_minimum_length_documented(self):
        """5-char name floor rejects 'kb' and 'agent' — the obvious names."""
        content = _read_skill(self.SKILL)
        assert "5–100" in content or "5-100" in content
        assert "`kb`" in content, "must call out that short names fail"

    def test_kb_validation_asymmetry_documented(self):
        """kb create enforces 5 chars; the manifest validator only needs 1.

        The manifest validators were deliberately relaxed (the AI platform has no
        name restriction) while the create flags were left strict. Documenting
        only one half sends a reader in circles over an inherited manifest.
        """
        content = _read_skill(self.SKILL)
        assert "asymmetry" in content.lower()
        assert "1 character" in content or "one character" in content or "only requires 1" in content

    def test_cli_unsettable_fields_documented(self):
        """model and tools have no CLI flags. Exposure does — it is not in this set."""
        content = _read_skill(self.SKILL)
        assert "Allowed Manifest Hand-Edits" in content
        for field in ("model", "tools"):
            assert f"`{field}`" in content
        assert "Three Fields the CLI Cannot Set" not in content, \
            "exposure gained --expose-* flags; it is no longer hand-edit-only"

    def test_exposure_flags_documented(self):
        """All three --expose-* flags, with the agent_as_tool schema pairing."""
        content = _read_skill(self.SKILL)
        for flag in ("--expose-charlotte-chat", "--expose-agent-as-tool",
                     "--expose-workflow-system-action"):
            assert flag in content, f"missing exposure flag {flag}"
        assert "--input-schema is required when --expose-agent-as-tool is set" in content, \
            "must quote the create-time failure"
        assert "input_schema is required when exposure.agent_as_tool is true" in content, \
            "must quote the manifest-load failure — it breaks every later CLI call"

    def test_exposure_block_omitted_when_unused(self):
        """An absent exposure block is correct, not a missing default.

        Earlier CLI builds always wrote the block with every switch false. It is
        now a pointer with omitempty, so a reader who expects the old shape will
        try to 'repair' a correct manifest.
        """
        content = _read_skill(self.SKILL)
        assert "omitted entirely when nothing is exposed" in content

    def test_delete_commands_documented(self):
        """delete exists for both artifacts and behaves like every other command."""
        content = _read_skill(self.SKILL)
        assert "foundry agents delete" in content
        assert "foundry knowledge-bases delete" in content
        assert "still referenced by agent(s)" in content, \
            "KB deletion is blocked while an agent references it"
        assert "no `list` or `edit`" in content

    def test_delete_takes_no_prompt_like_everything_else(self):
        """delete accepts --no-prompt — do not reintroduce the old exception.

        An earlier CLI build registered these two commands without the flag, so
        passing it failed with 'unknown flag'. That was reverted for consistency
        An earlier CLI build registered these two commands without the flag, so
        passing it failed with 'unknown flag'. That was reverted for consistency.
        Carrying the exception in the docs would send readers to
        Carrying the exception in the docs would send readers to
        strip a flag the CLI now needs.
        """
        for path in (self.SKILL, self.SCHEMA, self.KB):
            content = _read_skill(path)
            assert "unknown flag: --no-prompt" not in content, \
                f"{path} still documents the reverted --no-prompt exception"
        skill = _read_skill(self.SKILL)
        assert "foundry agents delete --name \"Detection Triage Agent\" --no-prompt" in skill, \
            "the delete example must carry --no-prompt like every other command"

    def test_manifest_edit_carve_out_is_scoped(self):
        """The exception to 'never edit manifest.yml' must be explicitly narrow.

        A blanket "editing the manifest is fine here" would erode the rule that
        protects id/path/entrypoint across every other capability.
        """
        content = _read_skill(self.SKILL)
        assert "narrow, explicit exception" in content
        assert "protects the CLI-owned `id`, `path`, `entrypoint`" in content

    def test_model_left_empty_not_invented(self):
        """No invented model IDs — there is no client-side list."""
        content = _read_skill(self.SKILL)
        assert 'model: ""' in content
        assert "platform default" in content.lower()

    def test_orphaned_agent_cannot_be_deleted_by_hand(self):
        """An agent orphaned by `agents delete` stays app-owned and can't be removed.

        The skill once said to delete the orphan in the AgentWorks console. The
        console has no Delete for it and the API rejects the call with code 1012.
        """
        skill = _read_skill(self.SKILL)
        assert "remove the orphan by hand" not in skill
        assert "Delete the orphan in the console" not in skill
        assert "Foundry app attribution mismatch" in skill
        assert "Foundry app attribution mismatch" in _read_skill(self.SCHEMA)

    def test_tools_reference_formats(self):
        """All three tools reference shapes, with exact operation casing."""
        content = _read_skill(self.SKILL)
        assert "action:collections.<collection_name>.<Operation>" in content
        assert "action:mcp/gce/collections:generic:<Operation>" in content
        # The tool registry rejects the ID with `collections:` doubled.
        assert "collections:collections:generic" not in content
        # API-integration tools are referenced by platform tool ID; a
        # name-based alias fails the whole deploy with a bare 500.
        assert "action:mcp/gce/integration:<integration id>~<hash>" in content
        assert "api_integrations.<name>.<agent_tools.name>" not in content
        for op in ("CreateObject", "GetObject", "DeleteObject",
                   "ListObjects", "SearchObjects"):
            assert op in content, f"missing collection operation {op}"

    def test_system_prompt_fallback_trap(self):
        """A typo'd --system-prompt path silently becomes the prompt text."""
        content = _read_skill(self.SKILL)
        assert "inline text" in content
        assert "system_prompt.txt" in content

    def test_output_schema_only_for_json_with_schema(self):
        """json needs no schema; only json_with_schema does."""
        content = _read_skill(self.SKILL)
        assert "`output_format: json` needs **no** schema; only `json_with_schema` does" in content

    def test_schema_filenames_are_fixed(self):
        """The backend reads only input_schema.json / output_schema.json.

        Any other name deploys with no schema (older CLIs) or fails every
        manifest load (newer CLIs), so the naming rule and both error strings
        must stay documented.
        """
        content = _read_skill(self.SKILL)
        assert "input_schema.json" in content
        assert "output_schema.json" in content
        assert "output schema is required when using JSON format" in content
        assert 'output_schema must be "output_schema.json"' in content
        assert "move the inline schema into" in _read_skill(self.SCHEMA)

    def test_workflow_callable_agent_needs_system_action(self):
        """An agent with no exposure flag cannot be called by its own app's workflows.

        Agents read "no flag" as "internal to the app" and fell back to a generic
        LLM action with the prompt copied inline.
        """
        content = _read_skill(self.SKILL)
        assert "No flag means unreachable, even by your own app" in content
        assert "--expose-workflow-system-action` alone" in content

    def test_app_workflow_calls_agent_by_alias(self):
        """An app's workflow references its own agent as `ai_agents.<agent name>`.

        Without this, agents guessed `agents.<name>`, hardcoded the per-CID action ID,
        or fell back to an inline LLM Completion action.
        """
        skill = _read_skill(self.SKILL)
        assert "`ai_agents.<agent name>`" in skill
        assert "references/workflow-invocation.md" in skill
        ref = _read_skill("skills/ai-agents-development/references/workflow-invocation.md")
        assert "id: ai_agents.Triage Agent" in ref
        assert "input: ${data['alert_summary']}" in ref
        assert "version_constraint: ~1" in ref
        assert "version_constraint: ~0" not in ref
        assert "(2018) Action was not found" in ref
        assert "text_data: ${data['run_triage_agent.response']}" in ref
        assert "is not exposed to workflows; set exposure.workflows.system_action to true" in ref
        assert "could not be found" in ref
        assert "invoke_published_agent_external_v1" in ref
        assert "Don't substitute `Charlotte AI - LLM Completion`" in ref
        workflows = _read_skill("skills/workflows-development/SKILL.md")
        assert "id: ai_agents.<agent name>" in workflows
        assert "`version_constraint: ~1`" in workflows
        assert "${data['action_key.response']}" in workflows
        assert "`ai-agents-development` skill's `references/workflow-invocation.md`" in workflows

    def test_json_with_schema_agent_exposes_schema_fields(self):
        """A json_with_schema agent's workflow action has no `response` output.

        Without this, workflows read `.response` from a structured-output agent, which deploys
        and then fails the app install with no detail.
        """
        ref = _read_skill("skills/ai-agents-development/references/workflow-invocation.md")
        assert "A `json_with_schema` agent has no `response` output." in ref
        assert "${data['<action key>.category']}" in ref
        assert "**Install failed**" in ref
        assert "**Settings update failed**" in ref
        assert "**Workflow data** panel" in ref
        workflows = _read_skill("skills/workflows-development/SKILL.md")
        assert "${data['action_key.<schema field>']}" in workflows

    def test_tools_need_the_action_prefix(self):
        """App collection tools deploy only as action:<alias>; unprefixed, deploy returns a bare 500."""
        content = _read_skill(self.SKILL)
        assert "Manifest tools don't deploy yet" not in content
        assert "- action:collections.triage_notes.CreateObject" in content
        assert "Any other form fails the whole deploy, usually with a bare `500`" in content
        ref = _read_skill("skills/ai-agents-development/references/manifest-schema.md")
        assert "### Tool reference format" in ref
        assert "500 Internal Server Error" in ref
        assert "ARTIFACT_DISTRIBUTION_FAILED" in ref
        assert "failed to validate tool used" in ref
        assert "category:'integrations'" in ref, "must say how to look up an API-integration tool ID"
        for skill in ("skills/collections-development/SKILL.md",
                      "skills/ai-agents-development/references/manifest-schema.md"):
            assert "            - collections." not in _read_skill(skill), \
                f"{skill} shows an unprefixed collection tool, which fails deploy"

    def test_api_integration_tools_use_the_platform_tool_id(self):
        """Only the platform tool ID deploys, and it exists only after a first deploy."""
        api = _read_skill("skills/api-integrations/SKILL.md")
        assert "action:mcp/gce/integration:<integration id>~<hash>" in api
        assert "deploy first, look the ID up" in api
        assert "            - api_integrations." not in api

    def test_no_invented_tuning_knobs(self):
        """No temperature, chunk size, similarity, or top_k keys exist to set."""
        content = _read_skill(self.SKILL)
        assert "No other tuning knobs exist" in content
        for knob in ("temperature", "chunk size", "similarity", "`top_k`"):
            assert knob in content, f"must name the nonexistent {knob} knob"

    def test_kb_reference_covers_svg_drop(self):
        """.svg KB files pass validation then vanish from the deploy bundle."""
        content = _read_skill(self.KB)
        assert "**Any path containing `svg` is ignored.**" in content
        assert "silently dropped from the deployed bundle" in content
        assert "**25 MB total package cap.**" in content

    def test_schema_reference_has_no_version_gate_claim(self):
        """Must state there is no manifest_version gate for ai artifacts."""
        content = _read_skill(self.SCHEMA)
        assert "2023-05-09" in content
        assert "no `manifest_version` gate" in content

    def test_agentworks_agent_published_before_deploy(self):
        """A workflow that references an unpublished AgentWorks agent fails with 2015."""
        content = _read_skill(self.SKILL)
        assert "must be published before a workflow that references it deploys" in content
        assert "(2015) action with <uuid>_<cid> does not exist" in content
        assert "isn't published yet" in _read_skill(
            "skills/ai-agents-development/references/workflow-invocation.md")

    def test_alias_binds_only_to_manifest_agents(self):
        content = _read_skill(self.SKILL)
        assert "`ai_agents.<name>` binds only to an agent in this app's `ai.agents` block" in content
        assert "<name>_<cid>" not in content, "agent action IDs are <uuid>_<cid>"

    def test_reasoning_effort_is_not_a_manifest_key(self):
        """Reasoning Effort is an AgentWorks Model settings field, not a manifest.yml key."""
        for path in (self.SKILL, "CHANGELOG.md"):
            assert "reasoning_effort" not in _read_skill(path), path
        content = _read_skill(self.SKILL)
        assert "**Model settings**" in content
        assert "no preamble" in content


class TestJsonOutputPreamble:
    """A preamble before JSON isn't a long-reply problem, so parsed agents should use text output."""

    SCHEMA = "skills/ai-agents-development/references/manifest-schema.md"

    def _section(self):
        content = _read_skill(self.SCHEMA)
        start = content.index("### Output format json")
        end = content.index("\n### ", start + 1)
        return content[start:end]

    def test_says_a_preamble_happens_on_short_replies(self):
        assert re.search(r"reply size isn't the cause", self._section())

    def test_recommends_text_output_whenever_code_parses(self):
        assert re.search(r"whenever code parses the reply, use `output_format: text`", self._section())

    def test_points_to_the_discarded_reply_in_the_trace(self):
        section = self._section()
        assert "`aw_agent.output`" in section
        assert "`aw_agent_response` span" in section

    def test_skill_links_resolve_to_the_section(self):
        skill = _read_skill("skills/ai-agents-development/SKILL.md")
        links = re.findall(r"manifest-schema\.md#(output-format-json[\w-]*)", skill)
        heading = re.search(r"^### (Output format json.*)$", _read_skill(self.SCHEMA), re.M).group(1)
        anchor = re.sub(r"[^\w\s-]", "", heading.lower()).replace(" ", "-")
        assert links and set(links) == {anchor}


# ── Agent tool exposure is documented on both sides ──────────────────────────


class TestAgentToolExposure:
    """Exposure and the tools entry are both required; neither alone errors.

    The two halves live in different skills, so a reader who loads only one
    must still learn that the other half exists.
    """

    COLLECTIONS = "skills/collections-development/SKILL.md"
    API = "skills/api-integrations/SKILL.md"
    AI = "skills/ai-agents-development/SKILL.md"

    def test_collections_documents_the_flag_and_block(self):
        content = _read_skill(self.COLLECTIONS)
        assert "--agent-tools-expose" in content
        assert "agent_tools_integration" in content

    def test_api_integrations_documents_nested_agent_tools(self):
        """expose_to_agent must be nested under agent_tools, like the workflow key."""
        content = _read_skill(self.API)
        assert re.search(r"^( +)agent_tools:\n(?:\1 +.*\n)*?\1 +expose_to_agent: true", content, re.M), \
            "expose_to_agent must appear nested under agent_tools in the example"
        assert "`expose_to_agent` must be nested under `agent_tools`" in content

    def test_api_tools_ref_is_not_a_name_based_alias(self):
        """A name-based API-integration tools entry fails deploy, so the skill warns against one."""
        content = _read_skill(self.API)
        assert "fails the whole app's deploy with a bare `500`" in content

    def test_both_halves_required_is_stated_in_all_three(self):
        """Every skill that mentions exposure must warn it is only half."""
        for skill in (self.COLLECTIONS, self.API, self.AI):
            content = _read_skill(skill)
            assert "silently cannot" in content, \
                f"{skill} must warn that exposure alone is insufficient"


# ── Cross-skill consistency ─────────────────────────────────────────────────


class TestCrossSkillConsistency:
    """Guard against the two skills giving opposite advice for one task.

    Both load together for workflow+function apps, so a contradiction between
    them is reachable. A missing workflow_integration is fixed by adding the
    block to the manifest and redeploying, not by recreating the function.
    """

    FUNCTIONS = "skills/functions-development/SKILL.md"
    WORKFLOWS = "skills/workflows-development/SKILL.md"

    def test_manifest_edit_adds_workflow_integration(self):
        """A hand-added workflow_integration block binds on the next deploy.

        Checked on a throwaway app (CLI 2.1.2, US-2): a block added by hand to a
        function that was first deployed without one deployed, and a workflow
        calling it resolved. Neither skill may tell agents to recreate the function.
        """
        workflows = _read_skill(self.WORKFLOWS)
        assert "add the block to the handler in `manifest.yml`" in workflows
        for skill in (self.FUNCTIONS, self.WORKFLOWS):
            assert "If a function was created without it, recreate it" not in _read_skill(skill), skill

    def test_both_skills_point_at_creation_time_binding(self):
        """Both must name the CLI flags as the binding mechanism."""
        for skill in (self.FUNCTIONS, self.WORKFLOWS):
            content = _read_skill(skill)
            assert "--input-schema" in content and "--wf-expose" in content, \
                f"{skill} should reference both creation-time flags"


# ── FalconPy Alerts.get_alerts_v2 keyword ───────────────────────────────────


class TestGetAlertsV2Keyword:
    """get_alerts_v2 builds its body from composite_ids only.

    FalconPy rejects ids= for this method with a 400 before sending the
    request, so every example must pass composite_ids. Mocked tests hide the
    difference unless they assert the call's arguments.
    """

    def test_no_example_passes_ids(self):
        offenders = []
        for dirpath, _, files in os.walk(os.path.join(_ROOT, "skills")):
            for name in files:
                if not name.endswith(".md"):
                    continue
                path = os.path.join(dirpath, name)
                with open(path) as f:
                    for lineno, line in enumerate(f, 1):
                        if "get_alerts_v2(ids=" in line:
                            offenders.append(f"{os.path.relpath(path, _ROOT)}:{lineno}")
        assert not offenders, f"get_alerts_v2 must use composite_ids=: {offenders}"

    def test_mock_example_asserts_composite_ids(self):
        content = _read_skill("skills/functions-falcon-api/SKILL.md")
        assert "get_alerts_v2.assert_called_once_with(composite_ids=" in content


# ── Skill links stay inside the skill package ───────────────────────────────


class TestSkillLinksStayInPackage:
    """Every link in a skill's markdown must resolve inside its own skill directory.

    Assistants other than Claude Code install each skill as its own package,
    and awesome-copilot's valid-refs check rejects links that leave the skill
    directory (outside-skill-dir). That covers references/ as well as SKILL.md,
    since both ship in the package. Name a sibling skill in prose instead.
    """

    _LINK = re.compile(r"\]\(([^)\s]+)\)")

    @classmethod
    def _links(cls, skills_dir=os.path.join(_ROOT, "skills")):
        """(skill dir, markdown file, line number, target) for every relative link in a skill."""
        for skill in sorted(os.listdir(skills_dir)):
            skill_dir = os.path.join(skills_dir, skill)
            if not os.path.isfile(os.path.join(skill_dir, "SKILL.md")):
                continue
            for root, dirs, files in os.walk(skill_dir):
                dirs[:] = sorted(d for d in dirs if d not in ("node_modules", "__pycache__"))
                for name in sorted(files):
                    if not name.endswith(".md"):
                        continue
                    path = os.path.join(root, name)
                    with open(path) as f:
                        for lineno, line in enumerate(f, 1):
                            for target in cls._LINK.findall(line):
                                if not re.match(r"[a-z]+:", target):
                                    yield skill_dir, path, lineno, target

    @staticmethod
    def _where(path, lineno, target):
        return f"{os.path.relpath(path, _ROOT)}:{lineno} -> {target}"

    @classmethod
    def _outside(cls, skills_dir=os.path.join(_ROOT, "skills")):
        offenders = []
        for skill_dir, path, lineno, target in cls._links(skills_dir):
            file_part = target.split("#")[0].split("?")[0]
            if not file_part:
                continue
            resolved = os.path.normpath(os.path.join(os.path.dirname(path), file_part))
            if os.path.commonpath([resolved, skill_dir]) != skill_dir:
                offenders.append(f"{os.path.relpath(path, skills_dir)}:{lineno} -> {target}")
        return offenders

    def test_no_links_outside_skill_dir(self):
        offenders = self._outside()
        assert not offenders, f"links leave the skill directory: {offenders}"

    def test_reference_backlink_passes_and_sibling_link_fails(self, tmp_path):
        """A references/ page may link ../SKILL.md, but not a sibling skill."""
        for name in ("alpha", "beta"):
            (tmp_path / name / "references").mkdir(parents=True)
            (tmp_path / name / "SKILL.md").write_text(f"# {name}\n")
        (tmp_path / "alpha" / "references" / "page.md").write_text(
            "See [SKILL.md](../SKILL.md).\nSee [beta](../../beta/SKILL.md).\n"
        )
        assert self._outside(str(tmp_path)) == [
            os.path.join("alpha", "references", "page.md") + ":2 -> ../../beta/SKILL.md"
        ]

    def test_link_targets_exist(self):
        offenders = []
        for _skill_dir, path, lineno, target in self._links():
            file_part = target.split("#")[0].split("?")[0]
            if file_part and not os.path.exists(os.path.join(os.path.dirname(path), file_part)):
                offenders.append(self._where(path, lineno, target))
        assert not offenders, f"links point at missing files: {offenders}"

    @staticmethod
    def _headings(path):
        """(line number, GitHub-style slug) for each heading outside code fences.

        A fence indented in a list item still counts as a fence.
        """
        in_fence = False
        with open(path) as f:
            for lineno, line in enumerate(f, 1):
                if line.lstrip().startswith("```"):
                    in_fence = not in_fence
                    continue
                m = None if in_fence else re.match(r"#{1,6}\s+(.*?)\s*$", line)
                if m:
                    yield lineno, re.sub(r"[^\w\- ]", "", m.group(1).lower()).replace(" ", "-")

    @classmethod
    def _anchors(cls, path):
        return {slug for _, slug in cls._headings(path)}

    @classmethod
    def _broken_anchors(cls, skills_dir=os.path.join(_ROOT, "skills")):
        offenders = []
        for _skill_dir, path, lineno, target in cls._links(skills_dir):
            if "#" not in target:
                continue
            file_part, anchor = target.split("#", 1)
            resolved = os.path.join(os.path.dirname(path), file_part) if file_part else path
            if os.path.isfile(resolved) and anchor not in cls._anchors(resolved):
                offenders.append(f"{os.path.relpath(path, skills_dir)}:{lineno} -> {target}")
        return offenders

    @classmethod
    def _repeated_headings(cls, skills_dir=os.path.join(_ROOT, "skills")):
        """Headings whose slug repeats in the same file.

        GitHub reaches a repeat only as #slug-1, which shifts when a section is
        added above it, so each heading in a file must be unique.
        """
        offenders = []
        for root, dirs, files in os.walk(skills_dir):
            dirs[:] = sorted(d for d in dirs if d not in ("node_modules", "__pycache__"))
            for name in sorted(files):
                if not name.endswith(".md"):
                    continue
                path = os.path.join(root, name)
                first = {}
                for lineno, slug in cls._headings(path):
                    if slug in first:
                        offenders.append(
                            f"{os.path.relpath(path, skills_dir)}:{lineno} repeats #{slug} (line {first[slug]})"
                        )
                    else:
                        first[slug] = lineno
        return offenders

    def test_link_anchors_exist(self):
        offenders = self._broken_anchors()
        assert not offenders, f"links point at missing headings: {offenders}"

    def test_no_repeated_headings(self):
        offenders = self._repeated_headings()
        assert not offenders, f"rename repeated headings to say which section they belong to: {offenders}"

    def test_anchor_check_reads_headings_not_code(self, tmp_path):
        """Punctuation is dropped, a fenced # line isn't a heading, and a repeat is flagged."""
        skill = tmp_path / "alpha"
        (skill / "references").mkdir(parents=True)
        (skill / "SKILL.md").write_text(
            "# Alpha\n\n## Keeping the secret: in 1Password\n\n## Notes\n\n## Notes\n\n"
            "- A list item with a fence:\n\n  ```bash\n  # not-a-heading\n  ```\n\n"
            "- A fence opened inside a list item:\n\n  ```bash\n# also-not-a-heading\n  ```\n\n"
            "[a](#keeping-the-secret-in-1password) [b](#notes) [d](#not-a-heading)"
            " [e](#also-not-a-heading)\n"
        )
        (skill / "references" / "page.md").write_text(
            "[back](../SKILL.md#notes) [gone](../SKILL.md#missing)\n"
        )
        assert self._broken_anchors(str(tmp_path)) == [
            "alpha/SKILL.md:21 -> #not-a-heading",
            "alpha/SKILL.md:21 -> #also-not-a-heading",
            "alpha/references/page.md:1 -> ../SKILL.md#missing",
        ]
        assert self._repeated_headings(str(tmp_path)) == ["alpha/SKILL.md:7 repeats #notes (line 5)"]


# ── Lessons from a live Next-Gen SIEM app ───────────────────────────────────


class TestFunctionExecutionReference:
    """Behavior of `foundry functions exec`, `test`, and `logs`, checked against CLI 2.1.3 and live runs."""

    REF = "skills/functions-development/references/execution-and-testing.md"

    def _ref(self):
        return _read_skill(self.REF)

    def test_header_case_distinguishes_cli_from_handler(self):
        content = self._ref()
        assert "the CLI sends header names as you type them" in content
        assert re.search(r"Python and Go FDKs canonicalize them before the handler runs", content)

    def test_ignored_list_does_not_silence_the_deploy_warning(self):
        assert re.search(r"to `ignored:` doesn't help, because this comparison doesn't apply that list", self._ref())

    def test_new_scope_uses_accept_update_not_reinstall(self):
        content = self._ref()
        assert re.search(r"new `auth\.scopes` entry.*Major release.*\*\*Accept update\*\*", content)
        assert "Don't uninstall and reinstall" in content
        assert "release and install again" not in content

    def test_ignoring_a_shipped_request_file_does_not_delete_it(self):
        content = self._ref()
        assert "- request\\.json`) before the first deploy" in content
        assert re.search(r"Ignoring a file that already shipped doesn't remove it", content)
        assert re.search(r"rotate them, move the file out of the app directory", content)

    def test_recent_execution_logs_are_retried_with_refresh(self):
        """A plain retry repeated the stored "No log entries found" for minutes after --refresh returned the logs."""
        content = self._ref()
        assert "Pass `--refresh` while you're waiting for an active or recent execution's logs" in content
        assert "keep retrying with `--refresh` for up to 10 minutes" in content
        assert "45 minutes" not in content

    def test_past_execution_logs_skip_refresh(self):
        """Without --refresh the server returns the stored result, the cheap way to reread a checked execution."""
        content = self._ref()
        assert "Pass `--refresh` on every call" not in content
        assert "For a past execution you've already checked, leave `--refresh` off" in content
        assert "# Logs for a past execution already checked: leave --refresh off" in content

    def test_partial_log_results_are_retried_with_refresh(self):
        """One --refresh call returned one of two log lines; the other arrived on a later call."""
        for path in (self.REF, "skills/debugging-workflows/references/function-runtime-debugging.md"):
            content = _read_skill(path)
            assert re.search(r"missing.{0,80}run it again with `--refresh`", content), path

    def test_offered_log_fetch_after_an_error_uses_refresh(self):
        """The fetch after a handler error targets a recent execution, so it must ask the server to look again."""
        content = self._ref()
        assert "Only run `foundry functions logs <exec_id> --refresh` after the user says yes" in content

    def test_stale_empty_result_duration_matches_across_references(self):
        """Both references describe the same 24-minute run, so they must give the same bound."""
        debug = _read_skill("skills/debugging-workflows/references/function-runtime-debugging.md")
        assert "more than twenty minutes after the logs were available" in self._ref()
        assert "more than twenty minutes after the logs were available" in debug
        assert "more than ten minutes after the logs" not in debug

    def test_logs_are_ordered_by_timestamp_not_reversed(self):
        content = self._ref()
        assert re.search(r"the CLI doesn't sort them", content)
        assert "Order them by timestamp" not in content
        assert "order them by the `time` field inside each record" in content
        assert "reverse them" not in content

    def test_logs_order_is_not_claimed_to_be_newest_first(self):
        """Two records from one second printed oldest first on one run and newest first on another."""
        content = self._ref()
        assert "observed newest first" not in content
        assert "printed in either order" in content
        assert "one-second resolution" in content

    def test_exec_id_is_printed_only_for_assertion_failures(self):
        content = self._ref()
        assert re.search(r"fails an assertion.*when it has one, the `exec_id`", content)
        assert re.search(r"fails before an assertion.*without an `exec_id`", content)

    def test_no_prompt_exec_names_the_handler_error(self):
        """CLI 2.1.3 exec.go: with no prompter, a missing --handler is an error, not an auto-pick."""
        assert "`--handler is required when running non-interactively`" in self._ref()

    def test_interactive_exec_picks_a_single_handler(self):
        """Interactively, exec uses the only handler and says which; agents still pass it."""
        content = self._ref()
        assert "`Using handler: <name>`" in content
        assert "a human running a single-handler function can leave `--handler` off" in content

    def test_exec_never_falls_back_to_the_first_function(self):
        """resolveFunction errors (or prompts) on several functions; it never takes the first one."""
        content = self._ref()
        assert "`multiple functions found; specify one with --function: <names>`" in content
        assert not re.search(r"uses the \*?first\*? function", content)

    def test_test_without_function_runs_every_function(self):
        """collectTestEntries runs every function's tests.yml when --function is omitted."""
        assert "without it, `test` runs the `tests.yml` of each function in the manifest" in self._ref()

    def test_exec_list_example_says_when_it_fails(self):
        """exec list shares resolveFunction with exec, so it fails the same way with several functions."""
        assert re.search(
            r'with several functions and --no-prompt this fails with "multiple functions found"\)\n'
            r"foundry functions exec list --no-prompt",
            self._ref(),
        )

    def test_skill_exec_example_keeps_handler_with_no_prompt(self):
        skill = _read_skill("skills/functions-development/SKILL.md")
        assert "foundry functions exec --handler <handler> '<json>' --no-prompt" in skill


class TestFunctionErrorText:
    """Handlers must pass the Falcon API's error back, not a generic message.

    The rule lived only in the code review checklist, and a generated
    host-lookup handler logged the API error but returned "failed to query
    devices". The SKILL.md body is what an agent reads while writing a handler.
    """

    SKILL = "skills/functions-development/SKILL.md"

    def test_skill_body_says_to_return_the_platform_error(self):
        content = _read_skill(self.SKILL)
        assert "When a Falcon API call fails, return its status and `errors[].message`" in content

    def test_skill_body_says_to_ignore_pycache(self):
        """A local handler run leaves .pyc files that the deploy otherwise packages."""
        content = _read_skill(self.SKILL)
        assert "`(^|/)__pycache__(/|$)`" in content


class TestLiveAppLessons:
    """Verify facts from a live app build that the CLI and API don't explain.

    Each one cost a misdiagnosis: a knowledge base edit that fails the deploy,
    a scope name the CLI rejects, a 404 read as a permission problem, and a
    dashboard API that takes its name from the template, not the parameter.
    """

    KB = "skills/ai-agents-development/references/knowledge-bases.md"
    AGENTS_SKILL = "skills/ai-agents-development/SKILL.md"
    AGENT_REPLY = "skills/ai-agents-development/references/workflow-invocation.md"
    SECURITY = "skills/security-patterns/SKILL.md"
    DEBUG = "skills/debugging-workflows/SKILL.md"
    NGSIEM = "skills/functions-falcon-api/references/ngsiem-content-apis.md"
    FALCON_API = "skills/functions-falcon-api/SKILL.md"
    COLLECTIONS = "skills/collections-development/SKILL.md"
    WORKFLOW = "skills/development-workflow/SKILL.md"

    def test_deployed_kb_files_are_write_once(self):
        content = _read_skill(self.KB)
        assert "write-once" in content
        assert "Dependent artifact failed" in content
        assert "Delete the entry's `id` key" in content
        assert "sanitized new name" in content
        assert "**Reserved Names and Re-Provisioning**" in content, \
            "the KB recipe is an instance of the reserved-name rule"
        assert "To change a KB's files, delete and re-create it" not in content, \
            "deleting and re-creating doesn't change a deployed KB's files"
        assert "To refresh it you must re-download and overwrite" not in content
        row = next(line for line in _read_skill(self.AGENTS_SKILL).splitlines()
                   if line.startswith("| `file <name> already exists`"))
        assert "409" in row and "knowledge-bases.md" in row, \
            "the deploy 409 shares this text and needs the deployed-KB recovery"

    def test_agent_reply_checked_before_api_calls(self):
        content = _read_skill(self.AGENT_REPLY)
        assert "Acting on an Agent's Reply" in content
        assert "Only the code check stops them" in content

    def test_scopes_add_flag_and_rejected_names(self):
        content = _read_skill(self.SECURITY)
        assert "--scopes" in content
        assert '--scope "devices:read"' not in content, "CLI 2.1.2 has no --scope flag"
        assert 'analyst access" --no-prompt' in content, "roles create needs --no-prompt too"
        assert "major version" in content
        assert "rejects allowlisted scopes such as `cases:read` and `humio-auth-proxy:read`" in content, \
            "users on 2.1.2 still need to know why scopes add fails"
        assert "deploy accept it" not in content, \
            "validate rejects hand-added scopes that aren't on the allowlist"

    def test_unlisted_scope_error_and_allowlist_linked(self):
        content = _read_skill(self.SECURITY)
        assert "scopes are not allowed in foundry app" in content
        assert "references/scope-allowlist.md" in content

    def test_handler_role_gates_enforced_at_the_gateway(self):
        content = _read_skill(self.SECURITY)
        assert "functions[].handlers[].permissions" in content
        assert "not authorized to run the capability" in content, \
            "the gateway's 403 is what a page has to catch"
        assert "/faas-gateway/entities/execution/v1" in content, \
            "a direct gateway call is blocked too, not only the page's call"
        assert "hides **Open app**" in content
        examples = _read_skill("skills/security-patterns/references/security-examples.md")
        assert "has no roles field" not in examples, \
            "the gateway enforces handler roles, so this isn't why function code skips role checks"

    def test_workflows_bypass_handler_gates(self):
        content = _read_skill(self.SECURITY)
        assert "Workflows get past handler gates" in content
        assert "don't expose its handler as a workflow action" in content

    def test_handler_reads_grants_and_handles_workflow_calls(self):
        content = _read_skill(self.SECURITY)
        assert 'request.context["foundry"]["permissions"]' in content
        assert "treat a missing key as no grant" in content, \
            "workflow calls carry no foundry key, so a KeyError or a default of true would be wrong"
        examples = _read_skill("skills/security-patterns/references/security-examples.md")
        assert 'request.context.get("foundry", {}).get("permissions", {})' in examples

    def test_collection_gate_blocks_page_access(self):
        assert "user not authorized to access the requested capability" in _read_skill(self.SECURITY)

    def test_manifest_hand_edit_exceptions_agree(self):
        """One list decides which manifest fields may be hand-edited; the other files point to it."""
        workflow = _read_skill(self.WORKFLOW)
        rule = "the CLI owns `id`, `app_id`, `path`, `entrypoint`, and request/response schemas"
        assert rule in workflow
        assert "only when no CLI command sets it or the CLI rejects a valid value" in workflow
        assert "This is the one list." in workflow
        for case in ("agent `model` and `tools`", "agent `exposure` after create", "no `agents edit`",
                     "a handler appended to `handlers:`", "allowlisted `auth.scopes` names on a CLI older than 2.1.3",
                     "removing declined or invalid scopes", "renaming a deployed KB", "RBAC `permissions:` keys"):
            assert case in workflow, f"the one list is missing: {case}"
        with open(os.path.join(_ROOT, "AGENTS.md"), encoding="utf-8") as f:
            agents_md = f.read()
        assert "one list of manifest hand-edits" in agents_md and "`development-workflow`" in agents_md
        for stale in ("rename a deployed knowledge base", "to remove declined or invalid scopes"):
            assert stale not in agents_md, f"AGENTS.md repeats the list: {stale}"
        for path in ("skills/ai-agents-development/SKILL.md", "skills/functions-development/SKILL.md",
                     "skills/workflows-development/SKILL.md"):
            assert "`development-workflow`'s hand-edit rule" in _read_skill(path), path
        assert "The complete list of allowed hand-edits" not in _read_skill("skills/ai-agents-development/SKILL.md")

    def test_identity_and_status_codes(self):
        content = _read_skill(self.DEBUG)
        assert "Which Identity Makes the Call" in content
        assert "for every input" in content
        assert "not a permission problem" in content
        assert "starting an `exec` or `test` run" in content, \
            "a function's FalconPy calls under exec use the installed app's scopes"
        assert "`401 Unauthorized` from FalconPy | Missing OAuth scope" not in content

    def test_no_changes_detected_and_exec_version_pin(self):
        content = _read_skill(self.DEBUG)
        assert "no changes detected" in content
        assert "no app artifacts found of type FAAS_FUNCTION" in content
        assert "--version" in content

    def test_ngsiem_content_api_gotchas(self):
        content = _read_skill(self.NGSIEM)
        assert "Search domain names differ by API" in content
        assert "KeyError: 'name'" in content, "FalconPy 1.6.6 needs name even though the API ignores it"
        assert "queryjobs (`start_search`) is the exception" in content
        assert "such as `falcon`, answers `403`" not in content, \
            "queryjobs answers 404 for falcon, which isn't a view; fusion is the 403 case"
        assert "missing search_domain query param" in content
        assert "maximum supported number of assets already exist in this search domain" in content
        assert "bulk_create_saved_queries_from_template" in content
        assert "ngsiem-persisted-aggregations:read" in content
        assert "ngsiem-lookup-files:write" in content
        assert "ngsiem-*" not in _read_skill(self.FALCON_API), \
            "not a real scope name, and agents copy the scope column"

    def test_collection_writers_merge_or_single_writer(self):
        content = _read_skill(self.COLLECTIONS)
        assert "compare-and-set" in content
        assert "can't give you mutual exclusion" in content
        assert "expired lock as free" not in content, "a lock written with PutObject is its own race"
        assert "reverse-time prefix" not in content, "time-based keys break upsert by natural ID"


class TestPivotAutocomplete:
    """A copied x-cs-pivot ID is rewritten at install, so agents shouldn't "fix" it."""

    REF = "skills/api-integrations/references/spec-adaptation-examples.md"

    def test_pivot_id_and_autocomplete_requirement(self):
        content = _read_skill(self.REF)
        assert "x-cs-pivot" in content
        assert "install rewrites the ID" in content
        assert "not configured for autocomplete" in content


# ── Upgrading template-installed apps (app-upgrades) ────────────────────────


class TestAppUpgrades:
    """Verify the app-upgrades skill documents the in-place upgrade procedure."""

    SKILL = "skills/app-upgrades/SKILL.md"

    def test_syncs_into_scratch_not_working_copy(self):
        content = _read_skill(self.SKILL)
        assert "foundry apps sync --app-id" in content
        assert "-d . " not in content

    def test_every_cli_command_has_no_prompt(self):
        """--no-prompt is required only on sync/validate/deploy/release/delete.

        `foundry apps list` and `list-deployments` have no --no-prompt flag on
        CLI 2.1.2, so checking every `foundry apps` line would fail against
        this skill's own text.
        """
        for line in _read_skill(self.SKILL).splitlines():
            words = line.strip().split()
            if words[:2] == ["foundry", "apps"] and words[2] in (
                "sync", "validate", "deploy", "release", "delete",
            ):
                assert "--no-prompt" in line, line

    def test_deploy_has_change_type_and_log(self):
        deploys = [l for l in _read_skill(self.SKILL).splitlines()
                   if "foundry apps deploy" in l and l.strip().startswith("foundry")]
        assert deploys and all("--change-type" in l and "--change-log" in l for l in deploys)

    def test_confirmation_on_exit_code_2(self):
        content = _read_skill(self.SKILL)
        assert "exit code 2" in content.lower() or "exits 2" in content

    def test_never_strip_ids_to_recover(self):
        assert "creates a second app" in _read_skill(self.SKILL)

    def test_falcon_prefix(self):
        assert "Falcon Foundry" in _read_skill(self.SKILL)


class TestLiveAppLessonsRound2:
    """More facts from live app builds that cost a wrong release or a redesign.

    An unbuilt UI that ships the previous bundle, agent replies thrown away by
    output_format json, agents users can't edit, a workflow flag that was only
    a function input, threads with no token, and integrations with no role check.
    """

    WORKFLOW = "skills/development-workflow/SKILL.md"
    DEPLOY_PATTERNS = "skills/development-workflow/references/advanced-patterns.md"
    AGENT_MANIFEST = "skills/ai-agents-development/references/manifest-schema.md"
    AUTH_EXAMPLES = "skills/api-integrations/references/auth-examples.md"
    AGENTS_SKILL = "skills/ai-agents-development/SKILL.md"
    INVOCATION = "skills/ai-agents-development/references/workflow-invocation.md"
    WF_SKILL = "skills/workflows-development/SKILL.md"
    WF_PATTERNS = "skills/workflows-development/references/advanced-patterns.md"
    WF_EXAMPLES = "skills/workflows-development/references/workflow-examples.md"
    FALCON_API = "skills/functions-falcon-api/SKILL.md"
    FALCON_API_PATTERNS = "skills/functions-falcon-api/references/advanced-patterns.md"
    SECURITY = "skills/security-patterns/SKILL.md"
    INTEGRATIONS = "skills/api-integrations/SKILL.md"

    def test_deploy_does_not_build_ui_and_release_numbering(self):
        content = _read_skill(self.WORKFLOW)
        assert "Deploy never builds a UI" in content
        assert "foundry apps deploy --diff-only --no-prompt" in content
        patterns = _read_skill(self.DEPLOY_PATTERNS)
        assert "ships the previous bundle with no error" in patterns
        assert "a release continues from the last release" in patterns

    def test_json_output_discards_invalid_replies(self):
        assert "drops replies that aren't valid JSON" in _read_skill(self.AGENTS_SKILL)
        content = _read_skill(self.AGENT_MANIFEST)
        assert "output_format_error" in content
        assert "use `output_format: text`, ask for JSON in the system prompt" in content

    def test_app_created_agents_are_app_owned(self):
        assert "agents the app creates are app-owned" in _read_skill(self.AGENTS_SKILL)
        content = _read_skill(self.AGENT_MANIFEST)
        assert "### Who owns an agent" in content
        assert "customer-supplied API client through an API integration" in content

    def test_invocation_default_duration_matches_cli(self):
        content = _read_skill(self.INVOCATION)
        assert "the default is 30 and the maximum 900" in content, "foundry functions create --help: default 30"
        assert "gateway `500`" in content

    def test_continue_on_error_replaces_fail_fast_enabled(self):
        for path in (self.WF_SKILL, self.WF_PATTERNS, self.WF_EXAMPLES):
            content = _read_skill(path)
            assert "fail_fast_enabled: false" not in content, \
                f"{path}: fail_fast_enabled is a function input, not a workflow flag"
        patterns = _read_skill(self.WF_PATTERNS)
        assert "continue_on_error: true" in patterns
        assert "ErrorCode`, `ErrorType`, `HandledBy`, `Message`, and `SourceNodeID`" in patterns
        assert "validate_only` import both accept unknown action keys and broken CEL" in patterns
        assert "continue_on_error: true" in _read_skill(self.WF_SKILL)

    def test_threads_shared_cid_and_workflows_api(self):
        patterns = _read_skill(self.FALCON_API_PATTERNS)
        assert "contextvars.copy_context().run" in patterns
        assert "## Listing on a Shared CID" in patterns
        assert "never use a first call's total as the loop bound" in patterns
        assert "unsupported workflow artifact operation" in patterns
        assert "worker threads" in _read_skill(self.FALCON_API)

    def test_integration_role_gap_and_install_form(self):
        assert "An API integration has no role check, so gate the page that calls it" in _read_skill(self.SECURITY)
        content = _read_skill(self.INTEGRATIONS)
        assert "Put setup steps in `info.description`" in content
        assert "stray `[object Object]` entry" in _read_skill(self.AUTH_EXAMPLES)


class TestUiPlatformFacts:
    """Facts checked in a deployed Foundry page (falcon-shoelace 0.4.0, US-2, 2026-10-23).

    The default CSP allows the jsdelivr CDN and data: URLs, local SVG icons can't
    ship, falcon-shoelace has no tag or badge styles and one stylesheet, and the
    console theme arrives as theme-light/theme-dark on <html>.
    """

    UI = "skills/ui-development"

    def _all(self):
        root = os.path.join(_ROOT, self.UI)
        out = {}
        for dirpath, _, files in os.walk(root):
            for name in files:
                if name.endswith(".md"):
                    rel = os.path.relpath(os.path.join(dirpath, name), _ROOT)
                    out[rel] = _read_skill(rel)
        return out

    def test_no_badge_or_tag_in_examples(self):
        for path, content in self._all().items():
            for bad in ("<sl-badge", "<SlBadge", "<sl-tag", "<SlTag"):
                assert bad not in content, f"{path}: falcon-shoelace doesn't style {bad}"

    def test_falcon_shoelace_has_no_themes_folder(self):
        for path, content in self._all().items():
            assert "falcon-shoelace/dist/themes/" not in content, f"{path}: only dist/style.css exists"

    def test_theme_comes_from_console_not_os(self):
        theming = _read_skill(f"{self.UI}/references/falcon-theming.md")
        assert "classList.toggle('sl-theme-dark'" not in theming
        assert "never reads `sl-theme-*` classes" in theming

    def test_icon_csp_facts(self):
        theming = _read_skill(f"{self.UI}/references/falcon-theming.md")
        assert "already allows `https://cdn.jsdelivr.net` and `data:`" in theming
        assert "Don't serve icons from the app's own package" in theming
        assert "copy icon assets to your `dist/`" not in _read_skill(f"{self.UI}/SKILL.md")

    def test_shoelace_quirks(self):
        ref = _read_skill(f"{self.UI}/references/shoelace-reference.md")
        assert "Option values cannot include a space" in ref
        assert "two tab stops" in ref
        assert "`sl-radio[checked]` selector matches nothing" in ref
        assert "if (e.target === e.currentTarget) setOpen(false)" in ref
        assert "Without these overrides, dialogs appear with a white background" not in ref


class TestScopeTableCasesAndRtr:
    """Cases and RTR scopes, from the API swagger and the RTR role table.

    An eval app called get_cases with only alerts:read, and a judge claimed
    runscript needs the admin API, which Active Responder covers.
    """

    SKILL = "skills/functions-falcon-api/SKILL.md"

    def test_cases_and_rtr_rows(self):
        content = _read_skill(self.SKILL)
        assert "| `CaseManagement` |" in content
        assert "`cases:read` / `cases:write`" in content
        assert "`batch_active_responder_command` (incl. `runscript`)" in content
        assert "`real-time-response-admin:write`" in content


class TestFunctionIntegrationResponseShape:
    """Evals read a function's integration reply from foundry-js's resources wrapper and failed every call.

    The SKILL.md example agents copy is foundry-js, so the function shape must sit next to it.
    """

    API = "skills/api-integrations/SKILL.md"

    def _calling_section(self):
        section = re.search(r"^## Calling API Integrations\n(.*?)(?=^## )", _read_skill(self.API), re.M | re.S)
        assert section, f"{self.API}: missing ## Calling API Integrations"
        return section[1]

    def test_python_example_reads_the_vendor_body_directly(self):
        python = re.findall(r"```python\n(.*?)```", self._calling_section(), re.S)
        assert any('execute_command_proxy' in block and 'response["body"]' in block for block in python), \
            "the calling section needs a Python example that reads response[\"body\"]"
        assert not any("resources" in block and "response_body" in block for block in python), \
            "a Python example must not read the foundry-js resources[0].response_body wrapper"

    def test_python_example_checks_the_status_before_reading_the_body(self):
        """A comment saying to check isn't code an agent copies; the example must branch on it."""
        python = [block for block in re.findall(r"```python\n(.*?)```", self._calling_section(), re.S)
                  if "execute_command_proxy" in block]
        assert python, "the calling section needs a Python execute_command_proxy example"
        block = python[0]
        check = re.search(r'^if response\["status_code"\] >= 400:\n +return ', block, re.M)
        assert check, "the example must return on response[\"status_code\"] >= 400"
        assert check.start() < block.index('response["body"]["result"]'), "check the status before reading the body"

    def test_python_example_supplies_the_servicenow_operation_and_path(self):
        section = self._calling_section()
        assert 'operation_id="GET__api_now_table_tablename_sys_id"' in section
        assert 'path={"tableName": "incident", "sys_id": incident_id}' in section

    def test_ties_the_wrapper_to_the_non_proxy_method(self):
        """FalconPy's execute_command returns the wrapper too, so it isn't foundry-js only."""
        section = self._calling_section()
        assert "foundry-js only" not in section
        assert re.search(r"`execute_command` returns the foundry-js `resources\[0\]\.response_body` wrapper", section)

    def test_calling_patterns_gives_both_falconpy_shapes(self):
        content = _read_skill("skills/api-integrations/references/calling-patterns.md")
        python = content[content.index("## Python Functions"):]
        intro = python.split("```", 1)[0]
        assert 'response["body"]["resources"][0]["response_body"]' in intro
        row = next(line for line in content.splitlines() if line.startswith("| **Response structure**"))
        assert "`execute_command_proxy`" in row and "`execute_command`" in row

    def test_execute_command_sample_names_its_wrapped_reply(self):
        line = next(line for line in _read_skill("skills/functions-development/SKILL.md").splitlines()
                    if "foundry-sample-openrouter-toolkit" in line)
        assert "`execute_command` variant" in line and "`body.resources[0].response_body`" in line



class TestUseCaseIntegrationReplies:
    """An eval agent read only use-cases/python-functions.md, saw the request's resources list, and
    assumed the reply was wrapped the same way. Every use case that calls execute_command_proxy must
    show how to read the reply."""

    @staticmethod
    def _proxy_examples():
        examples = []
        for name in sorted(os.listdir(os.path.join(_ROOT, "use-cases"))):
            if not name.endswith(".md"):
                continue
            path = f"use-cases/{name}"
            for block in re.findall(r"```python\n(.*?)```", _read_skill(path), re.S):
                if re.search(r"execute_command_proxy\((?!\.\.\.)", block):
                    examples.append((path, block))
        return examples

    def test_use_cases_have_a_full_proxy_example(self):
        assert any(path == "use-cases/python-functions.md" for path, _ in self._proxy_examples())

    def test_every_proxy_example_reads_the_vendor_body(self):
        missing = [path for path, block in self._proxy_examples() if 'response["body"]' not in block]
        assert not missing, f"execute_command_proxy examples that don't show the reply: {missing}"

    def test_no_proxy_example_reads_the_foundry_js_wrapper(self):
        wrapped = [path for path, block in self._proxy_examples() if "response_body" in block]
        assert not wrapped, f"function examples reading foundry-js's resources[0].response_body: {wrapped}"

    def test_python_functions_checks_the_status_before_the_body(self):
        block = next(b for p, b in self._proxy_examples() if p == "use-cases/python-functions.md")
        check = re.search(r'^if response\["status_code"\] >= 400:\n +return ', block, re.M)
        assert check, "the example must return on response[\"status_code\"] >= 400"
        assert check.start() < block.index('response["body"]["result"]')

    def test_python_functions_ties_the_wrapper_to_execute_command(self):
        """The prose after the example must name the wrapper and say which calls return it."""
        content = _read_skill("use-cases/python-functions.md")
        after = content[content.index("execute_command_proxy("):]
        prose = after[after.index("```\n") + 4:].split("```", 1)[0]
        assert "`resources[0].response_body`" in prose
        assert "foundry-js" in prose
        assert "`execute_command`" in prose
        assert '`response["body"]`' in prose


class TestIntegrationRateLimits:
    """Eval judges flagged functions that call a vendor per indicator with no 429 handling."""

    @pytest.mark.parametrize("path", ["use-cases/python-functions.md",
                                      "skills/api-integrations/references/calling-patterns.md"])
    def test_says_how_to_handle_a_vendor_429(self, path):
        content = _read_skill(path)
        line = next(l for l in content.splitlines() if "rate limits" in l.lower() and "429" in l)
        assert 'response["headers"]["Retry-After"]' in line
        assert "timeout" in line and "cache" in line and "cap" in line
        assert "_retry_after_seconds" in line


    def test_functions_skill_says_the_proxy_passes_vendor_429s_back(self):
        """An agent read only this line, which used to say the platform manages rate limiting."""
        line = next(l for l in _read_skill("skills/functions-development/SKILL.md").splitlines()
                    if l.startswith("**Why the proxy?**"))
        assert "429" in line and "rate limiting" not in line
        assert "cache" in line and "cap" in line and "back off" in line


class TestFoundryJsExamples:
    """foundry-js examples must match the SDK (0.22.0 dist/*.d.ts and the foundryjs-demo sample)."""

    REF = "skills/ui-development/references/foundry-js.md"

    def test_no_invented_calls(self):
        content = _read_skill(self.REF)
        for bad in ("collection.write({", "collection.read({", "collection.delete({",
                    "falcon.cloudFunction()", "  .query({ limit", "falcon.workflow(",
                    "events.broadcast(", "navigation.openModal("):
            assert bad not in content, f"{bad} is not foundry-js"

    def test_real_calls(self):
        content = _read_skill(self.REF)
        for good in ("collection.write('item-1',", "falcon.cloudFunction({ name:",
                     "falcon.api.workflows.postEntitiesExecuteV1(", "falcon.sendBroadcast(",
                     "falcon.ui.openModal({ type: 'page', name:"):
            assert good in content, good

    def test_csp_uses_the_manifest_key(self):
        assert "content_security_policy:" in _read_skill("skills/ui-development/references/advanced-patterns.md")


class TestDebuggingRecovery:
    """Recovery steps an agent follows when a release looks wrong or gets stuck."""

    SKILL = "skills/debugging-workflows/SKILL.md"

    def test_missing_ui_fix_means_rebuild(self):
        content = _read_skill(self.SKILL)
        assert "### Confirm a Fix Is in the Built Bundle" in content
        assert "run `npm run build` in that UI directory" in content

    def test_jammed_release_escape_names_its_costs(self):
        content = _read_skill(self.SKILL)
        section = content[content.index("### Jammed Release Pipeline"):]
        assert "an app with the provided name already exists" in section
        assert "collections start empty" in section
        assert "Reserved Names and Re-Provisioning" in section

    def test_console_shell_noise(self):
        assert "deserializeSitemap" in _read_skill(self.SKILL)


class TestResponseSchemaMismatch:
    """Install-time response_schema mismatch: undeclared fields block install."""

    SKILL = "skills/debugging-workflows/SKILL.md"
    REF = "skills/debugging-workflows/references/response-schema-mismatch.md"

    def test_heading_exists_in_skill(self):
        assert "### Function Output Schema Mismatch" in _read_skill(self.SKILL)

    def test_reference_mentions_install_failure(self):
        content = _read_skill(self.REF)
        assert "contains unknown variable" in content
        assert "response_schema.json" in content

    # Both references give the same recovery, so check them together.
    FIX_REFS = (REF, "skills/workflows-development/references/response-schema-install-blocker.md")

    def _fix_steps(self, path):
        """The numbered steps under a reference's ### Fix heading, in order."""
        section = re.search(r"^### Fix[ \t]*\n(.*?)(?=^#{1,3} |\Z)", _read_skill(path), re.M | re.S)
        assert section, f"{path}: missing ### Fix heading"
        items = re.findall(r"^\d+\.[ \t]+(.+(?:\n[ \t]+\S.*)*)", section[1], re.M)
        return [" ".join(item.replace("**", "").split()) for item in items]

    @pytest.mark.parametrize("path", FIX_REFS)
    def test_fix_deploys_releases_then_installs(self, path):
        """Releasing without a deploy republishes the old schema, and install uses only the release."""
        steps = self._fix_steps(path)
        # The action each step starts with, not a passing mention ("what install uses").
        # Deploy and release may share a step ("Deploy and release the fixed version").
        deploy = next((i for i, s in enumerate(steps) if re.match(r"deploy\b", s, re.I)), None)
        release = next((i for i, s in enumerate(steps) if re.match(r"(?:deploy and )?release the\b", s, re.I)), None)
        install = next((i for i, s in enumerate(steps)
                        if re.search(r"(?:^|, )(?:then )?install (?:or update to )?the new release\b", s, re.I)), None)
        assert deploy is not None, f"{path}: no Fix step deploys the edited schema"
        assert release is not None, f"{path}: no Fix step releases the fix"
        assert install is not None, f"{path}: no Fix step installs the new release"
        assert deploy <= release < install, f"{path}: Fix must deploy, then release, then install"

    @pytest.mark.parametrize("path", FIX_REFS)
    def test_stuck_install_uninstalls_first(self, path):
        """The App Catalog has no retry for a failed install, so the app has to be uninstalled."""
        recovery = r"^If the app is stuck in Install Failed, uninstall(?: first)?, then install the new release\b"
        assert any(re.match(recovery, step, re.I) for step in self._fix_steps(path)), \
            f"{path}: Fix must say to uninstall an app stuck in Install Failed before installing again"

    def test_no_unverifiable_claims(self):
        content = _read_skill(self.REF)
        assert "most common silent blocker" not in content
        assert "passes CI" not in content


class TestCollectionsSdkExamples:
    """foundry-js collections: falcon.collection() with write/read/delete/search/list.

    The SDK has no Collection constructor taking a name and no create/get/update/
    query methods (foundry-js 0.22.0 dist/abstraction/collection.d.ts).
    """

    FILES = ("skills/collections-development/SKILL.md",
             "skills/collections-development/references/advanced-patterns.md")

    def test_no_invented_collection_api(self):
        for path in self.FILES:
            content = _read_skill(path)
            for bad in ("new Collection<", "collection.get(", "collection.query(",
                        "collection.update(", "this.collection.create(", "readCollection"):
                assert bad not in content, f"{path}: {bad} is not foundry-js"

    def test_client_uses_the_real_api(self):
        content = _read_skill(self.FILES[1])
        assert "falcon.collection({ collection: 'incidents' })" in content
        assert "obj?.errors?.[0]?.code === 404 || !obj?.created_at" in content
        assert "## Schema Versioning" in content, "documented: v1.0 at creation, +1 per change"


class TestOperatingAnInstalledApp:
    """Iterating on a deployed app: keep its IDs, and know what --re-deploy does."""

    SKILL = "skills/development-workflow/SKILL.md"
    PATTERNS = "skills/development-workflow/references/advanced-patterns.md"

    def test_commit_deploy_written_ids(self):
        content = _read_skill(self.SKILL)
        assert "COMMIT those" in content
        assert "an app with the provided name already exists" in content
        patterns = _read_skill(self.PATTERNS)
        assert "`debugging-workflows` → Manifest Issues" in patterns
        assert "foundry apps delete --force-delete --no-prompt" in patterns, "delete the e2e app before reverting"

    def test_re_deploy_matches_help(self):
        assert "retries the latest failed deployment" in _read_skill(self.PATTERNS)

    def test_one_dependency_order(self):
        content = _read_skill(self.SKILL)
        assert "knowledge bases → agents → workflows" in content
        patterns = _read_skill(self.PATTERNS)
        assert patterns.index("foundry agents create") < patterns.index("foundry workflows create --name")


class TestProvisionOnInstall:
    """provision_on_install decides whether installing the app creates the workflow.

    Checked on a throwaway app (US-2): with true, the installed app's workflow
    appeared in Falcon Fusion SOAR, turned on; with false, the template was
    deployed and listed under the app's Logic section, but no workflow existed.
    """

    SKILL = "skills/workflows-development/SKILL.md"

    def test_false_creates_no_workflow(self):
        content = _read_skill(self.SKILL)
        assert "installing creates no workflow" in content
        assert "never instantiates" not in content, "the template exists; only the workflow is missing"

    def test_names_the_e2e_reason(self):
        assert "e2e tests" in _read_skill(self.SKILL)


class TestWorkflowRecoveryAndJoins:
    """Sticky-409 recovery and join rules from apps that hit them.

    A used workflow name stays reserved, so the escape is a new name plus a
    removed id; and a consumer reads only an ancestor's output, so a direct
    edge that also has a path through a sibling is the 2001 cycle.
    """

    SKILL = "skills/workflows-development/SKILL.md"

    def test_sticky_409_recipe(self):
        content = _read_skill(self.SKILL)
        assert "rename to a brand-new unique name AND strip the `id`" in content
        assert "`development-workflow`'s Reserved Names and Re-Provisioning" in content, "the sticky 409 points to the general rule"
        assert "an added trigger parameter, or a rename" not in content, "a rename is the fix, not a trigger"

    def test_ancestor_rule_and_linearize_agree(self):
        content = _read_skill(self.SKILL)
        assert "A consumer can only read an ancestor's output" in content
        assert "#diamond-joins--the-2001-cyclic-reference" in content
        patterns = _read_skill("skills/workflows-development/references/advanced-patterns.md")
        assert "## Diamond joins & the 2001 cyclic reference" in patterns, "anchor target heading"
        assert "added trigger parameter, rename)" not in patterns, "a rename is the fix, not a trigger"


class TestRbacWiring:
    """RBAC examples an agent copies into manifest.yml must match the real format.

    ui.pages is a map keyed by page ID and navigation links point at pages with
    ref:, and permissions create rejects keys without a colon and descriptions
    over 50 characters (CLI 2.1.2).
    """

    SKILL = "skills/security-patterns/SKILL.md"
    EXAMPLES = "skills/security-patterns/references/security-examples.md"

    def test_page_gates_use_the_manifest_map_form(self):
        for path in (self.SKILL, self.EXAMPLES):
            content = _read_skill(path)
            assert "ref: pages.dashboard" in content, path
            assert not re.search(r"\n\s*pages:\n\s*- ", content), f"{path}: ui.pages is a map, not a list"
            assert "content_security_policy:" in content, path
            for bad in ("  csp:", "connect_src", "read_only: true"):
                assert bad not in content, f"{path}: {bad} is not a manifest field"

    def test_rollback_resets_gates_to_empty_lists(self):
        for path in (self.SKILL, self.EXAMPLES):
            assert "permissions: []" in _read_skill(path), path

    def test_manifest_examples_gate_handlers_with_the_declared_permission(self):
        examples = re.findall(
            r"^```yaml\n(# (?:Minimal OAuth scopes:.*?|manifest\.yml \(relevant sections\)).*?)^```",
            _read_skill(self.EXAMPLES), re.M | re.S,
        )
        assert len(examples) == 2
        secure, rbac = map(yaml.safe_load, examples)
        permission = "myapp:access"
        assert permission in rbac["auth"]["permissions"]
        assert any(permission in role["permissions"] for role in rbac["auth"]["roles"])
        for manifest in (secure, rbac):
            handler, = manifest["functions"][0]["handlers"]
            assert handler["permissions"] == [permission]

    def test_permissions_create_limits_quote_the_cli(self):
        content = _read_skill(self.SKILL)
        assert "should be permission segments separated by :" in content
        assert "input must be at most 50 characters long" in content

    def test_rollback_keeps_deploy_written_ids(self):
        for path in (self.SKILL, self.EXAMPLES):
            assert "Do NOT `git checkout manifest.yml`" in _read_skill(path), path


class TestValidateWritesIds:
    """`foundry apps validate` fills in missing IDs, so no skill may call it read-only."""

    SKILL = "skills/development-workflow/SKILL.md"
    PATTERNS = "skills/development-workflow/references/advanced-patterns.md"

    @staticmethod
    def _validate_lines(path):
        return [line for line in _read_skill(path).splitlines() if "foundry apps validate" in line]

    @pytest.mark.parametrize("path", [SKILL, PATTERNS], ids=["skill", "advanced-patterns"])
    def test_says_validate_writes_ids_into_the_manifest(self, path):
        lines = [line for line in self._validate_lines(path) if re.search(r"(?:writes|fills in)[^.]*(?:\bIDs?\b|`id`)[^.]*manifest\.yml", line)]
        assert lines, f"{path}: say on a validate line that validate writes IDs into manifest.yml"

    def test_sample_repo_guidance_reverts_validate_ids(self):
        line = next(line for line in self._validate_lines(self.PATTERNS) if "without deploying" in line)
        assert "git checkout manifest.yml" in line
        assert "app_id:" in line



class TestReservedNames:
    """One rule for re-provisioning: a deployed artifact's name stays reserved in its app_id."""

    SKILL = "skills/development-workflow/SKILL.md"
    PATTERNS = "skills/development-workflow/references/advanced-patterns.md"

    def test_rule_names_the_cases_it_applies_to(self):
        skill = _read_skill(self.SKILL)
        assert "Some names stay reserved" in skill and "Match the error first" in skill
        patterns = _read_skill(self.PATTERNS)
        section = patterns[patterns.index("## Reserved Names and Re-Provisioning"):]
        rows = {
            "409 name must be unique for an app": "Step 1",
            "existed previously, but was deleted": "Step 2",
            "Dependent artifact failed (400)": "Step 2",
        }
        for error, step in rows.items():
            line = next((l for l in section.splitlines() if error in l and l.startswith("|")), None)
            assert line and line.rstrip(" |").endswith(step), f"{error!r} should lead to {step}"
        assert "other artifact types haven't been checked" in section

    def test_install_failure_is_kept_apart_from_name_collisions(self):
        patterns = _read_skill(self.PATTERNS)
        section = patterns[patterns.index("## Reserved Names and Re-Provisioning"):]
        assert "missing required subscription to use action" in section
        assert "Don't rename the handler" in section and "`id` to `\"\"`" in section

    def test_ladder_steps_and_costs(self):
        patterns = _read_skill(self.PATTERNS)
        section = patterns[patterns.index("## Reserved Names and Re-Provisioning"):]
        assert "1. **New artifact name, no `id`.**" in section and "2. **New app.**" in section
        for cost in ("installed again", "install settings entered again", "collections start empty"):
            assert cost in section, cost

    def test_recovery_sites_point_to_the_rule(self):
        sites = [
            "skills/debugging-workflows/SKILL.md",
            "skills/workflows-development/SKILL.md",
            "skills/collections-development/SKILL.md",
            "skills/ai-agents-development/references/workflow-invocation.md",
            "skills/ai-agents-development/references/knowledge-bases.md",
        ]
        for path in sites:
            assert "Reserved Names and Re-Provisioning" in _read_skill(path), path


# ── Auditing an existing app (app-audit) ────────────────────────────────────


class TestAppAudit:
    """The app-audit SKILL.md documents exactly the checks its script emits."""

    SKILL = "skills/app-audit/SKILL.md"
    SCRIPT = os.path.join(_ROOT, "skills", "app-audit", "scripts", "audit_app.py")

    def test_every_check_is_documented(self):
        with open(self.SCRIPT, encoding="utf-8") as f:
            emitted = set(re.findall(r'self\.add\(\s*"([a-z-]+)"', f.read())) - {"no-manifest"}
        documented = set(re.findall(r"^\| `([a-z-]+)` \|", _read_skill(self.SKILL), re.M))
        assert emitted == documented

    def test_security_ci_example_runs_a_script_that_exists(self):
        examples = _read_skill("skills/security-patterns/references/security-examples.md")
        scripts = set(re.findall(r"python scripts/(\w+\.py)", examples))
        assert scripts, "the CI example stopped running a bundled script"
        for name in scripts:
            assert os.path.exists(os.path.join(os.path.dirname(self.SCRIPT), name)), name


# ── Scope allowlist (security-patterns) ─────────────────────────────────────


class TestScopeAllowlist:
    """Every scope the skills tell an agent to declare must pass validate."""

    ALLOWLIST = "skills/security-patterns/references/scope-allowlist.md"
    SCOPE = re.compile(r"`([a-z][a-z0-9-]+:(?:read|write))`|^\s*-\s+\"?([a-z][a-z0-9-]+:(?:read|write))\"?\s*(?:#|$)", re.M)
    # The names in `foundry auth scopes add --scopes "a:read,b:write"`
    SCOPES_FLAG = re.compile(r"--scopes[= ]+[\"']?([a-z0-9:,-]+)")
    # A name a skill mentions only to say it's wrong, and the one sentence that does.
    NOT_DECLARED = {"hosts:read": "skills/functions-falcon-api/SKILL.md"}

    def _allowlist_section(self, heading):
        content = _read_skill(self.ALLOWLIST)
        section = content.split(f"## {heading}", 1)[1].split("\n## ", 1)[0]
        return section

    def _allowed(self):
        rows = re.findall(r"^\| `([a-z0-9-]+)` \| ([a-z, ]+) \|$", self._allowlist_section("Allowed scopes"), re.M)
        return {f"{name}:{op.strip()}" for name, ops in rows for op in ops.split(",")}

    def _artifact(self):
        return set(re.findall(r"`([a-z0-9-]+:(?:read|write))`", self._allowlist_section("Artifact scopes Foundry adds itself")))

    def _skill_files(self):
        for top in ("skills", "use-cases"):
            for base, _, files in os.walk(os.path.join(_ROOT, top)):
                for name in files:
                    if name.endswith(".md"):
                        yield os.path.join(base, name)
        yield os.path.join(_ROOT, "AGENTS.md")

    def test_allowlist_count_matches_heading(self):
        heading = re.search(r"^## Allowed scopes \((\d+)\)$", _read_skill(self.ALLOWLIST), re.M)
        assert heading, "the heading states the count so a partial paste is caught"
        assert len(self._allowed()) == int(heading.group(1))

    def test_artifact_scopes_kept_apart_from_allowlist(self):
        artifact = self._artifact()
        assert {"custom-storage:read", "workflow:write", "real-time-response-app:write"} <= artifact
        assert not artifact & self._allowed(), "the server allowlist doesn't include artifact scopes"

    def test_rejected_scope_absent_from_allowlist(self):
        assert "content-update:read" not in self._allowed(), "validate rejects it; the allowlisted name is content-update-policies:read"
        assert "content-update-policies:read" in self._allowed()

    def test_every_scope_named_in_skills_and_use_cases_validates(self):
        known = self._allowed() | self._artifact()
        unknown = {}
        for path in self._skill_files():
            if path.endswith("scope-allowlist.md"):
                continue
            with open(path, encoding="utf-8") as f:
                text = f.read()
            relpath = os.path.relpath(path, _ROOT)
            named = [m.group(1) or m.group(2) for m in self.SCOPE.finditer(text)]
            for flag in self.SCOPES_FLAG.finditer(text):
                named += [name for name in flag.group(1).split(",") if ":" in name]
            for scope in named:
                if scope not in known and self.NOT_DECLARED.get(scope) != relpath:
                    unknown.setdefault(scope, relpath)
        assert not unknown, f"not on the scope allowlist, so validate rejects them: {unknown}"


# ── Foundry CLI 2.1.3 scope commands and validation (built from the release commit) ──


class TestCli213Scopes:
    """2.1.3 adds `auth scopes list`, checks `scopes add` against the server, and validates more of the manifest."""

    SECURITY = "skills/security-patterns/SKILL.md"
    ALLOWLIST = "skills/security-patterns/references/scope-allowlist.md"
    WORKFLOW = "skills/development-workflow/SKILL.md"
    DEBUG = "skills/debugging-workflows/SKILL.md"
    ERRORS = "skills/debugging-workflows/references/manifest-validation-errors.md"

    def _debug_row(self, starts_with):
        rows = [line for line in _read_skill(self.ERRORS).splitlines() if line.startswith(starts_with)]
        assert len(rows) == 1, f"expected one validation-error row starting {starts_with!r}"
        return rows[0]

    def test_debugging_skill_links_the_validation_errors(self):
        assert "(references/manifest-validation-errors.md)" in _read_skill(self.DEBUG), \
            "the rows live in a reference, so the Common Issue Patterns table must point to it"

    def test_scopes_list_is_the_live_allowlist_check(self):
        for path in (self.SECURITY, self.ALLOWLIST):
            assert "foundry auth scopes list --json --no-prompt" in _read_skill(path) \
                or "foundry auth scopes list --no-prompt" in _read_skill(path), path
        allowlist = _read_skill(self.ALLOWLIST)
        for field in ("`available`", "`is_system_scope`"):
            assert field in allowlist, f"--json prints {field}; agents need it to tell subscription from allowlist"

    def test_scopes_list_not_listed_as_rejecting_no_prompt(self):
        line = next(l for l in _read_skill(self.WORKFLOW).splitlines() if "`apps list-deployments`" in l and "`list-sockets`" in l.replace("ui extensions list-sockets", "`list-sockets`"))
        assert "auth scopes list" not in line, "2.1.3's auth scopes list accepts --no-prompt"
        for command in ("completion", "help"):
            assert f"`{command}`" in line, f"the CLI's built-in {command} rejects --no-prompt"

    def test_older_cli_upgrades_before_hand_editing(self):
        content = _read_skill(self.SECURITY)
        bullet = next(l for l in content.splitlines() if l.startswith("- **On CLI 2.1.2 or older"))
        assert bullet.index("upgrade") < bullet.index("by hand"), "upgrading is the first answer; a hand edit is the fallback"
        assert "If the user can't upgrade" in bullet
        assert 'scope "<scope>" is not a valid scope' in content, "2.1.3's rejection must not send agents to a hand edit"

    def test_prerequisite_check_names_the_minimum_cli(self):
        line = next(l for l in _read_skill(self.WORKFLOW).splitlines() if l.startswith("foundry version "))
        assert "2.1.3" in line and "brew upgrade" in line, \
            "without hooks this is the only place an agent learns the minimum and the upgrade command"

    def test_minimum_matches_the_session_start_hook(self):
        with open(os.path.join(_ROOT, "hooks", "foundry-session-start.sh"), encoding="utf-8") as f:
            hook_min = re.search(r'^MINIMUM_VERSION="([0-9.]+)"', f.read(), re.M).group(1)
        assert f"Need {hook_min}+" in _read_skill(self.WORKFLOW)

    def test_scope_removal_is_a_listed_manifest_exception_everywhere(self):
        """security-patterns tells agents to remove a declined scope by hand; the MUST NOT rule must allow it."""
        assert "remove just that entry from `auth.scopes`" in _read_skill(self.SECURITY)
        assert "removing declined or invalid scopes" in _read_skill(self.WORKFLOW), \
            "the one list of hand-edits must allow it, since the MUST NOT rule is what agents read"

    def test_validate_after_scopes_add(self):
        """scopes add saves unchecked scopes when no allowlist can be fetched or cached."""
        for path in (self.SECURITY, self.ALLOWLIST):
            content = _read_skill(path)
            assert "foundry apps validate --no-prompt" in content, path
            assert "unchecked" in content, f"{path} must say why a successful add isn't validation"

    def test_available_flag_not_treated_as_entitlement(self):
        """IsAvailable returns true when no subscription data was fetched."""
        assert "Don't treat `available: true` or no warning as proof of entitlement" in _read_skill(self.SECURITY)
        assert "`available` defaults to `true`" in _read_skill(self.ALLOWLIST)

    def test_manifest_rule_keeps_its_reason(self):
        line = next(l for l in _read_skill(self.WORKFLOW).splitlines() if l.startswith("- **MUST NOT edit `manifest.yml`**"))
        assert "double-path errors" in line, "the reason is what stops agents hand-fixing path and entrypoint"

    def test_subscription_warning_is_not_a_rejection(self):
        content = _read_skill(self.SECURITY)
        assert "You do not have the required subscription for the following scopes" in content
        assert "is still added" in content, "the CLI only warns, so the scope lands in manifest.yml"
        row = self._debug_row("| `You do not have the required subscription")
        assert "still added" in row

    def test_scope_errors_have_debugging_rows(self):
        assert "auth scopes list" in self._debug_row("| `scopes are not allowed in foundry app")
        assert "don't hand-add" in self._debug_row('| `scope "<scope>" is not a valid scope`')

    def test_new_manifest_validation_errors_have_debugging_rows(self):
        paths = self._debug_row('| `functions "a" and "b" both use path')
        assert "differ only in case" in paths, "the case-only collision has its own wording"
        assert "rtr scripts ... have the same name" in paths
        entry = self._debug_row('| `ui entrypoint "<path>" must be within the app directory`')
        assert "ui-development" in entry, "restore the CLI-generated entrypoint, don't invent one"


class TestAgentSchemaRows:
    """The input and output schema rows describe the same file-name rule in the same terms."""

    REF = "skills/ai-agents-development/references/manifest-schema.md"

    def test_input_and_output_rows_say_the_same_thing(self):
        rows = {name: line for line in _read_skill(self.REF).splitlines()
                for name in ("input_schema", "output_schema")
                if line.startswith(f"| {name.split('_')[0].capitalize()} schema |")}
        assert set(rows) == {"input_schema", "output_schema"}
        for name, line in rows.items():
            assert f"Must be `{name}.json`" in line and "the deploy backend reads only that name" in line
            assert "rejects any other value, or an inline schema, on every manifest load" in line, name
            assert "CLI 2.1" not in line, f"{name}: the minimum CLI is 2.1.3, so a version caveat is stale"


class TestActionsViewExamples:
    """`--output-schema` and `--mock` fail when the name matches several actions, so the examples use a full name."""

    SKILL = "skills/workflows-development/SKILL.md"

    def test_single_result_flags_are_not_shown_with_a_broad_name(self):
        lines = [l for l in _read_skill(self.SKILL).splitlines()
                 if "workflows actions view" in l and ("--output-schema" in l or "--mock" in l)]
        assert lines, "the skill stopped showing --output-schema and --mock"
        for line in lines:
            name = re.search(r'--name "([^"]+)"', line).group(1)
            assert name != name.lower(), f"{name!r} looks like a search phrase, not an exact action name: {line}"
        assert "matching exactly one action" in _read_skill(self.SKILL)


class TestTtyErrors:
    """`no TTY available` on a current CLI means missing flags, not an old CLI."""

    REF = "skills/development-workflow/references/headless-operation.md"

    def test_current_tty_error_means_missing_flags(self):
        content = _read_skill(self.REF)
        section = content[content.index("## TTY Errors"):content.index("## US-GOV-1")]
        assert "no TTY available" in section and "Pass the missing values as flags" in section
        assert "is required when --no-prompt flag is used" in section
        assert "older than v2.0.1" in section, "the upgrade advice applies only to the old progress error"
        old = section[section.index("could not open a new TTY"):section.index("no TTY available")]
        assert "Upgrade" in old and "no TTY available" not in old


# ── Workflows outside the app (live-tested on US-2) ─────────────────────────


class TestOutsideWorkflows:
    """An app can only start its own workflows; wrapping a console workflow has costs."""

    FOUNDRY_JS = "skills/ui-development/references/foundry-js.md"
    DEBUG = "skills/debugging-workflows/references/function-runtime-debugging.md"
    FUNCTIONS = "skills/functions-falcon-api/references/advanced-patterns.md"
    EXAMPLES = "skills/workflows-development/references/workflow-examples.md"
    ERROR = "no workflow artifact found"

    def test_every_entry_point_names_the_same_404(self):
        for path in (self.FOUNDRY_JS, self.DEBUG, self.FUNCTIONS, self.EXAMPLES):
            assert self.ERROR in _read_skill(path), path

    def test_the_reported_wording_is_listed_where_users_search(self):
        """Users report this 404 as SYSTEM_WORKFLOW; the debugging row must match either text."""
        for path in (self.FOUNDRY_JS, self.DEBUG, self.FUNCTIONS):
            assert "no app artifacts found of type SYSTEM_WORKFLOW" in _read_skill(path), path

    def test_moving_into_the_app_is_the_first_fix(self):
        for path in (self.FOUNDRY_JS, self.DEBUG, self.EXAMPLES):
            content = _read_skill(path)
            i = content.index(self.ERROR)
            assert "into the app" in content[i:i + 600], path

    def test_wrapper_states_both_costs(self):
        content = _read_skill(self.EXAMPLES)
        assert "The app works in that one CID only" in content
        assert "in use by the following foundry/store workflow templates as an activity" in content, \
            "the lock is the cost users hit when they try to update the console workflow"

    def test_async_drops_the_child_output(self):
        content = _read_skill(self.EXAMPLES)
        assert "With `async: true` the step returns at once with only `execution_id`" in content
        assert "its output never reaches the parent" in content
        assert "output.<node>.<field>" in content

    def test_example_uses_no_real_definition_id(self):
        section = _read_skill(self.EXAMPLES).split("## Calling a Workflow That Lives Outside the App", 1)[1].split("\n## ", 1)[0]
        assert "<definition-id>" in section
        assert not re.search(r"\bid: [0-9a-f]{32}\b", section), "a copied ID only works in the CID it came from"
        assert "from that output, not from this example" in section


# ── UI extension sockets (ui-development, CLI guard) ────────────────────────

class TestExtensionSockets:
    """The CLI guard and the ui-development socket table list the same socket IDs."""

    SKILL = "skills/ui-development/SKILL.md"
    GUARD = os.path.join(_ROOT, "hooks", "foundry-cli-guard.sh")

    def test_guard_and_skill_list_the_same_sockets(self):
        table = set(re.findall(r"^\| [^|]+ \| `([a-z.-]+)` \|", _read_skill(self.SKILL), re.M))
        with open(self.GUARD, encoding="utf-8") as f:
            guard = set(re.search(r'VALID_SOCKETS="([^"]+)"', f.read()).group(1).split())
        assert table and table == guard

    def test_use_cases_pass_socket_ids(self):
        for name in sorted(os.listdir(os.path.join(_ROOT, "use-cases"))):
            content = _read_skill(os.path.join("use-cases", name))
            for value in re.findall(r'--sockets "([^"]+)"', content):
                assert " " not in value, f"use-cases/{name} passes a display name to --sockets: {value}"


# ── RTR scripts and saved searches (workflows-development) ──────────────────

class TestRtrScriptsAndSavedSearches:
    """RTR scripts and saved searches have a reference, and the pointers to it resolve."""

    REF = "skills/workflows-development/references/rtr-scripts-and-saved-searches.md"
    WORKFLOWS = "skills/workflows-development/SKILL.md"
    ORCHESTRATOR = "skills/development-workflow/SKILL.md"

    def test_workflows_skill_points_at_the_reference(self):
        content = _read_skill(self.WORKFLOWS)
        assert "references/rtr-scripts-and-saved-searches.md" in content
        assert "investigation-pipeline" not in content, "the RTR pointer should lead to the RTR reference"

    def test_orchestrator_routes_both_artifacts(self):
        assert "RTR script, saved search → workflows-development" in _read_skill(self.ORCHESTRATOR)

    def test_rtr_action_and_output_paths(self):
        content = _read_skill(self.REF)
        assert "id: rtr_scripts.check_registry" in content
        assert ".RTR.App_check_registry." in content
        assert "$args[0]" in content

    def test_reserved_names_documented(self):
        content = _read_skill(self.REF)
        assert "`device_id`" in content and "`stdout`" in content

    def _commands(self, content, prefix):
        """Each `prefix ...` shell command in the reference, with continuation lines joined."""
        joined = re.sub(r"\\\n\s*", " ", content)
        return [line.strip() for line in joined.splitlines() if line.strip().startswith(prefix)]

    def test_saved_search_create_examples_are_runnable(self):
        """With --no-prompt the CLI requires these flags, and a query file keeps it from opening an editor."""
        commands = self._commands(_read_skill(self.REF), "foundry saved-searches create")
        commands += self._commands(_read_skill("skills/development-workflow/references/advanced-patterns.md"),
                                   "foundry saved-searches create")
        assert commands, "the docs stopped showing a saved-searches create command"
        for command in commands:
            for flag in ("--query-path", "--repo", "--params", "--earliest", "--latest", "--no-prompt"):
                assert flag in command, f"{flag} missing from: {command}"
            if "--wf-expose" in command:
                assert "--output-schema-path" in command, f"a shared saved search needs an output schema: {command}"

    def test_rtr_create_example_passes_the_schemas_its_manifest_shows(self):
        content = _read_skill(self.REF)
        commands = self._commands(content, "foundry rtr-scripts create")
        assert commands
        for command in commands:
            if "--wf-expose" in command:
                assert "--wf-input-schema" in command and "--wf-output-schema" in command, command
        assert "input_schema: input_schema.json" in content and "output_schema: output_schema.json" in content

    def test_saved_search_test_data_example_uses_a_json_array_and_the_flag(self):
        commands = self._commands(_read_skill(self.REF), "foundry saved-searches upload")
        assert commands
        for command in commands:
            assert "--test-data" in command, command
            assert ".ndjson" not in command and "--file-path" in command, command

    def test_function_example_passes_search_arguments_in_the_body(self):
        content = _read_skill(self.REF)
        call = content[content.index("logscale.execute("):]
        call = call[:call.index(")") + 1]
        assert "search_parameters=" in call and "parameters=" not in call.replace("search_parameters=", "")

    def test_saved_search_action_id_left_to_the_catalog(self):
        content = _read_skill(self.REF)
        assert "id: saved_searches." not in content and "id: logscale." not in content


# ── App lifecycle: other CIDs, App Docs, install effects (development-workflow) ─

class TestAppLifecycleReference:
    """Sharing across CIDs, App Docs, and what install, update, and uninstall do."""

    REF = "skills/development-workflow/references/advanced-patterns.md"

    def test_other_cids_need_export_and_import(self):
        content = _read_skill(self.REF)
        assert "don't support Falcon Flight Control" in content
        assert "15 MB" in content and "Major version `1.0.0`" in content
        assert "in each CID separately" in content
        assert "Import an App" in content, "the import limits come from a public docs page, so name it"

    def test_app_docs_commands_and_block(self):
        content = _read_skill(self.REF)
        assert "foundry docs create --name README.md --no-prompt" in content
        assert "foundry docs add --image-path" in content and "app_docs/ first" in content
        assert "entrypoint: README.md" in content

    def test_install_update_uninstall_effects(self):
        content = _read_skill(self.REF)
        assert "Minor and Patch releases update installed instances automatically" in content
        assert "An update can interrupt running jobs" in content
        assert "Uninstall doesn't delete the data" in content
        assert "don't promise that to a user" in content, "the docs don't say reinstall restores a collection's data"


# ── Native dashboards and set-homepage (ui-development) ─────────────────────

class TestDashboardsAndHomepage:
    """Dashboards are built in App builder, and set-homepage changes the homepage later."""

    SKILL = "skills/ui-development/SKILL.md"
    REF = "skills/ui-development/references/advanced-patterns.md"

    def test_dashboards_are_built_in_app_builder(self):
        content = _read_skill(self.REF)
        assert "Dashboards are built in App builder, not the Foundry CLI" in content
        assert "`config_path`" in content

    def test_set_homepage_documented(self):
        assert "foundry ui set-homepage --ref pages." in _read_skill(self.SKILL)
        content = _read_skill(self.REF)
        assert "foundry ui set-homepage --ref pages.my-page --no-prompt" in content
        assert "Open app" in content


# ── CLI diagnostics (debugging-workflows) ───────────────────────────────────

class TestCliDiagnostics:
    """--verbose and the CLI log file are documented, and the skill points to them."""

    SKILL = "skills/debugging-workflows/SKILL.md"
    REF = "skills/debugging-workflows/references/cli-diagnostics.md"

    def test_skill_points_to_the_reference(self):
        assert "references/cli-diagnostics.md" in _read_skill(self.SKILL)

    def test_verbose_and_logging_configure(self):
        content = _read_skill(self.REF)
        assert "`--verbose` is the CLI's one global flag" in content
        assert "foundry logging configure --enabled --level debug --no-prompt" in content
        assert "Remove those before you share a log" in content


class TestChangeLogExamples:
    """`foundry apps deploy` rejects a change log under 5 characters, so a literal example must be longer."""

    def test_literal_change_logs_are_long_enough(self):
        too_short = []
        files = [os.path.join(_ROOT, name) for name in ("AGENTS.md", "README.md")]
        for top in ("skills", "use-cases"):
            for base, _, names in os.walk(os.path.join(_ROOT, top)):
                files += [os.path.join(base, n) for n in names if n.endswith(".md")]
        for path in files:
            with open(path, encoding="utf-8") as f:
                for lineno, line in enumerate(f, 1):
                    for value in re.findall(r"(?:--change-log|-c)[= ]+\"([^\"]*)\"", line):
                        if value != "..." and len(value) < 5:
                            too_short.append(f"{os.path.relpath(path, _ROOT)}:{lineno}: {value!r}")
        assert not too_short, f"the CLI rejects change logs under 5 characters: {too_short}"


# ── Falcon cases from a function (live-tested on US-2) ──────────────────────


class TestCaseManagementReference:
    """Case notes go in comments, and the example must call FalconPy the way it really works."""

    REF = "skills/functions-falcon-api/references/case-management.md"
    SKILL = "skills/functions-falcon-api/SKILL.md"

    def _comment_example(self):
        content = _read_skill(self.REF)
        section = content.split("## Add a note as a case comment", 1)[1].split("\n## ", 1)[0]
        return re.search(r"```python\n(.*?)```", section, re.S).group(1)

    def _run_example(self, response):
        calls = []

        class Cases:
            def create_case_comment(self, **kwargs):
                calls.append(kwargs)
                return response

        falconpy = types.ModuleType("falconpy")
        falconpy.CaseManagement = Cases
        namespace = {"case_id": "case-1", "note": "triage done"}
        saved = sys.modules.get("falconpy")
        sys.modules["falconpy"] = falconpy
        try:
            exec(compile(self._comment_example(), "case-management.md", "exec"), namespace)  # pylint: disable=exec-used
        finally:
            if saved is None:
                del sys.modules["falconpy"]
            else:
                sys.modules["falconpy"] = saved
        return calls, namespace

    def test_example_posts_the_note_as_a_comment(self):
        calls, namespace = self._run_example({"status_code": 200, "body": {"resources": [{"id": "c1"}]}})
        assert calls == [{"case_id": "case-1", "text": "triage done"}]
        assert "errors" not in namespace, "a successful call has no errors to report"

    def test_example_surfaces_errors_on_failure(self):
        _, namespace = self._run_example(
            {"status_code": 403, "body": {"errors": [{"code": 403, "message": "app is not installed"}]}})
        assert namespace["errors"] == [{"code": 403, "message": "app is not installed"}]

    def test_example_method_matches_falconpy_1_6_8(self):
        """The method name and keywords come from FalconPy 1.6.8's create_case_comment."""
        example = self._comment_example()
        assert "cases.create_case_comment(case_id=case_id, text=note)" in example
        assert "APIHarnessV2" not in example, "1.6.8 has a service class method; the Uber fallback is gone"

    def test_version_conflict_and_description_overwrite_documented(self):
        content = _read_skill(self.REF)
        assert "`409` `Conflict`" in content
        assert "expected_version=case[\"version\"]" in content
        assert "Don't append it to the case `description`" in content, \
            "every eval trial appended notes to the description, which loses concurrent notes"
        assert "Don't retry with no `expected_version`" in content

    def test_scopes_declared_with_scopes_add(self):
        assert 'foundry auth scopes add --scopes "cases:read,cases:write" --no-prompt' in _read_skill(self.REF)

    def test_skill_routes_case_work_to_the_reference(self):
        skill = _read_skill(self.SKILL)
        assert skill.count("(references/case-management.md)") == 2, \
            "both the reading guide and the scope table should point to it"
