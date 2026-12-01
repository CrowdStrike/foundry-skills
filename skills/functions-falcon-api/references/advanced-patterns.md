# Advanced Falcon API Patterns Reference

> Parent skill: [functions-falcon-api](../SKILL.md)

## Retry with Exponential Backoff

Reusable retry decorator for Falcon API calls that handles transient failures:

```python
# functions/common/retry.py
import time
from functools import wraps
from typing import TypeVar, Callable

T = TypeVar('T')

def with_retry(
    max_retries: int = 3,
    backoff_factor: float = 1.0,
    retry_on_status: tuple = (429, 500, 502, 503, 504)
):
    """Decorator for API calls with exponential backoff retry."""
    def decorator(func: Callable[..., T]) -> Callable[..., T]:
        @wraps(func)
        def wrapper(*args, **kwargs) -> T:
            last_response = None

            for attempt in range(max_retries + 1):
                response = func(*args, **kwargs)
                status_code = response.get("status_code", 500)

                if status_code not in retry_on_status:
                    return response

                last_response = response

                if attempt < max_retries:
                    sleep_time = backoff_factor * (2 ** attempt)
                    time.sleep(sleep_time)

            return last_response

        return wrapper
    return decorator

# functions/alerts/main.py
from crowdstrike.foundry.function import Function, Request, Response
from falconpy import Alerts
from common.retry import with_retry

func = Function.instance()

@func.handler(method='GET', path='/api/alerts')
def get_alerts(request: Request, config, logger) -> Response:
    falcon = Alerts()

    @with_retry(max_retries=3)
    def query_with_retry():
        return falcon.query_alerts_v2(limit=50, sort="created_timestamp|desc")

    response = query_with_retry()

    if response["status_code"] != 200:
        return Response(body={"error": "Failed after retries"}, code=500)

    alert_ids = response.get("body", {}).get("resources", [])
    return Response(body={"alert_ids": alert_ids}, code=200)

if __name__ == '__main__':
    func.run()
```

## AgentWorks: route-to-method map

Every route below was verified from a deployed function:

| Route | FalconPy method |
|---|---|
| `GET /agentic-studio/queries/spans/v1` | `Spans().queries_spans_v1(filter=, sort=, limit=, offset=)` |
| `GET /agentic-studio/entities/spans/v1` | `Spans().entities_spans_v1(ids=)` |
| `GET /agentic-studio/queries/agent-versions/v1` | `AgentVersions().query_agent_versions_v1(...)` |
| `GET /agentic-studio/entities/agent-versions/v1` | `AgentVersions().get_agent_versions_v1(ids=)` |
| `GET /agentic-studio/queries/models/v1` | `Models().queries_models_v1(...)` |
| `GET /agentic-studio/entities/models/v1` | `Models().entities_models_v1(ids=)` |
| `POST /agentic-studio/entities/agent-invocations/v1` | `AgentInvocation().invoke_published_agent_external_v1(body=)` |
| `GET /agentic-studio/entities/agent-invocations/v3` | `AgentInvocation().get_agent_invocation_v3(id=)` (singular `id`) |
| `GET /agentic-studio/queries/agents/v2` | `Agents().query_studio_agents(filter=, sort=, limit=, offset=)` |
| `GET /agentic-studio/entities/agents/v2` | `Agents().get_studio_agents(ids=)` |

## AgentWorks spans: attributing executions to an agent

Every `aw_agent` root span carries the agent's ID in the `aw_agent.id` attribute, and FQL filters on it. Verified against a live CID (2026-09-23) by looking up the `aw_agent.id` of a span and getting back the agent the span names:

```python
from falconpy import Spans

spans = Spans()  # inside the handler, like every FalconPy client
flt = f"attributes.aw_agent.id:'{agent_id}'+span_type:'aw_agent'"
response = spans.queries_spans_v1(filter=flt, sort="start_time|desc", limit=3)
# response["body"]["meta"]["pagination"]["total"] is the agent's execution count
```

- **The key is `aw_agent.id`, not `aw_agent.agent_id`.** A filter on the wrong key (`attributes.aw_agent.agent_id:'...'`) silently returns zero results, not an error, which reads as "this agent never ran".
- Other attributes on the root span: `aw_agent.invocation_id`, `aw_agent.definition.name`, `.model`, `.tools`, `.system_prompt`, `.knowledge_base_ids`, `aw_agent.input`, `aw_agent.submitted_from.*`, and `cost.reserved_credit_cents`. The span's own `name` is always `Agent request`, so filtering on `name` does not find an agent.
- **There is no version ID on the span**, so executions cannot be counted per agent *version*.
- **Run status is on a child span.** `aw_agent.invocation_status` lives on the `aw_agent_response` span of the same trace, not on the root; look it up with `trace_id:'<trace_id>'+span_type:'aw_agent_response'`. A root span without one is still running.
- **Don't match on `aw_agent.definition.name`.** Agent names are not unique per CID (unlike Foundry apps and workflows; a real CID had two distinct agents both named "SOC Daily Briefing Agent"), so a name match can merge two agents' runs.
- There is **no endpoint to list invocations by agent**. `AgentInvocation().invoke_published_agent_external_v1(body=...)` returns an id and an `ai_trace_id`; poll the id with `get_agent_invocation_v3(id=...)`. To observe a run's spans, query `trace_id:'<ai_trace_id>'`.

## AgentWorks: finding your app's own agents by name

A function that invokes agents its app ships (a judge, a classifier) usually has to resolve them by name, since the manifest's `ai.agents[].id` is the Foundry artifact ID, not the AgentWorks agent ID. Two things make a plain name lookup wrong, both verified in a live CID (2026-09-23):

- **The versions query returns deleted agents.** `AgentVersions().query_agent_versions_v1(filter="name:'<name>'+is_published:true")` still returns the published versions of agents that were deleted, including the ones an earlier install of the same app left behind. Resolving by name then finds two agents per name, or picks a dead one.
- **The agent record says who owns it.** `/agentic-studio/entities/agents/v2` returns `is_deleted` and `attribution`, for example `{"origin": "foundry", "data": {"foundry_app_id": "<app id>"}}` on an agent a Falcon Foundry app deployed. The deleted leftovers carried the previous app's ID. Read it with `Agents().get_studio_agents(ids=agent_ids)`.

So hydrate each candidate's agent record and keep only `not is_deleted` and `attribution.origin == "foundry"`; refuse, rather than guess, if more than one survives. Matching `attribution.data.foundry_app_id` against your own app would be stricter still, but the Python FDK does not expose the function's app ID.

## Calling APIs from Worker Threads

FalconPy reads the Foundry token from a Python context variable, and only when a client is constructed. A plain worker thread has no token, so a client built there fails to authenticate. Build every client on the handler thread, then run each task in its own copy of the handler's context (one context can't be entered by two threads at once):

```python
import contextvars
from concurrent.futures import ThreadPoolExecutor
from falconpy import Alerts, Hosts

def collect(request, config, logger):
    hosts, alerts = Hosts(), Alerts()          # build on the handler thread
    tasks = [lambda: hosts.query_devices_by_filter(limit=1),
             lambda: alerts.query_alerts_v2(limit=1)]
    with ThreadPoolExecutor(max_workers=4) as pool:
        futures = [pool.submit(contextvars.copy_context().run, t) for t in tasks]
        return [f.result() for f in futures]
```

The function runtime is a single-threaded HTTP server, so threads help only while calls wait on the network: collecting 12 sources with 4 workers took 31 s against 107 s one after another. Keep at most about 3 Next-Gen SIEM search jobs open at once (a shared semaphore held for the life of each job), and retry a `429` once after its `Retry-After`. Before releasing threaded code, `exec` the deployed pre-release and check every task's result, because only the platform runtime shows whether the token reaches it.

## Listing on a Shared CID

Offset paging over a list other people keep changing skips and repeats items. Paging about 1,000 AgentWorks tools intermittently lost 25 of them, and agents behaved the same.

- Filter to a stable subset and sort explicitly. For tools, FQL `category:!'agents'` sorted by `id`. The default sort direction differs between endpoints (Cases and agents disagree), so never rely on it for "the newest N".
- Take counts from a `limit=1` call's `meta.pagination.total`, and never use a first call's total as the loop bound.
- `QueryAgentsV2` ignores the direction of a `created_at` sort. Use `active_version.created_at|desc`, and `active_version.is_published:true` for an exact published count.

## Workflows API Under the App Identity

The Workflows search APIs (definitions, executions, activities, triggers) answer `400` `unsupported workflow artifact operation` to a function running as the installed app, while an API client gets `200` for the same call. Adding the app ID header doesn't help. Read run history from the Fusion execution logs in Next-Gen SIEM (`#repo=fusion`) instead. `Workflows.execute` on a workflow outside the app returns `404` `no workflow artifact found`, by `name` or by `definition_id`; the app can only start its own workflows. A `404` `no app artifacts found of type SYSTEM_WORKFLOW`, seen from `search_definitions`, means the same thing. A UI page runs with the user's session, so it can read one execution with foundry-js `getEntitiesExecutionResultsV1` under `workflow:read` (see `ui-development`).

## Counter-Rationalizations Table

| Your Excuse | Reality |
|-------------|---------|
| "I need to set up OAuth manually" | Auth is completely automatic inside FDK handlers |
| "I should write a credential wrapper" | Wrappers break context auth and add no value |
| "I can use requests directly" | SDKs handle auth, retries, pagination, and region discovery |
| "Region configuration is required" | SDKs auto-discover the correct region from platform context |
| "I'll handle errors generically" | Specific error handling enables proper user feedback |
| "Mocking is extra work" | Real API calls in tests are slow, flaky, and quota-consuming |
| "I can skip the FDK handler pattern" | Handler pattern is required for automatic auth injection |
| "I'll use the Detects class for detection queries" | The Detects API is deprecated (405 errors). Use `Alerts()` with `query_alerts_v2` — filter by `product:'epp'` to scope to endpoint detections |

## Multi-API Enrichment

Combine `Hosts` and `Alerts` in a single handler to build host context. Each API follows the same query-then-get-details shape:

```python
@func.handler(method='POST', path='/api/enrich')
def enrich_host_context(request: Request, config, logger) -> Response:
    hosts_api = Hosts()
    alerts_api = Alerts()

    hostname = request.body.get("hostname")
    if not hostname:
        return Response(body={"error": "Hostname required"}, code=400)

    # Get host
    host_query = hosts_api.query_devices_by_filter(filter=f"hostname:'{hostname}'")
    host_ids = host_query.get("body", {}).get("resources", [])
    if not host_ids:
        return Response(body={"error": "Host not found"}, code=404)

    host = hosts_api.get_device_details(ids=host_ids).get("body", {}).get("resources", [{}])[0]

    # Get detections (via Alerts API with product filter)
    detection_ids = alerts_api.query_alerts_v2(filter=f"device.hostname:'{hostname}'+product:'epp'", limit=10).get("body", {}).get("resources", [])
    detections = alerts_api.get_alerts_v2(composite_ids=detection_ids).get("body", {}).get("resources", []) if detection_ids else []

    # Get all alerts (includes detections + cases)
    alert_ids = alerts_api.query_alerts_v2(filter=f"device.hostname:'{hostname}'", limit=10).get("body", {}).get("resources", [])
    alerts = alerts_api.get_alerts_v2(composite_ids=alert_ids).get("body", {}).get("resources", []) if alert_ids else []

    return Response(body={"host": host, "detections": detections, "alerts": alerts}, code=200)
```
