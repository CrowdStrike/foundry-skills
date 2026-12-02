---
name: security-patterns
description: Security patterns for Falcon Foundry apps including OAuth scopes, RBAC, input validation, UI security, and credential management. TRIGGER when user asks to "configure OAuth scopes", "secure a Foundry app", "handle secrets", "add input validation", or needs to review a Foundry app for security concerns (XSS, CSP, credential management). Also trigger during pre-deployment security reviews.
version: 1.7.1
updated: 2026-11-10
tags: [foundry, oauth, rbac, xss, csp]
author: CrowdStrike
license: MIT
compatibility: Claude Code >=1.0
metadata:
  category: security
---

# Foundry Security Patterns

> **Part of a suite.** If `development-workflow` has not already run, and this is a new app or its first capability, load the `development-workflow` skill first — it owns the CLI prerequisite check, scaffolding order, and manifest coordination.

Security patterns for Falcon Foundry app development covering authentication, input validation, UI security, and platform-specific considerations. Foundry apps run on a cybersecurity platform — security is a core requirement.

## RBAC (Role-Based Access Control)

| Capability | RBAC Supported |
|-----------|----------------|
| Collections | Yes |
| Dashboards | Yes |
| Functions | Yes |
| UI extensions / pages / navigation | Yes |
| RTR scripts | Yes |
| API integrations | **No** |
| Queries | **No** |
| Workflows | **No** |

### The Permission → Role → Artifact Model

RBAC is three linked pieces the table above doesn't spell out — you need all three or the gate is silently absent.

**1. Permission** (one command, also creates the role):

```bash
foundry auth permissions create \
  --key "myapp:access" \
  --name "My App Access" \
  --description "Access to My App" \
  --role-name "My App Operator" \
  --role-description "My App operator role" \
  --no-prompt
```

**`--key` must be colon-segmented** (`myapp:access`, not a plain word; otherwise `invalid permission key, should be permission segments separated by :`), and **`--description` must be 50 characters or fewer** (`input must be at most 50 characters long`). `--name` needs at least 3 characters and `--role-description` at least 5. The command writes `auth.permissions["myapp:access"]: {id, name, description}` into `manifest.yml` and adds the role to `auth.roles`, with the permission key in its `permissions` list.

> **Prefix the key and role name with your app name.** A generic name (`app:access`, `Operator`) is hard to tell apart from other apps' roles in the console's role list.

**2. Role** — appears automatically under `auth.roles` after step 1; inspect it there, and do NOT run `foundry auth roles create` for it (that would orphan a duplicate role). Reserve standalone `foundry auth roles create` for a role built *independently* of `permissions create` — e.g. one that bundles permission keys that already exist (via `--permissions`); it creates a role but no permission:

```bash
foundry auth roles create --name "Analyst" --permissions "myapp:access" --description "Read-only analyst access" --no-prompt
```

That makes a second role carrying already-created permission keys; it does NOT create a new permission. Use it only when you deliberately want a role separate from the one `permissions create` already made — never to "add" the role from step 1.

**3. Artifact gates** — pass `--permissions "myapp:access"` to `collections create`, `functions create`, `ui pages create`, `ui extensions create`, or `ui navigation add` (CLI 2.1.2), or add the permission **key** to the `permissions:` list the CLI already wrote on an existing artifact ([docs](https://docs.crowdstrike.com/access?ft:originId=w88f0d03)). Edit only that list; leave the generated `path`, `entrypoint`, and `ref` values alone. The page gate is what blocks access; a gate on the navigation link only affects the menu, and a user without the role can still open the page by URL (Foundry checks roles on pages, not links), so set both:

```yaml
ui:
  pages:
    dashboard:                       # pages is a map keyed by page ID
      name: dashboard
      path: ui/pages/dashboard/src/dist
      entrypoint: ui/pages/dashboard/src/dist/index.html
      permissions: [ "myapp:access" ]
  navigation:
    links:
      - path: /
        name: Dashboard
        permissions: [ "myapp:access" ]
        ref: pages.dashboard
collections:
  - name: app_config
    schema: collections/app_config.json
    permissions: [ "myapp:access" ]
```

**Gate a function per handler.** Put the key in a handler's `permissions:` list (`functions[].handlers[].permissions`). The gateway checks it before the function runs: a user without the role gets HTTP `403` `not authorized to run the capability` and no execution starts, whether the page calls the handler or someone sends the same request to `/faas-gateway/entities/execution/v1` themselves. So an app can stay open to everyone and gate only its write handlers: leave the page and navigation link without permissions, gate the handlers that create or change things, and have the page catch the `403` and say which role is needed. Gating the home page instead hides **Open app** in the App Catalog from every user without the role. A gated collection blocks the page's own reads and writes the same way (`403` `user not authorized to access the requested capability`).

**Workflows get past handler gates.** When a Falcon Fusion workflow calls a gated handler, the handler runs even if the user who started the workflow lacks the role. Workflow runs execute under the app's identity, not the user's. If a write must stay role-only, don't expose its handler as a workflow action.

**A handler can read the caller's grants** from `request.context["foundry"]["permissions"]`, a map of permission key to `true`/`false`, when the call comes from the page or the gateway. Calls from a workflow carry workflow metadata in `request.context` and no `foundry` key, so treat a missing key as no grant. Use it to vary what one handler returns. The gate itself is still the handler's `permissions` list.

`foundry apps validate --no-prompt` is a free syntax check before deploying. A full end-to-end manifest example is in [references/security-examples.md](references/security-examples.md).

### New roles auto-assign to all Falcon Administrators

`foundry auth roles create --help` says: *"Your new role will be automatically assigned to all Falcon Administrators and can later be assigned to other users individually."* The same applies to the role `permissions create` makes. Implications:

- The console role view shows **"0 users"** — that counts only *explicit* assignments; the Falcon Admin grant is implicit and invisible there. The role is active even at zero.
- **RBAC can't exclude Falcon Administrators** — admins always hold the permission and bypass every gate, so you can't lock them *out*. Restricting an app *to* admins is the easy direction: create the permission and simply never assign its role to a non-admin.
- It **cushions lockout**: if your own account is a Falcon Admin you keep implicit access even if you forget to assign the role before release. Assign explicitly anyway.

### Lockout-safe RBAC rollout

Turning on RBAC is the one change that can lock you out of your own app mid-release. Safe sequence:

1. `foundry auth permissions create` — permission + role into the manifest.
2. `foundry apps deploy --change-type Minor --change-log "Add RBAC" --no-prompt` — the gate is in the deployment but not live until you release.
3. **Assign the role in the Falcon console** (Users → Roles & Permissions) to yourself and everyone who should keep access, before you release. Don't rely only on the implicit admin grant.
4. Release. A Minor or Patch release reaches installed apps automatically, so the gate applies from the release on; only a Major release also needs **Update** in the App Catalog.
5. **Open the app and confirm you can still reach it.** If you can't, roll back as below.

**Rollback needs no app access** — App Manager upgrade/uninstall are console-admin capabilities the app's own RBAC cannot block. Do NOT `git checkout manifest.yml` to roll back: that also discards the `app_id` and per-artifact IDs the deploy wrote back, so the next deploy fails with *"an app with the provided name already exists."* Revert only the RBAC additions, leaving every deploy-written ID in place — remove the role from its assigned users, delete the `auth.permissions` and `auth.roles` entries you added, and set each gated artifact back to `permissions: []` (or commit the deploy-written IDs first, then revert just those sections). Then:

```bash
foundry apps deploy --change-type Patch --change-log "Roll back RBAC" --no-prompt
foundry apps release --change-type Patch --deployment-id <deployment-id> --notes "Roll back RBAC" --no-prompt
```

### Collection RBAC vs workflow system-action writes

When you gate a collection that a workflow also writes to via a `system_action: true` store action, the human-role gate does **not** block those writes — system actions run under the app identity, not the human user's. Confirm it after enabling the gate: trigger a run and verify results still store. If writes stop, roll back as above.

**An API integration has no role check, so gate the page that calls it.** Anyone who can open a page that calls an integration can send the same request from the browser and skip a function's checks. When a function writes through an integration, restrict the page to a role as well. Foundry checks roles on pages, not on navigation links. When an integration authenticates with a customer's API client, ask for a dedicated client with exactly the scopes the integration needs: every scope a reused shared client holds becomes reachable by the app and its later versions.

## API Scope Management

Scopes control which Falcon Platform APIs the app can access. Format: `<source>:<operation>` (e.g., `devices:read`, `detects:write`).

Foundry adds each artifact's own scopes for you (`custom-storage:*` for collections, `workflow:*` for workflows, `foundry-pages:*` for UI pages, and so on), so leave those out of `auth.scopes`. A function also gets the scopes of the FalconPy service classes it imports. Every other Falcon API that a function, UI page, UI extension, or RTR script calls needs its scope in `auth.scopes`:

```bash
foundry auth scopes add --scopes "devices:read,detects:read" --no-prompt
```

- **Only allowlisted or artifact scopes pass validation.** Use `foundry auth scopes list --json --no-prompt` on CLI 2.1.3+ or [references/scope-allowlist.md](references/scope-allowlist.md) on 2.1.2. An API swagger may name scopes Falcon Foundry doesn't allow. Don't add them; tell the user to request them from CrowdStrike. Validate and deploy reject them with `Invalid Auth - scopes are not allowed in foundry app: <scope>`.
- **CLI 2.1.3+ checks `scopes add` against the server's allowlist when available.** An unlisted scope then fails with `scope "<scope>" is not a valid scope`. If neither the server nor the local cache supplies the list, the CLI can save an unchecked scope. Run `foundry apps validate --no-prompt` after adding scopes; a successful add isn't validation.
- **Subscription checks are best effort.** Don't treat `available: true` or no warning as proof of entitlement; the CLI assumes availability if it has no subscription data. When `scopes add --no-prompt` warns `You do not have the required subscription for the following scopes`, the scope is still added. Stop and tell the user before deploying. If the user declines the scope, remove just that entry from `auth.scopes` in `manifest.yml`.
- **CLI 2.1.2's `scopes add` rejects some allowlisted scopes.** It checks a built-in list instead of the server's allowlist, and rejects 43 allowlisted scopes, including `humio-auth-proxy:read` (which Falcon Next-Gen SIEM searches need), `cases:read`, and `ngsiem-persisted-aggregations:read`. With 2.1.2, add those to `auth.scopes` in `manifest.yml` by hand, or upgrade the CLI.
- **Adding a scope makes the next release a major version**, and the app's users must accept the new permission before it takes effect. Decide the app's scopes before its first release, but don't add ones it may never use (see Minimal Scope Principle).

### Minimal Scope Principle

Request only the scopes your app needs. Broad scopes like `alerts:*` or `devices:*` increase the blast radius if the app is compromised.

```yaml
# manifest.yml
auth:
  scopes:
    - "alerts:read"      # Read alerts — avoid "alerts:write" unless needed
    - "detects:read"     # Read detections
    - "devices:read"     # Device information (Hosts API)
```

## Credential Security

Credentials MUST be in environment variables, not in code. FalconPy handles credential discovery automatically inside FDK handlers (see functions-falcon-api):

```python
# Inside FDK handler — auth is automatic
falcon = Alerts()  # Do not pass credentials

# Outside handler (local testing) — use env vars
# FALCON_CLIENT_ID and FALCON_CLIENT_SECRET read automatically
```

## Input Validation

### JSON Schema for Collections

Use strict schemas to prevent data corruption and injection:

```json
{
  "type": "object",
  "required": ["timestamp", "event_type", "source"],
  "additionalProperties": false,
  "properties": {
    "event_type": {
      "type": "string",
      "enum": ["alert", "detection", "incident"]
    },
    "source": {
      "type": "string",
      "pattern": "^[a-zA-Z0-9_-]+$",
      "maxLength": 50
    }
  }
}
```

### API Response Sanitization

Before storing CrowdStrike API responses in Collections, drop fields the app doesn't need (`raw_log`, `internal_id`, `system_metadata`) and bound string lengths. Store the values raw: HTML-escaping before storage double-escapes on render, and a regex can't strip every script vector. Escape or sanitize at render time instead (see XSS Prevention below). See [references/security-examples.md](references/security-examples.md) for the implementation.

### Function Input Validation

Validate that input is a dict and enforce size limits (e.g., 10KB) to prevent abuse. Return generic error messages — MUST NOT expose stack traces or internal state in responses.

## UI Security

### XSS Prevention

- **React:** Use `DOMPurify.sanitize()` before any `dangerouslySetInnerHTML`. React auto-escapes `{}` expressions.
- **Vue:** Use `DOMPurify.sanitize()` in a computed property before `v-html`. Vue auto-escapes `{{ }}` expressions.

For complete React and Vue XSS prevention components, see [references/security-examples.md](references/security-examples.md).

### Content Security Policy

Configure CSP in `manifest.yml` for UI pages:

```yaml
ui:
  pages:
    my_page:                       # map keyed by page ID
      name: my-page
      path: ui/pages/my-page/src/dist
      entrypoint: ui/pages/my-page/src/dist/index.html
      content_security_policy:
        connect-src:
          - https://api.example.com
        img-src: []
        script-src: []
      permissions: []
```

### Iframe Security for Extensions

Extensions and pages run in a sandboxed iframe, and foundry-js owns the channel to the Falcon console: `connect()` pins outbound messages to the console's origin. Don't add your own `postMessage` calls or `message` listeners. Read console context with `falcon.events.on('data', ...)` and talk to other extensions with `falcon.sendBroadcast()` (see `ui-development`'s `references/foundry-js.md`).

## Manifest Security Configuration

```yaml
auth:
  scopes:                          # only what the functions call
    - alerts:read
    - devices:read

functions:
  - name: process-alerts
    language: python
    max_exec_duration_seconds: 30  # bound runaway executions

collections:
  - name: audit_logs
    schema: collections/audit_logs.json
    permissions: [ "myapp:access" ]   # without this, any CID user can read and write it
```

## Test Data Security

- Use only RFC 1918 IPs (`192.168.x.x`, `10.x.x.x`) in mock data
- Use obviously fake hostnames and users (`test-workstation-01`, `test_user`)
- Validate mock data does not contain production indicators (`crowdstrike.com`, `falcon-`, `prod-`)
- Test XSS prevention with known attack vectors (`<script>`, `javascript:`, `onerror=`)

See [references/security-examples.md](references/security-examples.md) for mock data validation and CI/CD security patterns.

## Pre-Deployment Checklist

- [ ] OAuth scopes: minimal required permissions only
- [ ] Input validation: JSON schemas enforce strict validation
- [ ] XSS prevention: all user data sanitized before rendering
- [ ] CSP: `content_security_policy` set on each page and extension in `manifest.yml`
- [ ] Console messaging goes through `falcon.events` / `falcon.sendBroadcast`, with no custom `message` listeners
- [ ] Secret management: no hardcoded credentials
- [ ] Function security: input size limits and timeout controls
- [ ] Collection security: access controls and data sanitization. ⚠️ **Default posture is wide open:** a fresh app ships `auth: {scopes: [], permissions: {}, roles: []}` and every collection `permissions: []` — any Falcon console user in the CID can read and write every collection, including any credentials or per-tenant data stored there. Gate every collection and page (see RBAC above) before the first release if the app handles secrets or multi-tenant data.
- [ ] Test data: only fake data in tests and development
- [ ] Error handling: no sensitive data in error messages or logs

## Reading Guide

| Task | Reference |
|------|-----------|
| Which `auth.scopes` entries validate accepts, and which Foundry adds itself | [references/scope-allowlist.md](references/scope-allowlist.md) |
| Sanitization, command injection prevention, secure templates | [references/security-examples.md](references/security-examples.md) |
| CI/CD security pipeline (GitHub Actions) | [references/security-examples.md](references/security-examples.md) |
| Mock data validation | [references/security-examples.md](references/security-examples.md) |
| Falcon API clients in functions, CSP, antipatterns, manifest security | [references/security-examples.md](references/security-examples.md) |
