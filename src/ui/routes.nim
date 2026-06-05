import std/[json, strutils]
import ../auth/tenant_context
import page_context

proc esc*(value: string): string =
  value.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")

proc field(node: JsonNode; key: string): string =
  if node.isNil or node.kind != JObject or not node.hasKey(key): "" else: node{key}.getStr

proc shell(title, body: string): string =
  """<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>""" & esc(title) & """ — Curtailment Planner</title><script defer src="https://unpkg.com/htmx.org@1.9.12"></script><script defer src="https://unpkg.com/htmx.org/dist/ext/json-enc.js"></script><style>:root{color-scheme:light;--ink:#142033;--muted:#5b6678;--line:#d8dee8;--risk:#9a3412;--ok:#166534;--focus:#1d4ed8}*{box-sizing:border-box}body{font:16px/1.5 system-ui,-apple-system,Segoe UI,sans-serif;margin:0;color:var(--ink);background:#eef2f7}a{color:#1d4ed8}.skip{position:absolute;left:-999px}.skip:focus{left:1rem;top:1rem;background:white;padding:.75rem;border:2px solid var(--focus)}header,main{max-width:1180px;margin:auto}header{padding:1rem;display:flex;gap:1rem;align-items:center;justify-content:space-between}nav a{margin-inline:.35rem}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:1rem}.card{background:white;border:1px solid var(--line);border-radius:14px;padding:1rem;box-shadow:0 1px 2px #0001}.badge{display:inline-flex;min-height:28px;align-items:center;padding:.2rem .6rem;border-radius:999px;border:1px solid currentColor}.risk{color:var(--risk)}.ok{color:var(--ok)}table{width:100%;border-collapse:collapse;background:white}th,td{border-bottom:1px solid var(--line);padding:.65rem;text-align:left;vertical-align:top}button,.button,input,select,textarea{min-height:44px;border:1px solid var(--line);border-radius:10px;padding:.55rem .8rem}label{display:block;margin:.5rem 0}button,.button{background:#172033;color:white;text-decoration:none;display:inline-flex;align-items:center;justify-content:center}button:disabled,.button[aria-disabled=true]{background:#64748b;cursor:not-allowed}button:focus,.button:focus,input:focus,select:focus,textarea:focus{outline:3px solid var(--focus);outline-offset:2px}.warning{border:2px solid #fed7aa;background:#fff7ed}.muted{color:var(--muted)}.stack{display:grid;gap:.65rem}@media(max-width:520px){header{display:block}nav a{display:inline-block;margin:.4rem .4rem .4rem 0}th,td{display:block;width:100%}}</style></head><body><a class="skip" href="#main">Skip to content</a><header><strong>Commercial Energy Curtailment Planner</strong><nav aria-label="Primary"><a href="/">Dashboard</a><a href="/imports">Imports</a><a href="/assets">Assets</a><a href="/tariffs">Tariffs</a></nav></header><main id="main">""" & body & """</main></body></html>"""

proc badge(value: string; risk = false): string =
  let cls = if risk: "badge risk" else: "badge ok"
  "<span class=\"" & cls & "\">" & esc(value) & "</span>"

proc jsonSummary(node: JsonNode): string =
  if node.isNil or node.kind == JNull or (node.kind == JObject and node.len == 0): "—" else: esc($node)

proc actionList(actions: JsonNode; emptyText: string): string =
  if actions.kind != JArray or actions.len == 0: return "<li>" & esc(emptyText) & "</li>"
  for item in actions: result.add("<li>" & jsonSummary(item) & "</li>")

proc planRows(model: DashboardUiContext): string =
  if model.latestPlans.kind != JArray or model.latestPlans.len == 0: return "<tr><td colspan=\"4\">No saved plans yet</td></tr>"
  for plan in model.latestPlans:
    result.add("<tr><td><a href=\"/plans/" & esc(plan.field("id")) & "\">" & esc(plan.field("id")) & "</a></td><td>" & badge(plan.field("status"), plan.field("status") in ["failed", "expired"]) & "</td><td>" & esc(plan.field("confidence_band")) & "</td><td>" & esc(plan.field("expires_at")) & "</td></tr>")

proc forecastCard(model: DashboardUiContext): string =
  let f = model.latestForecast
  let status = if f.kind == JObject and f.len > 0: f.field("status") else: "none"
  "<article class=\"card stack\"><h2>Latest forecast</h2><p>Status: " & badge(status, status != "ready") & "</p><p>Forecast at: " & esc(f.field("forecast_at")) & "</p><p>p10 / p50 / p90 bands are loaded from persisted forecast rows.</p><form class=\"stack\" hx-ext=\"json-enc\" hx-post=\"/api/forecasts\" hx-target=\"#dashboard-action-status\" hx-swap=\"innerHTML\"><h3>Run forecast</h3><label>Site ID <input name=\"site_id\" required></label><label>Window start <input name=\"window_start\" placeholder=\"2026-03-30T00:00:00Z\" required></label><label>Window end <input name=\"window_end\" placeholder=\"2026-03-31T00:00:00Z\" required></label><button type=\"submit\">Run forecast from selected site</button></form></article>"

proc renderDashboard*(ctx: TenantContext; model: DashboardUiContext): string =
  shell("Dashboard", """<section class="grid" aria-label="Current operating summary"><article class="card"><h1>Current peak risk</h1><p>""" & badge(model.currentPeakRisk, model.currentPeakRisk.contains("risk") or model.currentPeakRisk.contains("required")) & """</p><p class="muted">Risk indicator uses latest persisted forecast and tenant-scoped plans.</p><div id="dashboard-action-status" role="status" aria-live="polite"></div></article>""" & forecastCard(model) & """<article class="card stack"><h2>Latest plans</h2><p>Open a saved plan to inspect recommended actions, rejected actions, constraints, savings, risk, and expiry.</p><form class="stack" hx-ext="json-enc" hx-post="/api/plans" hx-target="#dashboard-action-status" hx-swap="innerHTML"><h3>Run plan</h3><label>Site ID <input name="site_id" required></label><label>Forecast ID <input name="forecast_id"></label><label>Confidence band <select name="confidence_band"><option value="p50">p50</option><option value="p90">p90</option><option value="p10">p10</option></select></label><button type="submit">Run plan after selecting site/forecast</button></form></article></section><section class="card"><h2>Saved plan states</h2><table><caption>Latest tenant plans</caption><thead><tr><th>Plan</th><th>Status</th><th>Band</th><th>Expires</th></tr></thead><tbody>""" & planRows(model) & """</tbody></table></section>""")

proc importRows(model: ImportsUiContext): string =
  if model.importReports.kind != JArray or model.importReports.len == 0: return "<tr><td colspan=\"5\">No import reports yet</td></tr>"
  for report in model.importReports:
    result.add("<tr><td>" & esc(report.field("import_type")) & "</td><td>" & esc(report.field("source_name")) & "</td><td>" & esc(report.field("status")) & "</td><td>" & esc(report.field("invalid_count")) & "</td><td>" & jsonSummary(report{"error_report"}) & "</td></tr>")

proc renderImports*(ctx: TenantContext; model: ImportsUiContext): string =
  shell("Imports", """<section class="card warning" role="note"><h1>Imports</h1><p>Uploads may include sensitive meter and facility operational data; files are stored locally/hosted for tenant-scoped planning and audit evidence.</p></section><section class="grid"><form class="card stack" hx-ext="json-enc" hx-post="/api/imports/readings" hx-target="#import-status" hx-swap="innerHTML"><h2>Upload readings</h2><label>Site ID <input name="site_id" required></label><label>Source name <input name="source_name" value="readings.csv" required></label><input type="hidden" name="format" value="csv"><label>Meter CSV or JSON <textarea name="content" rows="5" aria-describedby="reading-help" required></textarea></label><p id="reading-help">Valid rows import; invalid rows appear as line errors.</p><button type="submit">Upload and validate</button><div id="import-status" role="status" aria-live="polite"></div></form></section><section class="card"><h2>Line-error inspection</h2><table><caption>Latest validation errors</caption><thead><tr><th>Type</th><th>Source</th><th>Status</th><th>Invalid rows</th><th>Errors</th></tr></thead><tbody>""" & importRows(model) & """</tbody></table></section>""")

proc disabledAdvancedAdminControls(): string =
  "<button type=\"button\" disabled aria-disabled=\"true\">Edit endpoint pending</button> <button type=\"button\" disabled aria-disabled=\"true\">Activate endpoint pending</button> <button type=\"button\" disabled aria-disabled=\"true\">Retire endpoint pending</button>"

proc assetRows(assets: JsonNode; admin: bool): string =
  if assets.kind != JArray or assets.len == 0: return "<tr><td colspan=\"4\">No assets yet</td></tr>"
  for asset in assets:
    let controls = if admin: disabledAdvancedAdminControls() else: "<button disabled aria-disabled=\"true\">Admin required</button>"
    result.add("<tr><td>" & esc(asset.field("name")) & "</td><td>" & esc(asset.field("asset_type")) & "</td><td>" & jsonSummary(asset{"constraints"}) & "</td><td>" & controls & "</td></tr>")

proc tariffRows(tariffs: JsonNode; admin: bool): string =
  if tariffs.kind != JArray or tariffs.len == 0: return "<tr><td colspan=\"4\">No tariffs yet</td></tr>"
  for tariff in tariffs:
    let controls = if admin: disabledAdvancedAdminControls() else: "<button disabled aria-disabled=\"true\">Admin required</button>"
    result.add("<tr><td>" & esc(tariff.field("name")) & "</td><td>" & esc(tariff.field("tariff_type")) & "</td><td>" & badge(tariff.field("status"), tariff.field("status") != "active") & "</td><td>" & controls & "</td></tr>")

proc adminCreatePanel(kind: string; admin: bool): string =
  if not admin:
    return "<section class=\"card warning\" role=\"alert\"><h2>Permission denied</h2><p>This admin only screen is read-only unless your tenant role is admin.</p><button disabled aria-disabled=\"true\">Create " & esc(kind) & "</button></section>"
  if kind == "asset":
    return "<section class=\"card\"><h2>Create asset</h2><form class=\"stack\" hx-ext=\"json-enc\" hx-post=\"/api/assets\" hx-target=\"#admin-status\" hx-swap=\"innerHTML\"><label>Site ID <input name=\"site_id\" required></label><label>Asset type <select name=\"asset_type\"><option value=\"building_load\">building_load</option><option value=\"battery\">battery</option><option value=\"solar\">solar</option><option value=\"flexible_process\">flexible_process</option></select></label><label>Name <input name=\"name\" required></label><button type=\"submit\">Create asset</button></form><div id=\"admin-status\" role=\"status\" aria-live=\"polite\"></div></section>"
  "<section class=\"card\"><h2>Create draft tariff</h2><form class=\"stack\" hx-ext=\"json-enc\" hx-post=\"/api/imports/tariffs\" hx-target=\"#admin-status\" hx-swap=\"innerHTML\"><label>Site ID <input name=\"site_id\" required></label><label>Source name <input name=\"source_name\" value=\"tariff-ui.json\" required></label><label>Tariff JSON rows <textarea name=\"content\" rows=\"5\" required></textarea></label><button type=\"submit\">Create draft tariff</button></form><div id=\"admin-status\" role=\"status\" aria-live=\"polite\"></div></section>"

proc isAdmin(ctx: TenantContext): bool =
  if ctx.hasRole([trAdmin]): return true
  false

proc renderAssets*(ctx: TenantContext; model: AdminUiContext): string =
  let admin = isAdmin(ctx)
  shell("Assets", adminCreatePanel("asset", admin) & "<section class=\"card\"><h1>Assets</h1><table><caption>Asset administration</caption><thead><tr><th>Asset</th><th>Type</th><th>Constraints</th><th>Actions</th></tr></thead><tbody>" & assetRows(model.assets, admin) & "</tbody></table></section>")

proc renderTariffs*(ctx: TenantContext; model: AdminUiContext): string =
  let admin = isAdmin(ctx)
  shell("Tariffs", adminCreatePanel("tariff", admin) & "<section class=\"card\"><h1>Tariffs</h1><table><caption>Tariff administration</caption><thead><tr><th>Tariff</th><th>Type</th><th>Status</th><th>Actions</th></tr></thead><tbody>" & tariffRows(model.tariffs, admin) & "</tbody></table></section>")

proc renderPlanDetail*(ctx: TenantContext; planId: string; model: PlanUiContext): string =
  let plan = model.plan
  shell("Plan " & planId, """<section class="card"><h1>Plan detail</h1><p>Confidence band: """ & esc(plan.field("confidence_band")) & " — Status: " & badge(plan.field("status"), plan.field("status") in ["failed", "expired"]) & """</p><p>Expected savings, comfort risk, battery-cycle impact, expiry, and status are taken from the saved curtailment plan snapshot.</p></section><section class="grid"><article class="card"><h2>Recommended actions</h2><p class="muted">recommended actions come from the saved plan_actions snapshot.</p><ul>""" & actionList(plan{"plan_actions"}, "No recommended actions") & """</ul></article><article class="card"><h2>Rejected actions</h2><p class="muted">rejected actions disclose physical, tariff, and stale-forecast reasons.</p><ul>""" & actionList(plan{"rejected_actions"}, "No rejected actions") & """</ul></article><article class="card"><h2>Binding constraints</h2><p class="muted">binding constraints are loaded from the saved risk summary.</p><p>""" & jsonSummary(plan{"risk_summary"}) & """</p></article></section><section class="card"><h2>Decision controls and exports</h2><p class="muted">Accept/reject/modify is disabled until the Phase 2 decision endpoint lands; exports use the plan-specific JSON endpoint.</p><button disabled aria-disabled="true">Accept</button> <button disabled aria-disabled="true">Reject</button> <button disabled aria-disabled="true">Modify</button> <a class="button" href=""" & "/api/plans/" & esc(planId) & """" download>Export JSON</a></section>""")

proc renderAuthRequired*(): string =
  shell("Authentication required", "<section class=\"card warning\" role=\"alert\"><h1>Authentication required</h1><p>Sign in with a tenant JWT before opening the operations dashboard, imports, assets, tariffs, or plan detail screens.</p></section>")

proc renderNotFound*(): string = shell("Not found", "<section class=\"card\"><h1>Page not found</h1></section>")
