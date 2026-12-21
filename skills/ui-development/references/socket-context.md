# Socket Context Data

Each socket hands the extension the record it sits next to. The console spreads that object over the top level of `falcon.data`, next to `user`, `theme`, `cid`, and the other `LocalData` fields. It sends it again in every `data` event, so read it with `falcon.events.on('data', …)` as well as on load. The object's top-level key depends on the socket, so a field is never directly on `falcon.data`. Read `falcon.data.case.status`, for example, not `falcon.data.status`.

| Socket ID | Where the record is | Schema |
|-----------|---------------------|--------|
| `activity.detections.details` | `falcon.data.detection`, with its ID in `falcon.data.detectionId` | [activity.detections.details.json](socket-schemas/activity.detections.details.json) |
| `identity.detections.details` | `falcon.data.detection` | None published |
| `hosts.host.panel` | Top level of `falcon.data` (`falcon.data.device_id`, `falcon.data.hostname`) | [hosts.host.panel.json](socket-schemas/hosts.host.panel.json) |
| `xdr.cases.panel` | `falcon.data.case` | [case.json](socket-schemas/case.json) |
| `xdr.cases.details` | `falcon.data.case` | [case.json](socket-schemas/case.json) |
| `ngsiem.workbench.details` | `falcon.data.case` | [case.json](socket-schemas/case.json) |
| `automated-leads.leads.details` | Top level of `falcon.data` (`falcon.data.lead_id`, `falcon.data.score`) | [automated-leads.leads.details.json](socket-schemas/automated-leads.leads.details.json) |
| `workflows.executions.execution.details` | `falcon.data.execution`. Also has `initialExecutionActions`, `initialExecutionSubModels`, `iterationInfo`, and `isNested` | [workflows.executions.execution.details.json](socket-schemas/workflows.executions.execution.details.json) |

Each schema describes the record itself, not `falcon.data`. They come from the Foundry team's socket locations page and list the fields the console usually includes. They aren't a contract: none marks a field `required`, and a record can leave out a field or set it to `null`. Check for a field before you use it.

`ngsiem.workbench.details` passes the case, not the clicked graph node. It has carried case data since June 2026. Older notes that describe it as detection data are out of date.

## Reading the record

```ts
const caseRecord = falcon.data?.case as { id: string; name?: string; status?: string } | undefined;

falcon.events.on('data', (data: Record<string, unknown>) => {
  const next = data.case as typeof caseRecord;
  // re-render when the user opens another case
});
```

For a field the schema doesn't list, log `falcon.data` from the extension in its socket and look at what arrives.
