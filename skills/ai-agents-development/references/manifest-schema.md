# AI Manifest Schema — Field Reference

Complete field-by-field reference for `ai.agents` and `ai.knowledge_bases`, with the exact validation rules the CLI enforces. Use it to check what the CLI wrote. Hand-edit only the fields `SKILL.md` lists under **Allowed Manifest Hand-Edits**.

All AI artifacts live under one top-level key:

```yaml
ai:
    agents: []            # omitted when empty
    knowledge_bases: []   # omitted when empty
```

The entire `ai:` block is omitted from the manifest when both lists are empty. There is **no `manifest_version` gate** — the CLI forces `manifest_version: "2023-05-09"` on every save regardless of what artifacts are present. Any other version string you write is silently overwritten.

## Agent fields

| Field | YAML key | Type | Required | CLI-settable | Notes |
|-------|----------|------|----------|--------------|-------|
| ID | `id` | string | auto | no | 32 hex chars, no dashes. Generated on create. An empty or missing `id` is filled in by the next `foundry apps validate` or `foundry apps deploy`. |
| Name | `name` | string | **yes** | `--name` | 5–100 chars, alphanumeric + `space ' [ ] ( ) . _ -`, starts alphanumeric. Unique among agents. |
| Description | `description` | string | no | `--description` | 3–500 chars when present. Omitted from YAML when empty. |
| Path | `path` | string | auto | no | Sanitized name; the on-disk directory under `agents/`. |
| Model | `model` | string | no | **no** | Written `""` on create. No client-side valid-value list, so a pinned ID validates locally and fails server-side. Leave empty for the platform default; write a user-supplied ID verbatim; never invent one. |
| Tools | `tools` | list of string | no | **no** | `<type>:<reference>` strings with a required `action:` prefix; see below. Omitted when empty. |
| System prompt | `system_prompt` | string | **yes** | `--system-prompt` | Always the literal `system_prompt.txt`; the flag value supplies the file's *content* (path/URL read, else inline text). |
| Input format | `input_format` | string | **yes** | `--input-format` | `text` or `json`. Defaults to `text`. |
| Input schema | `input_schema` | string | conditional | `--input-schema` | Required when `input_format: json`. Must be `input_schema.json`, a file in the agent dir; the deploy backend reads only that name. The CLI rejects any other value, or an inline schema, on every manifest load. |
| Output format | `output_format` | string | **yes** | `--output-format` | `text`, `json`, `json_with_schema`, `markdown`, `html`. Defaults to `text`. |
| Output schema | `output_schema` | string | conditional | `--output-schema` | Required **only** when `output_format: json_with_schema` (not for plain `json`). Must be `output_schema.json`, a file in the agent dir; the deploy backend reads only that name. The CLI rejects any other value, or an inline schema, on every manifest load. |
| Knowledge bases | `knowledge_bases` | list of string | no | `--knowledge-bases` | KB **names** (not ids/paths). Each must exist in `ai.knowledge_bases`. |
| Exposure | `exposure` | object | no | `--expose-*` (3 flags) | Omitted entirely when nothing is exposed. See below. |

### Exact agent validation errors

- `agent name is required`
- `agent name "X" ...` — standard name rule (length, leading/trailing space, allowed chars)
- `agent "X" description must ...` — standard description rule
- `agent "X" system_prompt is required`
- `agent "X" system_prompt file references the file path "..." which does not exist`
- `agent "X" input_format is required`
- `agent "X" input_format "Y" is not valid; must be one of: text, json`
- `agent "X" output_format is required`
- `agent "X" output_format "Y" is not valid; must be one of: text, json, json_with_schema, markdown, html`
- `agent "X" input_schema is required when input_format is json`
- `agent "X" output_schema is required when output_format is json_with_schema`
- `agent "X" input_schema is required when exposure.agent_as_tool is true`
- `agent "X" input_schema file "f" ... does not exist` (and the output equivalent)
- `agent "X" input_schema must be "input_schema.json": rename agents/<path>/<file> to input_schema.json and set input_schema: input_schema.json in manifest.yml` (and the output equivalent)
- `agent "X" input_schema must be "input_schema.json": move the inline schema into agents/<path>/input_schema.json and set input_schema: input_schema.json in manifest.yml` (and the output equivalent)
- `duplicate agent name "X"`
- `agent "X" references knowledge base "K" which is not defined in the manifest`

### exposure object

```yaml
exposure:
    workflows:
        system_action: true   # agent as an app-scoped Fusion action
    charlotte_chat: true       # agent reachable from Charlotte chat
    agent_as_tool: false       # agent invocable as a tool by other agents
```

| Key | Flag on `agents create` |
|-----|-------------------------|
| `charlotte_chat` | `--expose-charlotte-chat` |
| `agent_as_tool` | `--expose-agent-as-tool` (requires `--input-schema`) |
| `workflows.system_action` | `--expose-workflow-system-action` |

The field is a pointer with `omitempty`, so the whole block is **absent** from the manifest unless at least one switch is on — an agent created with no `--expose-*` flag has no `exposure` key. Absent is equivalent to all three `false`.

`agent_as_tool: true` is the only switch with a validation rule: the agent must also declare `input_schema`, checked both at create time (`--input-schema is required when --expose-agent-as-tool is set`) and on every manifest load. The other two are unvalidated client-side. The CLI decodes `manifest.yml` without rejecting unknown keys and re-encodes it from its own struct on every save, so a misspelled key raises no error and is silently dropped the next time a CLI command saves the manifest.

### Tool reference format

Each `tools` entry is `<type>:<reference>`. Every agent tool has type `action`. The reference is either an alias the deploy resolves or the tool's platform ID, as AgentWorks lists it:

| Target | Entry | Platform tool ID it becomes |
|--------|-------|-----------------------------|
| App collection | `action:collections.<name>.<Operation>` (alias) | `mcp/gce/collections:<app id>:<hash>:<Operation>` |
| Agent runtime collection | `action:mcp/gce/collections:generic:<Operation>` | The same |
| API integration | `action:mcp/gce/integration:<integration id>~<hash>` | The same |

Verified on us-2 with CLI 2.1.2 (2026-10-21): an agent with all three deployed, and one invocation called the API-integration operation and then wrote the result with CreateObject, with no function involved. A later deploy that changed only the system prompt kept the tools. The collection alias also deployed and wrote records with CLI 2.1.1 (2026-10-14). The generic-collection ID has a single `collections:`; with it doubled (`collections:collections:generic`), the tool registry answers `tool not found in platform` and the agent fails with `ARTIFACT_DISTRIBUTION_FAILED` (checked 2026-11-20).

**API-integration tool IDs.** Exposing an operation (`agent_tools.expose_to_agent: true`) creates a tool record when the integration deploys, so the ID doesn't exist before the first deploy. `<integration id>` is the integration's `id` in `manifest.yml`. `<hash>` isn't derived from the operationId, path, or `agent_tools.name`; it stayed the same when the operation's summary and parameters changed. Find the ID after deploying:

- AgentWorks: create or edit an agent, open **Add tools**, and find the operation (titled from the integration name and operationId, such as `Probeapi getEcho`).
- API: `GET /agentic-studio/queries/tools/v1?filter=category:'integrations'`, then `GET /agentic-studio/entities/tools/v1?ids=<id>` to confirm the title. Both need the `charlotte-ai-agent-definition:read` scope.

Then add `action:` plus that ID to `tools` and deploy again, with a change to the system prompt or description so the agent is resent (with CLI 2.1.1, a change to `tools` alone was `no deployable artifacts found`). Because `<integration id>` is the manifest's own ID, an app that blanks its IDs for installation into other CIDs gets a new ID, so the entry has to be looked up again there.

Other forms fail, and one bad entry fails the whole app's deploy. None of these errors names the cause:

| Entry | Result |
|-------|--------|
| No `action:` prefix (`collections.<name>.<Operation>`, or a platform ID) | `500 Internal Server Error` from the package upload (`POST /foundry/entities/deploy-package/v1`), or `failed to validate tool used` (CLI 2.1.1) |
| `action:collections.generic.<Operation>` | The upload is accepted, then the agent fails with `ARTIFACT_DISTRIBUTION_FAILED` (`foundry apps logs`) |
| `action:api_integrations.<name>.<agent_tools.name>` or `.<operationId>` | `500 Internal Server Error` at upload |
| `action:integration.<name>.<operationId>` | `ARTIFACT_DISTRIBUTION_FAILED` |

### Output format json and replies your code parses

`output_format: json` discards any reply that isn't valid JSON. The invocation fails with `AW_AGENT_INVOCATION_FAILED` (`output_format_error`) and the whole reply is lost, even though it costs 0 credits. Long structured replies failed this way in 2 of 4 runs, but reply size isn't the cause. Some models put a sentence before otherwise valid JSON even when the reply is short and the prompt says to reply only with JSON: `bedrock.nemotron-super-3-120b` did it in 2 of 4 runs with a four-score reply (foundry-sample-agentworks-leaderboard#18). So whenever code parses the reply, use `output_format: text`, ask for JSON in the system prompt, and parse tolerantly, keeping every complete object. The discarded reply is still in the trace: `aw_agent.output` on the `aw_agent_response` span, next to `aw_agent.invocation_status: failed`. Read it to tell a preamble from a wrong answer.

### Who owns an agent

An agent the installed app creates, whether from `manifest.yml` or through the AgentWorks API under the app's identity, is Foundry-origin (`attribution.origin: foundry`) and owned by the app. Users can't edit or duplicate it in the console, and a manifest agent doesn't open there at all. The API has no owner, share, or transfer field, so a copy the app makes is app-owned too. Ownership outlives the manifest entry: after `foundry agents delete` or removing the `ai` block, the deployed agent stays app-owned until the app itself is deleted. It still shows **View in Foundry** in AgentWorks but drops out of App manager's Intelligence section; the console has no Delete for it, **Disable agent** fails with `400` on `/api2/agentic-studio/entities/agents/v2`, and the AgentWorks API delete returns `400` code `1012` "Foundry app attribution mismatch". For an app you keep, leave the orphan (harmless once no workflow calls it) or ask CrowdStrike support to remove it. To give users agents they can edit, create them with a customer-supplied API client through an API integration. Settle this before the first release: it decides the app's design.

## Knowledge base fields

| Field | YAML key | Type | Required | CLI-settable | Notes |
|-------|----------|------|----------|--------------|-------|
| ID | `id` | string | auto | no | 32 hex chars. Filled in by `foundry apps validate` or `foundry apps deploy` when empty. |
| Name | `name` | string | **yes** | `--name` | Manifest floor is **1** char (max 100); `kb create` enforces 5–100. Unique among KBs. |
| Description | `description` | string | no | `--description` | Not validated at the manifest level; `kb create` still enforces 3–500. Always emitted (may be empty). |
| Encrypt | `encrypt` | bool | no | `--encrypt` | Passthrough hint; CLI does nothing with it. Defaults `false`. |
| Path | `path` | string | auto | no | Sanitized name; directory under `knowledge-bases/`. |
| Files | `files` | list of string | **yes** | `--files` | ≥1 bare filename. Each must exist at `knowledge-bases/<path>/<file>`. |

Unlike the agent struct, **no KB field carries `omitempty`** — all six keys are always written.

The KB name and description validators are deliberately looser than the agent ones: the AI platform imposes no length restriction on a KB name, so the manifest validator does not invent one. The create command's flag validators were left at the shared 5/3-character floors, which is why `kb create --name "kb"` still fails while a manifest already containing that name validates cleanly.

### Exact KB validation errors

- `knowledge base name is required`
- `knowledge base name "X" ...` — name regex / max length
- `knowledge base "X" must have at least one file`
- `knowledge base "X" file "f" must be a filename only, not a path`
- `knowledge base "X" file "f" references the file path "..." which does not exist`
- `duplicate knowledge base name "X"`

There is no manifest-level KB description error — that check was removed.

### Delete-time errors

`agents delete` and `knowledge-bases delete` take `-n/--name` plus the standard `--no-prompt`.

- `flag --name is required when --no-prompt flag is used`
- `agent "X" not found` / `knowledge base "X" not found`
- `no agents to delete` / `no knowledge bases to delete` — the app has none
- `cannot delete knowledge base "X": still referenced by agent(s): A, B`
- `agent "X" was removed from the manifest but its directory <path> could not be deleted, remove it manually` — the manifest save happens first, so this leaves an orphaned directory rather than a dangling manifest entry

## Shared validators

| Name | Value |
|------|-------|
| Name length | min 5, max 100 (KB manifest floor: 1) |
| Description length | min 3, max 500 (not enforced on the KB manifest) |
| Name regex | starts alphanumeric; allows `alnum`, space, and `' [ ] ( ) . _ -` |
| Description regex | starts alphanumeric; allows `alnum`, whitespace, and `: ' [ ] ( ) , . / _ -` |
| ID | when present: 32 characters, parseable as a UUID (no dashes) |

Create-time flag failures report as `invalid value for --name: input must be at least 5 characters long`.

## Full worked example

```yaml
ai:
    agents:
        - id: cfa84addde80471fb2ffcb67460ca688
          name: Detection Triage Agent
          description: Triages detections against the runbooks
          path: Detection_Triage_Agent
          model: ""
          tools:
            - action:collections.triage_notes.CreateObject
            - action:collections.triage_notes.SearchObjects
          system_prompt: system_prompt.txt
          input_format: text
          output_format: json_with_schema
          output_schema: output_schema.json
          knowledge_bases:
            - Threat Intel Docs
          exposure:
            workflows:
                system_action: true
            charlotte_chat: true
            agent_as_tool: false
    knowledge_bases:
        - id: 328ff55985c24616ad895336b855c90d
          name: Threat Intel Docs
          description: Runbooks and IOC references
          encrypt: false
          path: Threat_Intel_Docs
          files:
            - runbook.md
            - iocs.csv
```

Required on disk for this to validate:

```
agents/Detection_Triage_Agent/system_prompt.txt
agents/Detection_Triage_Agent/output_schema.json
knowledge-bases/Threat_Intel_Docs/runbook.md
knowledge-bases/Threat_Intel_Docs/iocs.csv
```

And the referenced collection must be exposed on its own side: `collections.triage_notes` created with `--agent-tools-expose`.

## Schema file names are fixed

The Foundry API reads only `input_schema.json` and `output_schema.json` from the agent directory, ignoring any other filename or an inline schema. Pass any schema file to `--output-schema` / `--input-schema`; the CLI saves it under the fixed name. The CLI rejects any other value in the manifest on every load, so a wrong name breaks every command in the app:

```
agent "my_agent" output_schema must be "output_schema.json": rename agents/my_agent/verdict.json to output_schema.json and set output_schema: output_schema.json in manifest.yml
```

Keep the schema at `agents/<path>/output_schema.json` (`input_schema.json`) and the matching key set to that name. A deploy whose agent has no schema under that name fails with `output schema is required when using JSON format`.

Once bound, the schema is validated against the agent's model at deploy, and that failure is only visible in App manager > app > deployment > "Show errors" — e.g. `output schema at root.properties.score uses unsupported schema keyword maximum, minimum` for a Claude model. Stick to `type`, `properties`, `required`, `enum`, `description`, and `additionalProperties: false`; put ranges in `description`. For every model, each object declares `type: object` and `additionalProperties: false`, and an optional field uses `anyOf` with `{"type": "null"}` instead of an array-form `type`. OpenAI models also need every property in `required`. Newer Claude models (Opus 4.7+, Sonnet 5+) don't support structured output at all, so use `output_format: json` or another model for a `json_with_schema` agent.

## Exposing an artifact as an agent tool

The artifact must be exposed on its own side AND named in the agent's `tools` list — one without the other silently can't be called, with no error at validate or deploy.

```bash
# Collections: one flag at create time
foundry collections create --name "triage_notes" --schema /tmp/schema.json \
  --description "Agent triage notes" --agent-tools-expose --no-prompt
```

That writes `agent_tools_integration: {exposed: true}` onto the collection (see `collections-development`). API integrations opt in per operation inside the OpenAPI spec, alongside the workflow config (see `api-integrations`):

```json
"x-cs-operation-config": {
  "agent_tools": { "name": "Get_a_file_report", "description": "get a file report", "expose_to_agent": true },
  "workflow": { "name": "Get a file report", "description": "Get a file report", "system": false }
}
```

`agent_tools` and `workflow` are independent — an operation can be exposed to agents, to workflows, to both, or to neither. No other artifact type supports agent-tool exposure: functions, workflows, and RTR scripts have no equivalent flag, and no `tools` form reaches them. To combine an agent with a function, have a workflow call the agent as `ai_agents.<name>` and pass its reply to a function action; see [workflow-invocation](workflow-invocation.md).
