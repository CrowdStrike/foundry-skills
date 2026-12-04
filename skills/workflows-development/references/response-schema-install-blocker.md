## Response Schema Install Blocker

The workflow validator builds the set of valid output variable paths from a function's `response_schema.json` `properties`. `additionalProperties: true` lets a function return extra fields at runtime, but the validator only reads declared properties — undeclared fields cause install failure.

### How it breaks

If a workflow action references `${data['Node.FaaS.func.handler.my_field']}` and `my_field` is not in `response_schema.json`, the validator rejects it during install with `property "X" contains unknown variable "Y"`. The app gets stuck in **Install Failed** — retries hit the same error until the schema is fixed. This applies equally to fields added after the initial schema was written: when you add a new return field to a handler and reference it from a workflow, add it to `response_schema.json` too.

### Fix

1. Add the missing field to the function's `response_schema.json` `properties`.
2. Deploy **and release** the fixed version.
3. If the app is stuck in Install Failed, uninstall first, then install the new release from the App Catalog. Otherwise, install or update to the new release.

### Cross-check

For every `${data['Node.FaaS.<func>.<handler>.<field>']}` in workflow YAML, confirm `<field>` appears in the function's `response_schema.json` `properties`. The `app-audit` script's `response-key-missing` check automates this.

### Request schema (input side)

The same gap applies to `request_schema`: a function action passes only the properties its `request_schema` declares. Undeclared properties are silently dropped, even with `additionalProperties: true` — no error is raised. The symptom is a function that runs but behaves as if an input was blank.
