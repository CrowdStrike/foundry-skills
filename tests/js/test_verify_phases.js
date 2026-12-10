// Unit tests for scripts/verify-phases.js: the verdicts it draws from the console's responses.
// Run with: node --test tests/js/
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const { runInNewContext } = require('node:vm');

const SCRIPT = path.join(__dirname, '..', '..', 'scripts', 'verify-phases.js');
const install = runInNewContext(`(${readFileSync(SCRIPT, 'utf8')})`);

async function load(page = {}) {
  await install(page);
  return page.__verify;
}

const APP_ID = '5a4c030fd91b4757a025544a70904a28';
const activity = (name, status, appId) => ({
  node_id: name,
  ui_status: status,
  activity: { name, ...(appId ? { app: { id: appId } } : {}) },
});

test('loading the script reports the phases it installs', async () => {
  const page = {};
  const message = await install(page);
  assert.equal(message, 'installed page.__verify.run; phases: app, install, ui, workflow, uninstall');
  assert.equal(typeof page.__verify.run, 'function');
});

test('an extension whose API call returned 200 with no errors passes', async () => {
  const { helpers } = await load();
  const v = helpers.extensionVerdict([{ status: 200, body: { errors: [], resources: [{}] } }]);
  assert.equal(v.ui, 'PASS');
});

test('an extension whose API call came back 207 with a 401 fails and names the error', async () => {
  const { helpers } = await load();
  const v = helpers.extensionVerdict([{
    status: 207,
    body: { errors: [{ code: 401, message: 'received invalid status code from plugin: 401' }] },
  }]);
  assert.equal(v.ui, 'FAIL');
  assert.match(v.note, /received invalid status code from plugin: 401/);
});

test('an extension that never called its API integration fails', async () => {
  const { helpers } = await load();
  const v = helpers.extensionVerdict([]);
  assert.equal(v.ui, 'FAIL');
  assert.match(v.note, /never called/);
});

test('the last API call decides the extension verdict, so a retry that succeeded passes', async () => {
  const { helpers } = await load();
  const v = helpers.extensionVerdict([
    { status: 500, body: { errors: [{ message: 'timeout' }] } },
    { status: 200, body: { errors: [] } },
  ]);
  assert.equal(v.ui, 'PASS');
});

test('an HTTP error with no error list still fails and reports the status', async () => {
  const { helpers } = await load();
  const v = helpers.extensionVerdict([{ status: 502, body: null }]);
  assert.equal(v.ui, 'FAIL');
  assert.match(v.note, /HTTP 502/);
});

for (const [status, done] of [
  ['Completed', true], ['Succeeded', true], ['Failed', true], ['Cancelled', true], ['Canceled', true],
  ['NonRecoverable', true], ['ActionRequired', true], ['Action required', true], ['Something new', true],
  ['In progress', false], ['Inprogress', false], ['Pending', false], ['Queued', false], ['Throttled', false],
  ['Retrying', false], ['', false], [undefined, false],
]) {
  test(`execution status ${JSON.stringify(status)} is ${done ? 'finished' : 'not finished'}`, async () => {
    const { helpers } = await load();
    assert.equal(helpers.finished(status), done);
  });
}

// The shape the executions API returned on a live run: "Succeeded" for the execution, and a skipped
// action from another app beside the API integration's completed one.
test('a succeeded execution whose API action completed passes', async () => {
  const { helpers } = await load();
  const v = helpers.workflowVerdict(
    { status: 'Succeeded' },
    [activity('Send email', 'Skipped'), activity('listUsers', 'Completed', APP_ID), activity('Print data', 'Completed')],
    APP_ID,
  );
  assert.equal(v.workflow, 'PASS');
  assert.match(v.note, /execution Succeeded/);
});

test('a completed execution whose API action completed passes', async () => {
  const { helpers } = await load();
  const v = helpers.workflowVerdict(
    { status: 'Completed' },
    [activity('listUsers', 'Completed', APP_ID), activity('Print data', 'Completed')],
    APP_ID,
  );
  assert.equal(v.workflow, 'PASS');
  assert.match(v.note, /listUsers: Completed/);
});

test('a completed execution whose API action failed fails and names the action', async () => {
  const { helpers } = await load();
  const v = helpers.workflowVerdict(
    { status: 'Completed' },
    [activity('listUsers', 'Failed', APP_ID), activity('Print data', 'Completed')],
    APP_ID,
  );
  assert.equal(v.workflow, 'FAIL');
  assert.match(v.note, /listUsers did not complete/);
});

test('a failed execution fails', async () => {
  const { helpers } = await load();
  const v = helpers.workflowVerdict({ status: 'Failed' }, [activity('listUsers', 'Failed', APP_ID)], APP_ID);
  assert.equal(v.workflow, 'FAIL');
  assert.match(v.note, /execution Failed/);
});

// Live: a run ends Completed when a failed action continues on error.
test('a completed execution with a failed action from another app still fails', async () => {
  const { helpers } = await load();
  const v = helpers.workflowVerdict(
    { status: 'Completed' },
    [activity('listUsers', 'Completed', APP_ID), activity('Revoke sessions', 'Failed', 'other-app')],
    APP_ID,
  );
  assert.equal(v.workflow, 'FAIL');
  assert.match(v.note, /Revoke sessions did not complete/);
});

test('an execution waiting for a person fails and says so', async () => {
  const { helpers } = await load();
  const v = helpers.workflowVerdict({ status: 'ActionRequired' }, [activity('listUsers', 'Completed', APP_ID)], APP_ID);
  assert.equal(v.workflow, 'FAIL');
  assert.match(v.note, /waiting for a person/);
});

test('an unknown execution status fails and reports the raw value', async () => {
  const { helpers } = await load();
  const v = helpers.workflowVerdict({ status: 'Something new' }, [activity('listUsers', 'Completed', APP_ID)], APP_ID);
  assert.equal(v.workflow, 'FAIL');
  assert.match(v.note, /unknown execution status "Something new"/);
});

test('a skipped action from this app fails', async () => {
  const { helpers } = await load();
  const v = helpers.workflowVerdict({ status: 'Succeeded' }, [activity('listUsers', 'Skipped', APP_ID)], APP_ID);
  assert.equal(v.workflow, 'FAIL');
  assert.match(v.note, /listUsers did not complete/);
});

test('an execution still in progress at the time limit fails', async () => {
  const { helpers } = await load();
  const v = helpers.workflowVerdict({ status: 'In progress' }, [], APP_ID);
  assert.equal(v.workflow, 'FAIL');
  assert.match(v.note, /still In progress/);
});

test('a completed execution with no action from this app fails', async () => {
  const { helpers } = await load();
  const v = helpers.workflowVerdict(
    { status: 'Completed' },
    [activity('listUsers', 'Completed', 'ffffffffffffffffffffffffffffffff'), activity('Print data', 'Completed')],
    APP_ID,
  );
  assert.equal(v.workflow, 'FAIL');
  assert.match(v.note, /no action from this app/);
});

test('no execution record fails', async () => {
  const { helpers } = await load();
  assert.equal(helpers.workflowVerdict(null, [], APP_ID).workflow, 'FAIL');
});

test('an unknown phase is refused before touching the page', async () => {
  const { run } = await load();
  const r = await run({ phase: 'deploy', app: 'okta-users-run-1' });
  assert.equal(r.ok, false);
  assert.match(r.error, /unknown phase "deploy"/);
});

test('a phase without an app name is refused', async () => {
  const { run } = await load();
  const r = await run({ phase: 'install' });
  assert.equal(r.ok, false);
  assert.match(r.error, /pass the app name/);
});

// A fake page whose every locator times out, so any step that reaches the console fails.
function unreachablePage() {
  const fail = async () => { throw new Error('TimeoutError: locator timed out'); };
  const locator = () => new Proxy({}, { get: (_, k) => (k === 'first' || k === 'last' || k === 'filter' || k === 'nth' ? locator : fail) });
  return {
    context: () => ({ on() {}, off() {} }),
    getByRole: locator, getByText: locator, locator,
    waitForResponse: fail, screenshot: async () => {}, keyboard: { press: async () => {} },
  };
}

test('when install fails, the app phase still tries to uninstall and reports both failures', async () => {
  const page = unreachablePage();
  const { run } = await load(page);
  const r = await run({ phase: 'app', app: 'okta-users-run-1', run: 1, extension: 'okta-users' });
  assert.equal(r.install, 'FAIL');
  assert.equal(r.uninstall, 'FAIL');
  assert.equal(r.ui, 'SKIP');
  assert.equal(r.workflow, 'SKIP');
  assert.match(r.notes, /install: TimeoutError/);
  assert.match(r.notes, /uninstall: TimeoutError/);
});
