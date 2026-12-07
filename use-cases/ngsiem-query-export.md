---
name: ngsiem-query-export
description: Export Next-Gen SIEM query results to CSV using the NGSIEM search API in functions or Event Query in workflows
source: https://www.crowdstrike.com/tech-hub/ng-siem/exporting-falcon-next-gen-siem-query-results-to-csv-with-falcon-foundry/
skills: [functions-falcon-api, functions-development, workflows-development, collections-development]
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

### Function-Based (NGSIEM search API)

1. **Query with FalconPy's `NGSIEM`**: `start_search` on `repository="search-all"`, then poll `get_search_status`. Put `#repo=<name>` in the query to narrow it (for example `#repo=fusion` for workflow executions). Declare `humio-auth-proxy:read`.
2. **Check each response's `status_code`** before reading it, and stop polling after a timeout.
3. **Convert to CSV** using Python's `csv.DictWriter` with `extrasaction='ignore'`.
4. **Clean up `/tmp` files** in a `finally` block — containers reuse `/tmp` across invocations.
5. **Send results** to lookup file, collection, or API integration.

### Workflow-Based (Event Query Action)

1. **Add Event Query action** with your LogScale query.
2. **Set "Output files only: false"** to preserve JSON results for downstream actions.
3. **Wire `file_csv` output** to Create Lookup File via `${query_action.file_csv}`.
4. **Or wire JSON results** to collection writes or API integration calls.

## Key Code

**Query Falcon Next-Gen SIEM:**

Start a search job, then poll it until it's done. `functions-falcon-api` has the same pattern as `run_logscale_query`:

```python
import time
from falconpy import NGSIEM

def query_ngsiem(query_string, start="24h", max_wait=40):
    ngsiem = NGSIEM()
    payload = {"queryString": query_string, "start": start, "end": "now", "isLive": False}
    started = ngsiem.start_search(repository="search-all", search=payload)
    if started["status_code"] >= 300:
        detail = started.get("resources", started.get("body"))
        raise RuntimeError(f"start_search failed ({started['status_code']}): {detail}")
    job_id = started["resources"]["id"]      # start_search returns "resources"

    for _ in range(int(max_wait / 1.5)):
        time.sleep(1.5)
        status = ngsiem.get_search_status(repository="search-all", id=job_id)
        if status["status_code"] >= 300:
            raise RuntimeError(f"get_search_status failed ({status['status_code']}): {status['body']}")
        if status["body"].get("done"):      # get_search_status returns "body"
            return status["body"].get("events", [])
    raise TimeoutError(f"search {job_id} did not finish in {max_wait}s")

events = query_ngsiem("#repo=fusion | groupBy(status)")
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
- **Use `NGSIEM`, not `FoundryLogScale`, for ad hoc queries.** `FoundryLogScale` (and foundry-js `falcon.logscale`) works on the app's own repository: ingesting, reading it back, and running the app's saved searches, as [foundry-sample-logscale](https://github.com/CrowdStrike/foundry-sample-logscale) does. Search `repository="search-all"` and narrow with `#repo=` in the query, because a specific repository name returns `403` inside Foundry.
- **Scope requirements:** `NGSIEM` searches need `humio-auth-proxy:read`. `NGSIEM.upload_file()` needs `humio-auth-proxy:write`, and `update_lookup_file_entries()` also needs `ngsiem-lookup-files:write`.
- **Workflow "Output files only":** If set to `true`, JSON result fields are empty — downstream actions can only use the CSV file. Set to `false` to preserve both.
- **Live enrichment after upload:** Use `| match(file="export.csv", field=ComputerName)` in LogScale queries to join lookup columns to matching events.
- **Collection writes are individual** — `PutObject` handles one record at a time. For bulk inserts, iterate. Consider batching in a function rather than doing one-per-workflow-step.
