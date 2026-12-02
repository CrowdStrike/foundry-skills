# Falcon Foundry scope allowlist

Falcon Foundry accepts an `auth.scopes` entry only when it is on the platform's scope allowlist or is an artifact scope. `foundry apps validate` and deploy reject unlisted scopes:

```
Invalid Auth - scopes are not allowed in foundry app: content-update:read. Remove them from auth.scopes in manifest.yml
```

With CLI 2.1.3 or later, prefer `foundry auth scopes list --no-prompt` over this snapshot. It prints one scope per line, using a local cache if available. With `--json`, each scope has an `available` flag and an `is_system_scope` flag, plus a display name when known. The command needs Falcon credentials but no app directory.

The list below is what the App builder's **Authorization** page returned on 2026-12-01, and what `auth scopes list` returned on 2026-12-02. It was identical on US-1, on a US-2 developer CID, and on a US-2 CID with many more subscriptions, so it doesn't vary with SKUs. CrowdStrike adds scopes to it over time. When a scope you need is missing, open the app's **Authorization** page in App builder and check **Edit app scopes**, which shows the current list. To ask for a scope that isn't on it, contact your CrowdStrike representative or open a Support Portal case.

Being on the list doesn't mean the CID can use the scope. If the CLI has no entitlement data, `available` defaults to `true` and `scopes add` won't warn. Neither signal proves entitlement. Cached data can also be stale. Confirm the subscription if in doubt; a missing entitlement can still cause a `403` at deploy or at runtime.

## Artifact scopes Foundry adds itself

These scopes aren't on the allowlist, but validate accepts them, and `auth scopes list --json` marks them `"is_system_scope": true`. Foundry adds them when the app has the matching artifact, so leave them out of `auth.scopes`.

| Scope | Added when the app has |
|---|---|
| `api-integrations:read`, `api-integrations:write` | API integrations |
| `app-logs:read`, `app-logs:write` | Falcon LogScale saved searches, lookup files, or parsers |
| `charlotte-ai-agent-definition:read`, `charlotte-ai-agent-definition:write` | AI agents or knowledge bases |
| `custom-storage:read`, `custom-storage:write` | Collections |
| `foundry-dashboards:read`, `foundry-dashboards:write` | UI dashboards |
| `foundry-extensions:read`, `foundry-extensions:write` | UI extensions |
| `foundry-pages:read`, `foundry-pages:write` | UI pages |
| `functions:read`, `functions:write` | Functions |
| `real-time-response-app:write` | RTR scripts |
| `workflow:read`, `workflow:write` | Workflows |

The exception is a function that uses the FalconPy Uber class (`APIHarnessV2`). Foundry detects a function's scopes from its service class imports, such as `from falconpy import CustomStorage`, so an Uber class call gets no scopes added. Switch to the service class, or list the scopes in `auth.scopes` yourself.

## `scopes add` and the allowlist

CLI 2.1.3 and later check `scopes add` against the server's allowlist or its cached copy. With a list available, the command accepts allowlisted and artifact scopes and rejects the rest with `scope "<scope>" is not a valid scope`. If fetching fails and there's no cached list, `scopes add` can write unchecked scopes to the manifest. Run `foundry apps validate --no-prompt` after adding scopes, even if `scopes add` succeeds.

When entitlement data shows the CID isn't subscribed, `scopes add --no-prompt` adds the scope but warns:

```
⚠️  You do not have the required subscription for the following scopes: cspm-registration:read. Your app deployment can fail if you add these scopes without updating your subscription.
```

When the warning appears, stop and tell the user before deploying. If they decline the scope, remove just that entry from `auth.scopes` in `manifest.yml`. If they're getting the subscription, keep it and wait for confirmation before deploying.

CLI 2.1.2's `scopes add` checks names against its own list of 148 scopes, not the server's allowlist. It rejects 43 allowlisted scopes, including `cases:read`, `humio-auth-proxy:read`, and `ngsiem-persisted-aggregations:read`. When it rejects a scope that is in the table below, add the scope to `auth.scopes` in `manifest.yml` by hand. `foundry apps validate` and deploy accept it. When the scope isn't in the table, adding it by hand won't help: validate rejects it. Upgrading to 2.1.3 removes the need for these hand edits.

## Allowed scopes (185)

| Scope | Operations |
|---|---|
| `aidr-events` | read |
| `alerts` | read, write |
| `aspm-admin` | read |
| `asset-groups` | read |
| `beta-threatgraph` | read |
| `cao-hunting` | read |
| `cao-incidents` | read |
| `case-templates` | read, write |
| `cases` | read, write |
| `cloud-aws-registration` | read |
| `cloud-azure-registration` | read |
| `cloud-connect-aws` | read, write |
| `cloud-oci-registration` | read |
| `cloud-security-assets` | read |
| `cloud-security-detections` | read |
| `cloud-security-policies` | read, write |
| `cloud-security-risks` | read |
| `configvantage` | read |
| `content-update-policies` | read |
| `correlation-rules` | read, write |
| `cspm-registration` | read, write |
| `cspm-remediation` | read, write |
| `cspm-sensormgmt` | read, write |
| `custom-ioa` | read, write |
| `d4c-registration` | read, write |
| `data-protection` | read, write |
| `data-protection-policies` | read, write |
| `detects` | read, write |
| `device-control-policies` | read, write |
| `devices` | read, write |
| `discover` | read, write |
| `discover-iot` | read |
| `falcon-container` | read |
| `falcon-container-cli` | read, write |
| `falcon-container-image` | read, write |
| `falconcomplete-dashboard` | read |
| `falconx-actors` | read |
| `falconx-indicators` | read |
| `falconx-malware` | read |
| `falconx-reports` | read |
| `falconx-rules` | read |
| `falconx-sandbox` | read, write |
| `fdr` | read |
| `fim` | read, write |
| `fim-content` | read |
| `firewall-management` | read, write |
| `hash-analyzer` | read |
| `host-group` | read, write |
| `host-migration` | read, write |
| `humio-auth-proxy` | read, write |
| `iac` | read, write |
| `identity-assessment` | read |
| `identity-automation` | read, write |
| `identity-detections` | read, write |
| `identity-enforcement` | read, write |
| `identity-entities` | read, write |
| `identity-graphql` | write |
| `identity-health` | read |
| `identity-mfa-tool` | read, write |
| `identity-policy-rules` | read, write |
| `identity-timeline` | read |
| `incidents` | read, write |
| `indicator-graph` | read |
| `installation-tokens` | read, write |
| `installation-tokens-settings` | write |
| `intel-vulnerabilities` | read |
| `ioc` | read, write |
| `iocs` | read, write |
| `it-automation-policies` | read, write |
| `it-automation-task-executions` | read, write |
| `it-automation-tasks` | read, write |
| `it-automation-user-groups` | read |
| `kubernetes-protection` | read, write |
| `kubernetes-protection-agent` | write |
| `maintenance-token` | write |
| `malquery` | read, write |
| `malware-analysis` | read, write |
| `message-center` | read, write |
| `message-center-ow` | read, write |
| `message-center-owe` | read, write |
| `ml-exclusions` | read, write |
| `mobile-enrollment` | write |
| `mssp` | read, write |
| `network-scan` | read |
| `ngsiem-dashboards` | read, write |
| `ngsiem-data-connections` | read, write |
| `ngsiem-lookup-files` | read, write |
| `ngsiem-parsers` | read, write |
| `ngsiem-persisted-aggregations` | read, write |
| `ngsiem-saved-queries` | read, write |
| `ods` | read, write |
| `overwatch-dashboard` | read |
| `prevention-policies` | read, write |
| `quarantine` | read, write |
| `quick-scan` | read, write |
| `quick-scan-pro` | read, write |
| `real-time-response` | read, write |
| `real-time-response-admin` | write |
| `real-time-response-audit` | read |
| `recon-monitoring-rules` | read, write |
| `response-policies` | read, write |
| `risk-platform-risk` | read |
| `saas-security` | read, write |
| `samplestore` | read, write |
| `scheduled-report` | read |
| `self-service-ioa-exclusions` | read, write |
| `sensor-installers` | read |
| `sensor-update-policies` | read, write |
| `sensor-visibility-exclusions` | read, write |
| `snapshot` | read, write |
| `snapshot-scanner` | read, write |
| `spotlight-vulnerabilities` | read |
| `streaming` | read |
| `tailored-intelligence` | read |
| `threatgraph` | read |
| `usermgmt` | read |
| `zero-trust-assessment` | read |
