## Response Schema Mismatch

If the app gets stuck in **Install Failed** and backend logs show `property "X" contains unknown variable "Y" on node Z` from the distributor, the likely cause (when the variable path is `<node>.FaaS.<func>.<handler>.<field>`) is a workflow referencing a function output field that isn't declared in `response_schema.json`. The workflow validator builds valid output paths from the schema's `properties` — `additionalProperties: true` does not register fields with the validator.

Other causes of `contains unknown variable` include a misspelled platform action variable path or a malformed CEL expression — check the full variable path before assuming a schema gap.

### Fix

1. Add the missing field to the function's `response_schema.json` `properties`.
2. Deploy **and release** the fixed version — a deploy alone does not update what install uses.
3. If the app is stuck in Install Failed, uninstall first, then install the new release from the App Catalog. Otherwise, install or update to the new release.

If a release is already stuck "In progress", a new release stalls behind it. Follow the [Jammed Release Pipeline](../SKILL.md#jammed-release-pipeline) recovery instead.

### Why deploy isn't enough

Install and automatic minor/patch updates run against the **released** version, not the latest deploy. Redeploying without releasing means the install retries the same broken release. The sequence is always: fix → deploy → release → install.

### Detection

The `app-audit` script's `response-key-missing` check catches this for functions that have a declared `response_schema`. For every `${data['Node.FaaS.<func>.<handler>.<field>']}` in workflow YAML, it confirms `<field>` appears in the function's `response_schema.json` `properties`. The check runs at severity "error" for workflows with `provision_on_install: true` (or missing), and "warn" for `provision_on_install: false` (install doesn't create that workflow, so it can't block install).
