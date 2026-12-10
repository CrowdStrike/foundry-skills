// Browser phases for verify-apps.sh (Playwright MCP).
//
// Load once per tab with browser_run_code_unsafe's `filename`. That stores page.__verify.run, so each app
// after that is a one-line call:
//   async (page) => page.__verify.run({ phase: 'app', app: 'okta-users-run-1', run: 1, extension: 'okta-users',
//                                       config: { name: 'Okta', domain: 'example.okta.com', apiKey: '...' } })
// Phases: app (install → ui → workflow → uninstall), install, ui, workflow, uninstall.
// Each step waits on the console's own API responses or on an element, never on a fixed sleep, and the result
// says what each response returned. Results use the field names in verify-result-schema.json.
async (page) => {
  // Execution and action statuses, by what they mean for the check. The API and the console use different
  // words ("Succeeded" vs "Completed"), so both are listed. Case and spaces are ignored.
  const STATES = {
    pass: ['completed', 'succeeded'],
    running: ['inprogress', 'pending', 'queued', 'executing', 'retrying', 'throttled'],
    fail: ['failed', 'canceled', 'cancelled', 'nonrecoverable'],
    blocked: ['actionrequired'],
    skipped: ['skipped'],
  };
  const state = (status) => {
    const k = String(status || '').toLowerCase().replace(/\s+/g, '');
    if (!k) return 'running'; // not listed yet
    return Object.keys(STATES).find((s) => STATES[s].includes(k)) || 'unknown';
  };

  // Verdicts from captured responses. Kept apart from the page code so tests can call them directly.
  const helpers = {
    // The extension's own call to its API integration: 200 with no errors means it got data.
    extensionVerdict(responses) {
      if (!responses.length) return { ui: 'FAIL', note: 'the extension never called its API integration' };
      const last = responses[responses.length - 1];
      const errors = (last.body && last.body.errors) || [];
      if (last.status === 200 && !errors.length) return { ui: 'PASS', note: 'the extension got a 200 from its API integration' };
      const why = errors.map((e) => e.message).filter(Boolean).join('; ') || `HTTP ${last.status}`;
      return { ui: 'FAIL', note: `the extension's API call failed: ${why}` };
    },
    state,
    // Whether to stop polling. An unknown status stops it too, so the verdict reports the raw value
    // instead of waiting out the time limit.
    finished(status) {
      return state(status) !== 'running';
    },
    // The workflow passes when the execution succeeded, this app's actions completed, and no action failed.
    // A run can end Completed with a failed action when that action continues on error.
    workflowVerdict(execution, activities, appId) {
      if (!execution) return { workflow: 'FAIL', note: 'no execution record' };
      const st = state(execution.status);
      const acts = activities || [];
      const actStatus = (a) => a.ui_status || a.status;
      const summary = acts.map((a) => `${(a.activity && a.activity.name) || a.node_id}: ${actStatus(a)}`).join(', ');
      if (st === 'running') return { workflow: 'FAIL', note: `the execution was still ${execution.status || 'not listed'} at the time limit` };
      if (st === 'blocked') return { workflow: 'FAIL', note: `the execution is waiting for a person (${execution.status}) (${summary})` };
      if (st === 'unknown') return { workflow: 'FAIL', note: `unknown execution status "${execution.status}" (${summary})` };
      if (st !== 'pass') return { workflow: 'FAIL', note: `execution ${execution.status} (${summary})` };
      const api = acts.filter((a) => a.activity && a.activity.app && (!appId || a.activity.app.id === appId));
      if (!api.length) return { workflow: 'FAIL', note: `the execution has no action from this app (${summary})` };
      const bad = acts.filter((a) => (api.includes(a) ? state(actStatus(a)) !== 'pass' : ['fail', 'unknown'].includes(state(actStatus(a)))));
      if (bad.length) return { workflow: 'FAIL', note: `${bad.map((a) => (a.activity && a.activity.name) || a.node_id).join(', ')} did not complete (${summary})` };
      return { workflow: 'PASS', note: `execution ${execution.status} (${summary})` };
    },
  };

  page.__verify = { helpers, run: async (args = {}) => {
    const t0 = Date.now();
    const log = [];
    const mark = (m) => log.push(`${((Date.now() - t0) / 1000).toFixed(1)}s ${m}`);
    const app = String(args.app || '');
    const result = { app_name: app, run: args.run || 0, install: 'FAIL', ui: 'SKIP', workflow: 'SKIP', uninstall: 'FAIL', notes: '' };
    const notes = [];
    const api = (path, method = 'POST', ms = 30000) => page.waitForResponse((r) => r.url().includes(path) && r.request().method() === method, { timeout: ms });
    const json = async (r) => r.json().catch(() => null);
    // An error's first line, without the "Error: " that String(e) adds.
    const why = (e) => String((e && e.message) || e).split('\n')[0];
    const shot = async (name) => { const p = `.playwright-mcp/verify-${app}-${name}.png`; await page.screenshot({ path: p }).catch(() => {}); return p; };
    // Menu → section → link. click() waits for each to be visible and enabled.
    const nav = async (section, link) => {
      await page.getByRole('button', { name: 'Menu', exact: true }).click();
      await page.getByRole('button', { name: section }).first().click();
      await page.getByRole('link', { name: link, exact: true }).first().click();
    };
    const openCatalogEntry = async () => {
      await nav(/^Foundry$/, 'App catalog');
      await page.getByRole('link', { name: app, exact: true }).click({ timeout: 30000 });
      // Exact text matches; a regex over getByText matched neither label on the live console.
      await page.getByText('Install now', { exact: true }).or(page.getByText('Installed', { exact: true })).first().waitFor({ timeout: 30000 });
    };

    const phases = {
      async install() {
        await openCatalogEntry();
        if (await page.getByText('Installed', { exact: true }).count()) { notes.push('install: already installed'); result.install = 'PASS'; return; }
        await page.getByText('Install now', { exact: true }).first().click();
        await page.getByRole('button', { name: 'Accept and continue' }).click({ timeout: 30000 });
        const cfg = args.config || {};
        // An app with several API integrations asks for one configuration per page, with "Next setting" between them.
        for (let i = 0; i < 5; i++) {
          await page.locator('input[name="name"]').waitFor({ timeout: 30000 });
          const fields = await page.locator('input:visible').evaluateAll((els) => els.map((e) => `${e.name}:${e.type}`).filter((s) => !s.startsWith(':')));
          mark(`install fields: ${fields.join(', ')}`);
          await page.locator('input[name="name"]').fill(cfg.name || 'Verify');
          for (const f of await page.locator('input[name^="params."]:visible').all()) await f.fill(cfg.domain || '');
          for (const f of await page.locator('input[type="password"]:visible').all()) await f.fill(cfg.apiKey || '');
          const next = page.getByRole('button', { name: /Next setting/i });
          if (await next.count() && await next.isEnabled()) { await next.click(); continue; }
          break;
        }
        const installed = api('/api2/foundry/entities/install/v1');
        await page.getByRole('button', { name: /Install app/ }).click({ timeout: 15000 });
        const resp = await installed;
        if (resp.status() !== 200) throw new Error(`install returned HTTP ${resp.status()}`);
        await page.getByText('Installed', { exact: true }).first().waitFor({ timeout: 120000 });
        mark('installed');
        result.install = 'PASS';
      },

      async ui() {
        const name = String(args.extension || '');
        if (!name) { result.ui = 'SKIP'; notes.push('ui: no extension in the manifest'); return; }
        // A just-installed extension can take a while to reach the socket, so reopen the detection a few times.
        let button = null;
        for (let attempt = 1; attempt <= 3 && !button; attempt++) {
          await nav(/^Endpoint security/, 'Endpoint detections');
          const row = page.locator('[data-test-selector="mega-slat-table__cell-processOnHostLabel"]').first();
          await row.waitFor({ timeout: 60000 });
          await row.click();
          const found = await page.waitForFunction(
            (n) => [...document.querySelectorAll('button[aria-expanded]')].some((b) => b.innerText.trim() === n),
            name, { timeout: 30000, polling: 250 },
          ).then(() => true, () => false);
          if (found) button = page.locator('button[aria-expanded]').filter({ hasText: new RegExp(`^\\s*${name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}\\s*$`) }).first();
          else mark(`extension ${name} not in the socket on attempt ${attempt}; retrying`);
        }
        if (!button) { result.ui = 'FAIL'; notes.push(`ui: extension "${name}" never appeared in the socket (${await shot('ui-missing')})`); return; }
        // The extension calls its API integration through /plugins/entities/execute when it opens.
        const pending = [];
        const onResp = (r) => {
          if (!r.url().includes('/api2/plugins/entities/execute') || r.request().method() !== 'POST') return;
          pending.push(json(r).then((body) => ({ status: r.status(), body })));
        };
        page.context().on('response', onResp);
        try {
          await button.scrollIntoViewIfNeeded();
          if (await button.getAttribute('aria-expanded') !== 'true') await button.click();
          await page.context().waitForEvent('response', { predicate: (r) => r.url().includes('/api2/plugins/entities/execute'), timeout: 45000 }).catch(() => {});
        } finally { page.context().off('response', onResp); }
        const calls = await Promise.all(pending);
        const frame = page.frames().find((f) => f.name() === 'portal');
        const text = frame ? (await frame.locator('body').innerText({ timeout: 5000 }).catch(() => '')).replace(/\s+/g, ' ').slice(0, 200) : '';
        const v = helpers.extensionVerdict(calls);
        result.ui = v.ui;
        notes.push(`ui: ${v.note}; extension shows "${text}"`);
        if (v.ui !== 'PASS') notes.push(`ui screenshot: ${await shot('ui')}`);
      },

      async workflow() {
        if (args.hasWorkflow === false) { result.workflow = 'SKIP'; notes.push('workflow: none in the manifest'); return; }
        await nav(/Fusion SOAR|Falcon Fusion/, 'Workflows');
        const row = page.getByRole('row').filter({ hasText: `App: ${app}` }).first();
        await row.waitFor({ timeout: 60000 });
        await row.getByRole('button', { name: 'Open menu' }).click();
        const execItem = page.getByText('Execute workflow', { exact: true }).first();
        if (!(await execItem.waitFor({ timeout: 10000 }).then(() => true, () => false))) { result.workflow = 'SKIP'; notes.push('workflow: no Execute workflow option (not on demand)'); return; }
        await execItem.click();
        const executed = api('/api2/workflows/entities/execute/v1');
        await page.getByRole('button', { name: 'Execute now' }).click({ timeout: 15000 });
        const er = await executed;
        const id = ((await json(er)) || {}).resources?.[0];
        if (er.status() !== 200 || !id) throw new Error(`execute returned HTTP ${er.status()} with no execution ID`);
        mark(`execution ${id} started`);
        // The row menu's Execution log opens the log, which lists executions with their status.
        // Reload it until this one finishes.
        await page.keyboard.press('Escape').catch(() => {});
        let listed = page.waitForResponse((r) => /\/api2\/workflows\/entities\/executions\/v1\?/.test(r.url()) && r.url().includes(id), { timeout: 30000 }).catch(() => null);
        await row.getByRole('button', { name: 'Open menu' }).click();
        await page.getByText('Execution log', { exact: true }).first().click();
        let execution = null;
        const deadline = Date.now() + (args.workflowTimeoutMs || 300000);
        for (let first = true; Date.now() < deadline; first = false) {
          if (!first) {
            listed = page.waitForResponse((r) => /\/api2\/workflows\/entities\/executions\/v1\?/.test(r.url()) && r.url().includes(id), { timeout: 30000 }).catch(() => null);
            await page.reload({ waitUntil: 'domcontentloaded' });
          }
          const r = await listed;
          execution = ((r && (await json(r))) || {}).resources?.find((x) => x.id === id) || execution;
          if (execution && helpers.finished(execution.status)) break;
          mark(`execution ${execution ? execution.status : 'not listed yet'}`);
          await page.waitForTimeout(10000);
        }
        let activities = [];
        if (execution && helpers.finished(execution.status)) {
          const summary = page.waitForResponse((r) => r.url().includes('/execution-summary/') && r.url().includes(id), { timeout: 20000 }).catch(() => null);
          await page.getByRole('row').filter({ hasText: `App: ${app}` }).first().getByText(app).first().click().catch(() => {});
          const s = await summary;
          activities = ((s && (await json(s))) || {}).resources?.[0]?.activities || [];
        }
        const v = helpers.workflowVerdict(execution, activities, args.appId);
        result.workflow = v.workflow;
        notes.push(`workflow: ${v.note}`);
      },

      async uninstall() {
        await openCatalogEntry();
        if (await page.getByText('Install now', { exact: true }).count()) { notes.push('uninstall: was not installed'); result.uninstall = 'PASS'; return; }
        await page.getByRole('button', { name: 'Open menu' }).first().click();
        await page.getByRole('menuitem', { name: 'Uninstall app' }).click();
        const removed = api('/api2/foundry/entities/uninstall/v1');
        await page.getByRole('button', { name: 'Uninstall', exact: true }).last().click({ timeout: 10000 });
        const r = await removed;
        if (r.status() !== 200) throw new Error(`uninstall returned HTTP ${r.status()}`);
        await page.getByText('Install now', { exact: true }).first().waitFor({ timeout: 90000 });
        mark('uninstalled');
        result.uninstall = 'PASS';
      },

      // The whole check for one app. Uninstall runs even when an earlier step fails.
      async app() {
        try { await phases.install(); } catch (e) { notes.push(`install: ${why(e)} (${await shot('install')})`); }
        if (result.install === 'PASS') {
          for (const step of ['ui', 'workflow']) {
            try { await phases[step](); } catch (e) { result[step] = 'FAIL'; notes.push(`${step}: ${why(e)} (${await shot(step)})`); }
          }
        }
        try { await phases.uninstall(); } catch (e) { notes.push(`uninstall: ${why(e)} (${await shot('uninstall')})`); }
      },
    };

    if (!phases[args.phase]) return { ok: false, error: `unknown phase "${args.phase}"; expected one of ${Object.keys(phases).join(', ')}` };
    if (!app) return { ok: false, error: 'pass the app name as app' };
    let error = null;
    try { await phases[args.phase](); } catch (e) { error = why(e); notes.push(`${args.phase}: ${error} (${await shot(args.phase)})`); }
    result.notes = notes.join(' | ');
    return { ok: !error, seconds: (Date.now() - t0) / 1000, ...result, log };
  } };
  return 'installed page.__verify.run; phases: app, install, ui, workflow, uninstall';
}
