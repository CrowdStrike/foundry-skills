# RTR Scripts and Saved Searches

Two app artifacts that workflows call as actions: a Real Time Response script that runs on a host, and a saved search (the console calls it a query) that runs in Falcon LogScale. Both are created with the Foundry CLI, deployed and released with the app, and shared with workflows by flags at create time. The working example for both is [foundry-sample-scalable-rtr](https://github.com/CrowdStrike/foundry-sample-scalable-rtr).

## RTR scripts

### Requirements

- **Subscription:** Falcon Prevent plus Control & Respond, Falcon Insight XDR, or Falcon Identity Threat Protection.
- **Roles:** App Developer or Falcon Administrator, plus Real Time Responder - Administrator. Only RTR Administrators can add custom-script actions to workflows.
- **Response policy:** the policy must allow app scripts.
- **Certified apps:** RTR scripts aren't supported in apps published to the CrowdStrike Store. Use them in custom apps.

### Create

```bash
foundry rtr-scripts create --name check_registry --platform Windows \
  --description "Check whether a registry value exists" \
  --wf-expose --wf-app-only-action=false --no-prompt
```

`--platform` is `Linux`, `Windows`, or `Mac`. The command writes `rtr-scripts/<name>/` with `script.sh`, `script.ps1`, or `script.zsh`, and adds an `rtr_scripts` entry to `manifest.yml`. `--wf-input-schema` and `--wf-output-schema` take JSON Schema files (draft 7). Add `--wf-disruptive` when the script changes the host, so Falcon Fusion SOAR warns before it runs.

Workflow sharing works as it does for functions. `--wf-expose` creates the workflow action, and `--wf-app-only-action` (default `true`) limits it to the app's own workflows. Set it to `false` to make the action available in customers' Falcon Fusion SOAR workflows as well. In the manifest that's `workflow_integration.system_action`:

```yaml
rtr_scripts:
  - name: check_registry
    platform: Windows
    description: Check whether a registry value exists
    path: rtr-scripts/check_registry
    script_name: script.ps1
    permissions: []
    workflow_integration:
      disruptive: false
      system_action: false
      tags: []
      input_schema: input_schema.json
      output_schema: output_schema.json
```

`input_schema` and `output_schema` are file names relative to the script's directory.

### Input and output

The script receives its input as one JSON string in its arguments. In PowerShell that's `$args[0]`:

```powershell
if ($args[0]) { $Param = ConvertFrom-Json $args[0] }
$result = @{ found = (Test-Path $Param.path) }
$result | ConvertTo-Json -Compress | Write-Output
```

It returns output by writing JSON to stdout. Without an output schema, everything lands in one `stdout` field. With one, each property becomes its own field. Two names are reserved: don't use `device_id` in the input schema or `stdout` in the output schema.

### Call it from an app workflow

The action ID is `rtr_scripts.<script name>`, and the host goes in `device_id`. Other inputs can be set in `properties` or left for the workflow's `parameters` block to ask for. Read output from `<node>.RTR.App_<script name>.<field>`:

```yaml
actions:
  check_registry_3e0e47d3:
    id: rtr_scripts.check_registry
    properties:
      device_id: "${device_query_78798221.Device.query.devices.#}"
  log_result:
    id: 0ec68880256f6192b9abef766d31fb04
    properties:
      _fields:
        - "${check_registry_3e0e47d3.RTR.App_check_registry.found}"
```

The sample's scheduled workflows run a device query, loop over each device, and call the script inside the loop.

### Test on a host

```bash
foundry rtr-scripts run --script-name check_registry --hostname <host> --no-prompt
```

Use `--device-id` instead of `--hostname` to target a host by ID, and `-p` to pass parameters. The host must be in the same CID as the active CLI profile, run the Falcon sensor, and be in a host group whose response policy enables RTR. stdout and stderr print in the shell, and `--verbose` adds detail.

### Change and delete

A deployed script can't be changed in place. Edit it locally and deploy to create a new version. Deleting one takes Falcon Administrator in App builder (**Logic** > **RTR Scripts** > **Delete script**), then a deploy, a release, and an update in the App catalog. If **Delete script** is locked, a workflow still uses the script.

Keep scripts small. The docs say RTR generally handles scripts up to about 40 KB, with no exact limit.

## Saved searches

### Requirements

A Falcon Insight XDR subscription in US-1, US-2, US-3, EU-1, or SA-1, and the App Developer or Falcon Administrator role.

### Create

Always pass `--query-path`. Without it and without `--no-prompt`, the CLI opens a terminal editor and waits.

```bash
foundry saved-searches create --name "Query By Execution ID" \
  --query-path query.txt --input-schema-path input_schema.json \
  --earliest 7d --latest now --wf-expose --no-prompt
```

- `--earliest` and `--latest` take a relative time such as `15m`, `4h`, or `7d`, and `--latest` also takes `now`.
- `-r` sets the repository or view.
- By default `create` validates the query and runs it. `-x` skips both.
- `-t` includes the app's uploaded test data when it runs.

The command adds an entry under `logscale.saved_searches` in `manifest.yml`:

```yaml
logscale:
  saved_searches:
    - name: Query By Execution ID
      description: Queries entries by WorkflowRootExecutionID
      query_path: saved-searches/Query_By_Execution_ID/query.txt
      query_params:
        execution_id: ""
      input_schema_path: saved-searches/Query_By_Execution_ID/input_schema.json
      earliest: 7d
      latest: now
      workflow_integration:
        system_action: false
        tags: []
      include_test_data: false
```

Mark a query parameter with `?name`, as in `WorkflowRootExecutionID = ?execution_id`, and describe it in the input schema. A query without parameters doesn't need an input schema. It always needs a valid output schema, which is what workflows and dashboards read. `saved-searches edit`, `list`, and `delete` manage existing searches, and `edit --new-name` renames one.

### Test data

`foundry saved-searches upload` sends sample events to the app's LogScale repository. It takes NDJSON or a JSON array, up to 10,000 records and 20 MiB per file. Uploads are tagged as test data and can't be viewed, edited, or deleted afterward. Every query in the app sees them, so add `#testdata!=*` to a query to leave them out.

### Run one from a function

FalconPy's `FoundryLogScale.execute(name=..., parameters=..., mode="async")` starts the app's saved search and returns a job ID in `resources[0].job_status.job_id`. Poll `get_search_results(job_id=..., job_status_only=True)` until the job's status is complete, then read rows from `resources[0].events`, paging with `limit` and `offset`. The scalable-rtr sample does this in Go with gofalcon's `foundry_logscale.Execute` and `GetSearchResults` (`functions/job_history/searchc/client.go`). It waits for status `complete`.

## Not covered here

The docs don't show the workflow action ID for an app's own saved search, and the sample only runs its saved search from a function. Check the action catalog or the workflow editor before you write one into YAML by hand.
