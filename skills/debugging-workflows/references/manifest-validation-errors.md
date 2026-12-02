# Manifest and scope validation errors

These come from `foundry auth scopes add`, `foundry apps validate`, and deploy. Server-side scope rejection isn't tied to a CLI version. The new `scopes add` rejection text, subscription warning, and path and entrypoint checks are from CLI 2.1.3. For which scopes are allowed, see `security-patterns` and its `references/scope-allowlist.md`.

| Symptom | Likely Cause | First Action |
|---------|-------------|--------------|
| `scopes are not allowed in foundry app: <scope>` from validate or deploy | Scope isn't on the allowlist | Check `foundry auth scopes list --no-prompt` (CLI 2.1.3+) or `security-patterns`' allowlist; remove the scope |
| `scope "<scope>" is not a valid scope` from `auth scopes add` | Scope isn't on the allowlist (CLI 2.1.3+) | Same as above; don't hand-add it, validate rejects it too |
| `You do not have the required subscription for the following scopes` | CID isn't subscribed to the product behind the scope | With `--no-prompt` the scope was still added. Stop and tell the user. If they decline it, remove just that entry from `auth.scopes` |
| `functions "a" and "b" both use path ...` or `... which differ only in case` (also parsers, rtr scripts), or `rtr scripts ... have the same name` | Two artifacts of one type share a path or RTR script name, ignoring case (CLI 2.1.3+) | Give each its own folder and name in `manifest.yml` |
| `ui entrypoint "<path>" must be within the app directory` | A UI page or extension `entrypoint` points outside the app (CLI 2.1.3+) | Restore the entrypoint the CLI generated (see `ui-development`) |
