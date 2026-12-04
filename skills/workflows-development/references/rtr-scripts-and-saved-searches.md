# RTR Scripts and Saved Searches

Two app artifacts that workflows call as actions: a Real Time Response script that runs on a host, and a saved search (the console calls it a query) that runs in Falcon LogScale. Both are created with the Foundry CLI, deployed and released with the app, and shared with workflows by flags at create time. The working example for both is [foundry-sample-scalable-rtr](https://github.com/CrowdStrike/foundry-sample-scalable-rtr).

## RTR scripts

### Requirements

- **Subscription:** one or more of Falcon Prevent plus Control & Respond, Falcon Insight XDR, or Falcon Identity Threat Protection, per the Falcon docs page *Real Time Response Scripts*.
- **Roles:** App Developer or Falcon Administrator, plus Real Time Responder - Administrator. Only RTR Administrators can add custom-script actions to workflows.
- **Response policy:** the policy must allow app scripts.
- **Certified apps:** RTR scripts aren't supported in apps published to the CrowdStrike Store. Use them in custom apps.

### Create

Write the two schemas first. The script below reads a `path` and returns a `found` flag, so the input schema declares `path` and the output schema declares `found`:

```bash
cat > input_schema.json <<'JSON'
{"$schema": "https://json-schema.org/draft-07/schema", "type": "object",
 "properties": {"path": {"type": "string"}}, "required": ["path"]}
JSON
cat > output_schema.json <<'JSON'
{"$schema": "https://json-schema.org/draft-07/schema", "type": "object",
 "properties": {"found": {"type": "boolean"}}, "required": ["found"]}
JSON

foundry rtr-scripts create --name check_registry --platform Windows \
  --description "Check whether a path exists" \
  --wf-expose --wf-input-schema input_schema.json --wf-output-schema output_schema.json \
  --no-prompt
```

`--platform` is `Linux`, `Windows`, or `Mac`. The command writes `rtr-scripts/<name>/` with `script.sh`, `script.ps1`, or `script.zsh`, copies in the two schema files, and adds an `rtr_scripts` entry to `manifest.yml`. Without the schema flags the entry's `input_schema` and `output_schema` are empty, and the script's output lands in one `stdout` field. Add `--wf-disruptive` when the script changes the host, so Falcon Fusion SOAR warns before it runs.

Workflow sharing works as it does for functions. `--wf-expose` creates the workflow action. `--wf-app-only-action` defaults to `true` and limits it to the app's own workflows, and `--wf-app-only-action=false` also offers it in customers' Falcon Fusion SOAR workflows. The entry the command wrote for a script created with the schema flags:

```yaml
rtr_scripts:
  - name: check_registry
    platform: Windows
    description: Check whether a path exists
    path: rtr-scripts/check_registry
    script_name: script.ps1
    permissions: []
    workflow_integration:
      disruptive: false
      system_action: true
      tags: []
      input_schema: input_schema.json
      output_schema: output_schema.json
```

`system_action` is `true` when the action is limited to the app's own workflows and `false` with `--wf-app-only-action=false`. A script created without `--wf-expose` has no `workflow_integration` block. The two schema entries are file names relative to the script's directory.

### Input and output

The script receives its input as one JSON string in its arguments. In PowerShell that's `$args[0]`, and the fields come from the input schema (the `path` below):

```powershell
if ($args[0]) { $Param = ConvertFrom-Json $args[0] }
$result = @{ found = (Test-Path $Param.path) }
$result | ConvertTo-Json -Compress | Write-Output
```

It returns output by writing JSON to stdout, and each property in the output schema becomes its own field. Without an output schema, everything lands in one `stdout` field. Two names are reserved: don't use `device_id` in the input schema or `stdout` in the output schema. On Linux and macOS the docs read the same JSON from the last argument (`sys.argv[-1]` in Python).

### Call it from an app workflow

The action ID is `rtr_scripts.<script name>`, and the host goes in `device_id`. The other inputs come from the input schema: set them in `properties`, or leave them for the workflow's `parameters` block to ask for. Read output from `<node>.RTR.App_<script name>.<field>`. This shape comes from foundry-sample-scalable-rtr's workflows (the sample's script is `Check_Registry_Exist`, so its output path is `...RTR.App_Check_Registry_Exist.stdout`), and the docs don't show the action ID or the output path:

```yaml
actions:
  check_registry_3e0e47d3:
    id: rtr_scripts.check_registry
    next:
      - log_result
    properties:
      device_id: "${device_query_78798221.Device.query.devices.#}"
      path: 'HKLM:\SOFTWARE\Example'
  log_result:
    id: 0ec68880256f6192b9abef766d31fb04
    properties:
      _fields:
        - "${check_registry_3e0e47d3.RTR.App_check_registry.found}"
```

The `log_result` node here is the sample's write-to-LogScale action, shown only as a consumer. Use whichever downstream action your workflow needs, and wire it after the script through `next`. The sample's scheduled workflows run a device query, loop over each device, and call the script inside the loop. This is an excerpt: `device_query_78798221` is the sample's device query node, so replace it with your own source of device IDs. Look at `workflows/Check_If_Registry_key_Value_Exist.yml` in the sample for the full workflow.

### Test on a host

```bash
foundry rtr-scripts run --script-name check_registry --hostname <host> --no-prompt
```

Use `--device-id` instead of `--hostname` to target a host by ID. `-p` passes parameters as key-value pairs, and the docs don't say how they map onto the script's `$args[0]`, so test a script that reads its input before you rely on it. The host must be in the same CID as the active CLI profile, run the Falcon sensor, and be in a host group whose response policy enables RTR. stdout and stderr print in the shell, and `--verbose` adds detail.

### Change and delete

A deployed script can't be changed in place. Edit it locally and deploy to create a new version. Deleting one takes Falcon Administrator in App builder (**Logic** > **RTR Scripts** > **Delete script**), then a deploy, a release, and an update in the App catalog. If **Delete script** is locked, a workflow still uses the script.

Keep scripts small. The docs say RTR generally handles scripts up to about 40 KB, with no exact limit.

## Saved searches

### Requirements

Per the Falcon docs page *Queries*: a Falcon Insight XDR subscription in a CID in US-1, US-2, US-3, EU-1, or SA-1, and the App Developer or Falcon Administrator role. The docs add Falcon for IT and Falcon Forensics subscriptions for some data sources. Check the CID's subscriptions before you promise a user the capability.

### Create

Pass `--query-path`. Without it and without `--no-prompt`, the CLI opens a terminal editor and waits. With `--no-prompt`, the CLI also requires `--repo`, `--params`, `--earliest`, and `--latest`. A saved search shared with workflows (`--wf-expose`) needs an output schema: the CLI's source refuses to share one without it ("saved search must have an output schema to be shared with workflows"), though a create with `-x` still wrote the entry in my test. A search that isn't shared doesn't need one. Write both schemas first:

```bash
echo 'WorkflowRootExecutionID = ?execution_id' > query.txt
cat > input_schema.json <<'JSON'
{"$schema": "https://json-schema.org/draft-07/schema", "type": "object",
 "properties": {"execution_id": {"type": "string"}}, "required": ["execution_id"]}
JSON
cat > output_schema.json <<'JSON'
{"$schema": "https://json-schema.org/draft-07/schema", "type": "object",
 "properties": {"@timestamp": {"type": "string"}, "event": {"type": "string"}}}
JSON

foundry saved-searches create --name "Query By Execution ID" \
  --query-path query.txt --repo search-all --params "execution_id=" \
  --earliest 7d --latest now \
  --input-schema-path input_schema.json --output-schema-path output_schema.json \
  --wf-expose --no-prompt
```

- `--repo` is the repository or view the query runs in, and `--params` sets each query parameter's default as `key=value&key=value`.
- `--earliest` and `--latest` take a relative time such as `15m`, `4h`, or `7d`, and `--latest` also takes `now`.
- By default `create` runs the query against the CID to check it. `-x` skips that check, and `-t` includes the app's uploaded test data when it runs.
- `--wf-expose` creates the workflow action, and `--wf-app-only-action` (default `true`) limits it to the app's own workflows.

The command adds an entry under `logscale.saved_searches` in `manifest.yml`:

```yaml
logscale:
  saved_searches:
    - name: Query By Execution ID
      repo_or_view: search-all
      query_path: saved-searches/Query_By_Execution_ID/query.txt
      query_params:
        execution_id: ""
      input_schema_path: saved-searches/Query_By_Execution_ID/input_schema.json
      earliest: 7d
      latest: now
      workflow_integration:
        system_action: true
        tags: []
      include_test_data: false
```

The CLI also writes an `id` for each entry and adds `description` when you pass one. Mark a query parameter with `?name`, as in `WorkflowRootExecutionID = ?execution_id`, and describe it in the input schema. A query without parameters doesn't need an input schema. `saved-searches edit`, `list`, and `delete` manage existing searches, and `edit --new-name` renames one.

### Test data

`foundry saved-searches upload` sends sample events to the app's LogScale repository. Pass the file as a JSON array of objects, and add `--test-data` so the records are tagged as test data:

```bash
foundry saved-searches upload --file-path fixtures.json --test-data --no-prompt
```

`--test-data` defaults to `false`, so without it the records are ordinary app data. A file of several newline-delimited JSON lines fails the CLI's content check, while a JSON array passes. The docs describe a limit of 10,000 records and 20 MiB per file, and say a test data upload can't be viewed, edited, or deleted afterward. I couldn't confirm those from the CLI, so treat them as the docs' statements. The app's queries all see the records, so add `#testdata!=*` to a query to leave them out.

### Run one from a function

FalconPy's `FoundryLogScale.execute` starts the app's saved search. Pass its query arguments as `search_parameters=`. FalconPy sends `parameters=` as the HTTP query string, so a search written that way runs without its arguments:

```python
response = logscale.execute(name="Query By Execution ID",
                            search_parameters={"execution_id": execution_id},
                            mode="async")
job_id = response["body"]["resources"][0]["job_status"]["job_id"]
```

The call returns a job ID in `resources[0].job_status.job_id`. Poll `get_search_results(job_id=..., job_status_only=True)` until the job's status is complete, then read rows from `resources[0].events`, paging with `limit` and `offset` (the `ngsiem-query-export` use case has a paging loop). A plain API client gets a `403` ("saved-searches endpoints are only available for Foundry Applications"), so run this from a function in an installed app. The scalable-rtr sample does this in Go with gofalcon's `foundry_logscale.Execute` and `GetSearchResults` (`functions/job_history/searchc/client.go`) and waits for status `complete`.

## Not covered here

The docs don't show the workflow action ID for an app's own saved search, and the sample only runs its saved search from a function. Check the action catalog or the workflow editor before you write one into YAML by hand.
