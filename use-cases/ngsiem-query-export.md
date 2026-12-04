---
name: ngsiem-query-export
description: Export Next-Gen SIEM query results to CSV using FoundryLogScale in functions or Event Query in workflows
source: https://www.crowdstrike.com/tech-hub/ng-siem/exporting-falcon-next-gen-siem-query-results-to-csv-with-falcon-foundry/
skills: [functions-development, workflows-development, collections-development]
capabilities: [function, workflow, collection, api-integration]
---

## When to Use

User needs to export Next-Gen SIEM (LogScale) query results — as CSV files, lookup tables for enrichment, collection records, or payloads to external APIs. The critical decision: use a function for programmatic control or a workflow for visual orchestration.

## Pattern

### Decision: Function vs Workflow

| Factor | Use Function | Use Workflow |
|--------|-------------|--------------|
| Output format | Custom CSV, JSON, transformed | CSV file or lookup table |
| Destination | Collections, API integrations, custom | Lookup files, downstream actions |
| Query complexity | Dynamic queries, multiple repos | Single Event Query action |
| Processing | Transform/filter before export | Direct pipe to next action |

### Function-Based (FoundryLogScale SDK)

1. **Import FoundryLogScale** from `falconpy` and declare its scopes (see Gotchas).
2. **Choose sync or async** based on expected result size.
3. **Convert to CSV** using Python's `csv.DictWriter` with `extrasaction='ignore'`.
4. **Clean up `/tmp` files** in a `finally` block — containers reuse `/tmp` across invocations.
5. **Send results** to lookup file, collection, or API integration.

### Workflow-Based (Event Query Action)

1. **Add Event Query action** with your LogScale query.
2. **Set "Output files only: false"** to preserve JSON results for downstream actions.
3. **Wire `file_csv` output** to Create Lookup File via `${query_action.file_csv}`.
4. **Or wire JSON results** to collection writes or API integration calls.

## Key Code

**Synchronous LogScale query (small results):**
```python
from falconpy import FoundryLogScale

def _first_resource(response, action):
    """Return resources[0], or raise with the API's own error when the request was rejected."""
    resources = response["body"].get("resources") or []
    if response["status_code"] != 200 or not resources:
        errors = response["body"].get("errors") or [{}]
        raise RuntimeError(f"{action} failed ({response['status_code']}): "
                           f"{errors[0].get('message', 'no resources returned')}")
    return resources[0]

def query_logscale_sync(query_string, repo="search-all", start="24h", end="now"):
    logscale = FoundryLogScale()
    response = logscale.execute_dynamic(mode="sync",
                                        repo_or_view=repo,
                                        search_query=query_string,
                                        start=start,
                                        end=end)
    return _first_resource(response, "search")["events"]
```

**Asynchronous LogScale query (large results):**
```python
import time
from falconpy import FoundryLogScale

def query_logscale_async(query_string, repo="search-all", page_size=1000):
    logscale = FoundryLogScale()

    # Start async job
    response = logscale.execute_dynamic(mode="async",
                                        repo_or_view=repo,
                                        search_query=query_string,
                                        start="7d",
                                        end="now")
    job_id = _first_resource(response, "search start")["job_status"]["job_id"]

    # Poll until complete; job_status_only drops the rows from each poll.
    # foundry-sample-scalable-rtr checks for "complete"; the Tech Hub post checks "completed".
    for _ in range(60):
        status = logscale.get_search_results(job_id=job_id, job_status_only=True)
        if _first_resource(status, "status check")["job_status"].get("status") in ("complete", "completed"):
            break
        time.sleep(2)
    else:
        raise TimeoutError(f"search job {job_id} did not finish")

    # Page through the results the way foundry-sample-scalable-rtr does: raise the offset by
    # what has been collected, de-duplicate by @id, and stop when a page adds nothing new.
    # The API ignores the limit once the offset passes the matched total, so a short page
    # isn't a reliable end marker.
    events = {}
    while True:
        page = logscale.get_search_results(job_id=job_id, limit=str(page_size), offset=str(len(events)))
        found = len(events)
        for event in _first_resource(page, "results page").get("events", []):
            events[event["@id"]] = event
        if len(events) == found:
            return list(events.values())
```

**CSV conversion with field filtering:**
```python
import csv, io

def results_to_csv(results, fields=None):
    if not results:
        return ""

    if fields is None:
        fields = list(results[0].keys())

    output = io.StringIO()
    writer = csv.DictWriter(output, fieldnames=fields, extrasaction='ignore')
    writer.writeheader()
    writer.writerows(results)
    return output.getvalue()
```

**Upload as lookup file:**
```python
import os
from falconpy import NGSIEM

def upload_lookup(csv_path, repo="search-all"):
    ngsiem = NGSIEM()
    try:
        response = ngsiem.upload_file(lookup_file=csv_path,
                                      repository=repo)
        return response["status_code"] == 200
    finally:
        os.remove(csv_path)  # Always clean up /tmp
```

**Store in collection:**
```python
import hashlib
import json
import os
from falconpy import CustomStorage


def _stable_key(record) -> str:
    # Python randomizes str hashes per process, so hash() would give a re-run new keys
    return hashlib.sha256(json.dumps(record, sort_keys=True).encode()).hexdigest()


def _app_headers() -> dict:
    app_id = os.environ.get("APP_ID")
    if app_id:
        return {"X-CS-APP-ID": app_id}
    return {}


def store_results(results, collection_name):
    custom_storage = CustomStorage(ext_headers=_app_headers())
    for record in results:
        custom_storage.PutObject(body=record,
                                 collection_name=collection_name,
                                 object_key=record.get("id") or _stable_key(record))
```

**Workflow: Event Query → Lookup File (CEL expression):**
```yaml
actions:
  QueryEvents:
    id: event_query_action_id
    properties:
      query: "#event_simpleName=ProcessRollup2 | select(ComputerName, FileName)"
      start: "-24h"
      end: "now"
  CreateLookup:
    id: create_lookup_file_action_id
    properties:
      file_csv: ${data['QueryEvents.file_csv']}
      filename: "process_export.csv"
      repository: "search-all"
```

## Gotchas

- **`extrasaction='ignore'`** is critical for CSV conversion. LogScale results contain metadata fields not in your fieldnames list — without this, `DictWriter` raises `ValueError`.
- **Clean up `/tmp` in `finally` blocks.** Foundry function containers persist `/tmp` across invocations. Leaked files cause disk pressure and stale data.
- **Large lookup files:** rebuilding and re-uploading a whole large file on every run is slow and memory-heavy. For large or growing exports, write only new or changed rows in bounded batches and merge them with `NGSIEM.update_lookup_file_entries()` (`update_mode="update"` with key columns), which needs `ngsiem-lookup-files:write`. Uploads are also rate limited to 5 per 30 seconds.
- **`mode="sync"` vs `mode="async"`:** Sync blocks until results return (fast for <10K events). Async returns a job ID for polling (required for large/slow queries).
- **Scope requirements:** `FoundryLogScale` needs `app-logs:write` for `execute_dynamic` and `app-logs:read` for `get_search_results`, as [foundry-sample-logscale](https://github.com/CrowdStrike/foundry-sample-logscale) declares. `humio-auth-proxy:read`, which the Tech Hub post names, covers the NGSIEM `/humio/` calls, so declaring only it gives a `403` from `execute_dynamic`. `NGSIEM.upload_file()` needs `humio-auth-proxy:write`, and `update_lookup_file_entries()` also needs `ngsiem-lookup-files:write`.
- **Workflow "Output files only":** If set to `true`, JSON result fields are empty — downstream actions can only use the CSV file. Set to `false` to preserve both.
- **Live enrichment after upload:** Use `| match(file="export.csv", field=ComputerName)` in LogScale queries to join lookup columns to matching events.
- **Collection writes are individual** — `PutObject` handles one record at a time. For bulk inserts, iterate. Consider batching in a function rather than doing one-per-workflow-step.
