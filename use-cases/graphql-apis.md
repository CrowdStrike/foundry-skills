---
name: graphql-apis
description: Integrate GraphQL APIs (Falcon Identity Protection, GitHub, Snyk) into Foundry apps using FalconPy or HTTP POST
source: https://www.crowdstrike.com/tech-hub/ng-siem/working-with-graphql-apis-in-falcon-foundry/
skills: [functions-development, functions-falcon-api]
capabilities: [function]
---

## When to Use

User wants to call a GraphQL API from a Foundry function — either a Falcon platform GraphQL endpoint (Identity Protection, Threat Graph) via FalconPy, or a third-party GraphQL API (GitHub, Snyk, Hasura) via HTTP POST. Also applies when the user asks about queries with fragments, variables, or nested response extraction.

## Pattern

### Falcon GraphQL APIs (FalconPy)

FalconPy service classes handle authentication automatically inside Foundry functions (zero-arg constructor):

```python
from crowdstrike.foundry.function import APIError, Function, Request, Response
from falconpy import IdentityProtection

func = Function.instance()

@func.handler(method="POST", path="/risky-users")
def on_post(request: Request) -> Response:
    idp = IdentityProtection()

    query = """
    {
        entities(types: ["user"], first: 10, sortKey: RISK_SCORE, sortOrder: DESCENDING) {
            nodes {
                primaryDisplayName
                riskScore
                riskFactors { type severity }
            }
        }
    }
    """

    response = idp.graphql(query=query)
    body = response["body"]
    # GraphQL can answer 200 with `errors` and `data: null`, so check `errors` as well as the status
    errors = body.get("errors")
    if response["status_code"] != 200 or errors:
        code = response["status_code"] if response["status_code"] != 200 else 400
        message = (errors or [{}])[0].get("message", f"HTTP {response['status_code']}")
        return Response(code=code, errors=[APIError(code=code, message=message)])
    # GraphQL results are under body.data, not body.resources
    return Response(body=body["data"]["entities"], code=200)

if __name__ == "__main__":
    func.run()
```

**Auth scopes needed:** `identity-graphql:write` for any GraphQL call (it has no read form), plus the data scopes the query reads, such as `identity-entities:read`. foundry-sample-idp-notifications declares both.

### Third-Party GraphQL APIs (HTTP POST)

For external GraphQL endpoints, use environment variables for credentials and standard HTTP POST:

```python
import os
import requests
from crowdstrike.foundry.function import Function, Request, Response

func = Function.instance()

@func.handler(method="POST", path="/github-alerts")
def on_post(request: Request) -> Response:
    token = os.environ.get("GITHUB_TOKEN")
    query = """
    query($owner: String!, $name: String!) {
        repository(owner: $owner, name: $name) {
            vulnerabilityAlerts(first: 10) {
                nodes { securityVulnerability { severity package { name } } }
            }
        }
    }
    """
    variables = {"owner": "CrowdStrike", "name": "foundry-skills"}

    response = requests.post(
        "https://api.github.com/graphql",
        json={"query": query, "variables": variables},
        headers={"Authorization": f"Bearer {token}"},
        timeout=30,
    )
    return Response(body=response.json(), code=response.status_code)

if __name__ == "__main__":
    func.run()
```

**Security warning:** Environment variables are visible to anyone with App Developer privileges who exports the app. For production use, prefer API integrations (platform-managed credentials) over raw env vars. See the credential management decision table in the functions skill.

### Key Differences from REST

| Aspect | REST | GraphQL |
|--------|------|---------|
| Request | GET/POST to different endpoints | POST to single endpoint with query body |
| Response shape | Fixed by the endpoint | Client specifies exactly what fields to return |
| Auth in Foundry | API integration (preferred) or env vars | FalconPy (Falcon APIs) or env vars (third-party) |
| Pagination | Offset/cursor in query params | Cursor in query variables (`after`, `first`) |

## Sample App

[foundry-sample-idp-notifications](https://github.com/CrowdStrike/foundry-sample-idp-notifications) — Queries Identity Protection GraphQL for risky users and timeline events, combines with REST methods from the same FalconPy service class.
