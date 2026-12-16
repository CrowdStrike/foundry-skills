# Function Runtime Debugging

When a deployed function returns unexpected results or errors:

**Step 1: Execute and observe**
```bash
foundry functions exec --handler <handler> --logs '{"test": "input"}' --no-prompt
```

Note the exec_id and status code from the output.

**Step 2: Retrieve logs if not already displayed**
```bash
foundry functions logs <exec_id> --refresh --no-prompt
```

Logs arrive through the Firehose pipeline some time after the execution. The CLI's help says about 5-10 minutes; 2 to 3 minutes has been observed. An empty result sticks: after one "No log entries found", the same command without `--refresh` kept returning it for more than ten minutes after the logs were available, while `--refresh` returned them at once. So pass `--refresh` every time: it costs one new query (about 12 seconds), and an empty result without it means "not checked", not "the function logged nothing". The CLI polls automatically with a countdown.

**Step 3: Correlate logs against source**

The function source lives at the path in `manifest.yml`:
```yaml
functions:
  - name: my-function
    path: functions/my-function
    handlers:
      - name: my_handler
        method: POST
        api_path: /api/process
```

Read the handler source and compare against log timestamps and error messages.

**Step 4: Common runtime failures**

| Log Pattern | Likely Cause | Fix |
|-------------|-------------|-----|
| `ImportError: No module named X` | Missing from `requirements.txt` | Add dependency, redeploy |
| `KeyError: 'field'` | Missing field in request body | Add input validation |
| `403` with `access denied, scope not permitted` | Scope missing from `auth.scopes`, or the update that adds it not yet accepted | Add the scope, deploy, release, and accept the update in the App Catalog |
| `401 Unauthorized` on every call, scopes correct | FalconPy client constructed at module scope (no request token at import) | Construct the client inside the handler |
| `403` with `app is not installed` | App deployed but not released and installed | `foundry apps release`, then install from the App Catalog |
| `404` `no workflow artifact found` (or `no app artifacts found of type SYSTEM_WORKFLOW`) when starting or searching workflows | The workflow isn't part of the app (it was built in the Falcon Fusion console). The app can only start its own workflows, by name or by ID | Move the workflow into the app; for a single-CID app, call it as a step of an app workflow (`workflows-development`) |
| `Timeout` / no logs appear | Function exceeded `max_exec_duration_seconds` | Increase timeout or optimize |
| Status 202, no result | Async execution | Poll: `foundry functions exec status <exec_id>` |
| Logs say "available" but empty | Logs not yet in pipeline | Retry with `--refresh`; a retry without it repeats the earlier empty result |

**Step 5: Fix, redeploy, verify**
```bash
# After fixing the code:
foundry apps deploy --change-type Patch --change-log "fix handler error" --no-prompt

# Re-execute to verify
foundry functions exec --handler <handler> --logs '{"test": "input"}' --no-prompt
```
