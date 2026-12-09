---
name: python-functions
description: Build Python serverless functions with FalconPy SDK, API integrations, and collection access
source: https://www.crowdstrike.com/tech-hub/ng-siem/dive-into-falcon-foundry-functions-with-python/
skills: [functions-development]
capabilities: [function]
---

## When to Use

User wants to create a Python function that processes data, calls Falcon APIs via FalconPy, invokes an API integration, or reads/writes collections. Also applies when adding handlers, shared utilities, logging, or unit tests to existing functions.

## Pattern

1. **Scaffold the function** with the Foundry CLI (always use `--no-prompt`):
   ```bash
   foundry functions create --name my-func --description "Does X" \
     --language python --handler-name my-handler --handler-path /my-path \
     --handler-method POST --wf-expose --no-prompt
   ```
   `--wf-expose` makes the handler a workflow action, available to the app's own workflows by default. Add `--wf-app-only-action=false` to offer it in customers' Falcon Fusion SOAR workflows as well.
2. **Add FalconPy** to `requirements.txt` (leave version unpinned):
   ```
   crowdstrike-falconpy
   ```
3. **Add auth scopes** for any Falcon APIs the function calls:
   ```bash
   foundry auth scopes add --scopes "devices:read" --no-prompt   # Hosts needs devices:read; see functions-falcon-api for the scope each class needs
   ```
4. **Implement the handler** in `functions/<name>/main.py` following the FDK pattern.
5. **Test locally** before deploying:
   ```bash
   cd functions/<name>
   python -m venv .venv && source .venv/bin/activate
   pip install -r requirements.txt
   python main.py            # starts on port 8081
   # In another terminal:
   http POST :8081 "body[key]=value" method=POST url=/my-path
   ```
6. **Add request/response schemas** if exposing to workflows (root must be `object`).
7. **Write unit tests** using `unittest.mock` to patch FalconPy classes.

## Key Code

**Basic handler structure:**
```python
from crowdstrike.foundry.function import Function, Request, Response, APIError
func = Function.instance()

@func.handler(method='POST', path='/my-path')
def on_post(request: Request) -> Response:
    if 'required_field' not in request.body:
        return Response(code=400,
            errors=[APIError(code=400, message='missing required_field')])
    return Response(body={'result': 'ok'}, code=200)

if __name__ == '__main__':
    func.run()
```

**Calling Falcon APIs with FalconPy (context auth in cloud, env auth locally):**
```python
from falconpy import Hosts
falcon = Hosts()  # auto-authenticates in cloud
response = falcon.get_device_details(ids=host_id)
```

**Calling an API integration from a function:**
```python
from falconpy import APIIntegrations
api = APIIntegrations()
response = api.execute_command_proxy(
    body={
        "resources": [{
            "definition_id": "IntegrationName",  # use manifest ID when running locally
            "operation_id": "POST__api_now_table_tablename",
            "request": {
                "json": payload,
                "params": {
                    "path": {"tableName": "incident"},
                    "header": {"Accept": "application/json"},
                },
            },
        }]
    }
)
if response["status_code"] >= 400:
    return Response(code=response["status_code"], errors=[APIError(code=response["status_code"], message=str(response["body"]))])
incident = response["body"]["result"]   # ServiceNow's own JSON, not wrapped in resources
```

The request goes in a `resources` list, but the proxy's reply doesn't come back in one: `response["body"]` is the vendor's JSON. The `resources[0].response_body` wrapper comes from the non-proxy `execute_command` and from foundry-js in a UI page, so reading it after `execute_command_proxy` fails on every call.

**Accessing collections from a function:**
```python
from falconpy import CustomStorage

custom_storage = CustomStorage()
# Write
custom_storage.PutObject(body=data,
                         collection_name="my_collection",
                         object_key=key)
# Read (returns bytes)
result = custom_storage.GetObject(collection_name="my_collection",
                                  object_key=key)
json_data = json.loads(result.decode("utf-8"))
```

**Handler with logging and config:**
```python
from logging import Logger
from typing import Dict, Optional

@func.handler(method="POST", path="/my-path")
def on_post(request: Request, _config: Optional[Dict[str, object]],
            logger: Logger) -> Response:
    logger.info(f"Processing request: {request.body}")
```

**Unit test pattern:**
```python
import importlib, unittest
from unittest.mock import patch, MagicMock

def mock_handler(*_args, **_kwargs):
    def identity(func): return func
    return identity

class FnTestCase(unittest.TestCase):
    def setUp(self):
        patcher = patch("crowdstrike.foundry.function.Function.handler",
                        new=mock_handler)
        self.addCleanup(patcher.stop)
        patcher.start()
        importlib.reload(main)

    @patch("main.Hosts")
    def test_success(self, mock_hosts_class):
        mock_instance = MagicMock()
        mock_hosts_class.return_value = mock_instance
        mock_instance.get_device_details.return_value = {
            "status_code": 200,
            "body": {"resources": [{"device_id": "abc"}]}
        }
        request = Request()
        request.body = {"host_id": "abc"}
        response = main.on_post(request)
        self.assertEqual(response.code, 200)
```

## Gotchas

- **API integration `definition_id`**: In the cloud, use the integration *name*. When running locally against a deployed app, use the manifest *ID* (hex string). Using the name locally returns a 404.
- **Collections need separate API credentials**: The Foundry CLI client ID/secret does not have Custom Storage scope. Create a new API client with Custom Storage read/write.
- **`X-CS-APP-ID` header**: Automatically set in cloud. For local testing, set `APP_ID` env var and add the header manually.
- **Shared utilities across functions**: `sys.path.append("../")` works with `python main.py` but NOT with `foundry functions run` (Docker) or in FaaS. Copy `utils.py` into each function directory before deploying.
- **Vendor rate limits**: A vendor rate limit comes back as `response["status_code"] == 429`. A function that calls a vendor once per indicator or alert should cache results for repeated values within a run, cap the lookups per run and leave the rest for the next run, and wait before retrying a 429: use `response["headers"]["Retry-After"]` when it's an integer, otherwise exponential backoff, and cap the total wait so retries finish inside the function's timeout. [foundry-sample-anomali-threatstream](https://github.com/CrowdStrike/foundry-sample-anomali-threatstream) does this in `_retry_after_seconds` (`functions/anomali-ioc-ingest/main.py`).
- **Function limits**: 1018 KB for request and response combined, 30 s timeout from `foundry functions create` (up to 900 s), 256 MB memory (up to 1 GB), 50 MB zipped package. The functions-development skill has the full table.
- **View function logs** in Next-Gen SIEM: `"#event_simpleName" = FunctionLogMessage | "fn_id" = {function ID}`
- **Invoke without HTTP server**: `python main.py --data ./test_payload.json`
