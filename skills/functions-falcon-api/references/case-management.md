# Falcon cases from a function

Verified on 2026-12-02 against a live US-2 CID, from a released and installed app's function and from a direct API client. Declare `cases:read` and `cases:write` with `foundry auth scopes add --scopes "cases:read,cases:write" --no-prompt`.

## Add a note as a case comment

A note belongs in a case comment, `POST /cases/entities/case-comments/v1` with `case_id` and `text`. Don't append it to the case `description`: that replaces the whole field, and two writers at once lose a note.

Use `CaseManagement.create_case_comment`, added in FalconPy 1.6.8. `crowdstrike-falconpy` stays unpinned in `requirements.txt`, so a deployed function installs the latest release and has it.

```python
from falconpy import CaseManagement

cases = CaseManagement()
resp = cases.create_case_comment(case_id=case_id, text=note)
if resp["status_code"] != 200:
    errors = resp["body"].get("errors") or []
```

The comment comes back in `resources` with its `id`. Optional fields: `entity_id` to attach it to an alert or host on the case, `thread_id` to reply to a top-level comment, and `text_type` (`text` by default, or `markdown`).

## Update case fields without overwriting a concurrent change

`get_cases` returns each case's `version`, which every update increments. `update_case_fields` takes it as `expected_version`:

| Call | Result |
|---|---|
| No `expected_version` | `200`; the write applies over whatever is there |
| `expected_version` equal to the case's current `version` | `200`; `version` goes up by one |
| A stale `expected_version` | `409` `Conflict`; the case is unchanged |

For a read-modify-write (changing `status` based on what you read, or editing `description`), pass the `version` from your read. On `409`, read the case again and retry, or return the conflict to the caller. Don't retry with no `expected_version`, which is the overwrite the check prevents.

```python
case = cases.get_cases(ids=[case_id])["body"]["resources"][0]
resp = cases.update_case_fields(
    id=case_id,
    expected_version=case["version"],
    fields={"status": "closed"},
)
if resp["status_code"] == 409:
    ...  # someone else changed the case since the read
```

There's no API to delete a case. For testing, name a throwaway case so it's easy to spot and close it afterwards.
