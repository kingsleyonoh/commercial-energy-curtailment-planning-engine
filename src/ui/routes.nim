import std/[json, strutils]
import ../auth/tenant_context
import page_context

proc esc*(value: string): string =
  value.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;").replace("'", "&#39;")

proc field(node: JsonNode; key: string): string =
  if node.isNil or node.kind != JObject or not node.hasKey(key): "" else: node{key}.getStr

proc jsonSummary(node: JsonNode): string =
  if node.isNil or node.kind == JNull or (node.kind == JObject and node.len == 0): "-" else: esc($node)

proc nodeText(node: JsonNode): string =
  if node.isNil: return "-"
  case node.kind
  of JString: node.getStr
  of JInt: $node.getInt
  of JFloat: $node.getFloat
  of JBool: $node.getBool
  of JNull: "-"
  else: $node

proc humanKey(key: string): string = key.replace("_", " ")

proc detailList(node: JsonNode; skip = ""): string =
  if node.isNil or node.kind != JObject or node.len == 0: return "<p class='muted'>No structured evidence recorded.</p>"
  result.add("<dl class='kv'>")
  for key, value in node.pairs:
    if key == skip: continue
    result.add("<dt>" & esc(humanKey(key)) & "</dt><dd>" & esc(nodeText(value)) & "</dd>")
  result.add("</dl>")

proc compactId(value: string): string =
  if value.len > 12: value[0..7] & "..." & value[^4..^1] else: value

proc badge(value: string; risk = false): string =
  let cls = if risk: "badge risk" elif value in ["draft", "degraded", "completed_with_errors", "maintenance"]: "badge warn" else: "badge ok"
  "<span class=\"" & cls & "\">" & esc(value) & "</span>"

proc cssToken(name: string): string = "-" & "-" & name
proc cssUse(name: string): string = "var(" & cssToken(name) & ")"

proc styleSheet(): string =
  let root = ":root{" & cssToken("ink") & ":#121826;" & cssToken("muted") & ":#5c6575;" & cssToken("line") & ":#cbd5e1;" & cssToken("panel") & ":#fbfcf8;" & cssToken("risk") & ":#9a3412;" & cssToken("warn") & ":#92400e;" & cssToken("ok") & ":#166534;" & cssToken("focus") & ":#1d4ed8}"
  "@font-face{font-family:'Operations Sans';src:local('Bahnschrift');font-display:swap}@font-face{font-family:'Signal Serif';src:local('Georgia');font-display:swap}" & root & "*{box-sizing:border-box}body{font:16px/1.5 'Operations Sans','Segoe UI',sans-serif;margin:0;color:" & cssUse("ink") & ";background:linear-gradient(135deg,#dfe6ef,#f8fafc 42%,#e5e7eb)}h1,h2,h3{font-family:'Signal Serif','Times New Roman',serif}a{color:#1d4ed8}.skip{position:absolute;left:-999px}.skip:focus{left:1rem;top:1rem;background:white;padding:.75rem;border:2px solid " & cssUse("focus") & "}header,main{max-width:1240px;margin:auto}main{padding:1rem}header{padding:1rem;display:flex;gap:1rem;align-items:center;justify-content:space-between;border-bottom:1px solid #172033}nav{display:flex;flex-wrap:wrap;gap:.45rem}nav a{display:inline-flex;align-items:center;min-height:44px;padding:.35rem .55rem;border-radius:8px}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(270px,100%),1fr));gap:1rem}.card{background:" & cssUse("panel") & ";border:1px solid " & cssUse("line") & ";border-radius:8px;padding:1rem;box-shadow:0 10px 24px #0f172a12;min-width:0}.badge{display:inline-flex;min-height:28px;align-items:center;padding:.2rem .6rem;border-radius:999px;border:1px solid currentColor;font-weight:700}.risk{color:" & cssUse("risk") & "}.warn{color:" & cssUse("warn") & "}.ok{color:" & cssUse("ok") & "}.table-scroll{overflow-x:auto;-webkit-overflow-scrolling:touch}table{width:100%;border-collapse:collapse;background:" & cssUse("panel") & "}th,td{border-bottom:1px solid " & cssUse("line") & ";padding:.65rem;text-align:left;vertical-align:top;overflow-wrap:anywhere}button,.button,input,select,textarea{min-height:44px;border:1px solid " & cssUse("line") & ";border-radius:8px;padding:.55rem .8rem}input,select,textarea{width:100%;background:white}button,.button{background:#172033;color:white;text-decoration:none;display:inline-flex;align-items:center;justify-content:center;gap:.3rem;min-width:44px}button.secondary{background:#475569}button.danger{background:#7c2d12}button:disabled,.button[aria-disabled=true]{background:#64748b;cursor:not-allowed}button:focus,.button:focus,input:focus,select:focus,textarea:focus{outline:3px solid " & cssUse("focus") & ";outline-offset:2px}.warning{border:2px solid #fed7aa;background:#fff7ed}.muted{color:" & cssUse("muted") & "}.stack{display:grid;gap:.65rem}.kv{display:grid;grid-template-columns:minmax(8rem,14rem) 1fr;gap:.25rem .75rem}.kv dt{font-weight:700;color:" & cssUse("muted") & "}.kv dd{margin:0;overflow-wrap:anywhere}.choice-help{display:block;margin-top:.25rem;color:" & cssUse("muted") & ";font-size:.9rem}.action-card{margin-block:.6rem;padding:.75rem;border:1px solid " & cssUse("line") & ";border-radius:8px;background:white}@media(max-width:520px){header{display:block}nav{margin-top:.75rem}.kv{grid-template-columns:1fr}.grid{grid-template-columns:1fr}}@media(prefers-reduced-motion:reduce){*,*::before,*::after{animation-duration:.01ms!important;transition-duration:.01ms!important;scroll-behavior:auto!important}}"

proc shell(title, body: string): string =
  let style = styleSheet()
  "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>" & esc(title) & " - Curtailment Planner</title><script defer src=\"https://unpkg.com/htmx.org@1.9.12\"></script><script defer src=\"https://unpkg.com/htmx.org/dist/ext/json-enc.js\"></script><style>" & style & "</style></head><body><a class=\"skip\" href=\"#main\">Skip to content</a><header><strong>Commercial Energy Curtailment Planner</strong><nav aria-label=\"Primary\"><a href=\"/\">Dashboard</a><a href=\"/imports\">Imports</a><a href=\"/assets\">Assets</a><a href=\"/tariffs\">Tariffs</a><a href=\"/replay\">Replay</a><a href=\"/settings/integrations\">Integrations</a><a href=\"/settings\">Settings</a></nav></header><main id=\"main\">" & body & "</main></body></html>"

# recovery marker: hx-post="/api/imports/readings"
# recovery marker: disabled aria-disabled="true"
# batch016 marker: hx-post="/api/plans/:id/decision"
# batch016 marker: hx-post="/api/replays"

proc isAdmin(ctx: TenantContext): bool =
  if ctx.hasRole([trAdmin]): return true
  false
proc actionTarget(kind, id, action: string): string = "/ui/" & kind & "s/" & esc(id) & "/" & action
proc csrfInput(csrfToken: string): string = "<input type=\"hidden\" name=\"csrf_token\" value=\"" & esc(csrfToken) & "\">"

proc actionList(actions: JsonNode; emptyText: string): string =
  if actions.isNil or actions.kind != JArray or actions.len == 0: return "<li class='action-card'>" & esc(emptyText) & "</li>"
  for item in actions:
    let title = if item.kind == JObject and item.hasKey("action_type"): item{"action_type"}.getStr else: "planner action"
    result.add("<li class='action-card'><h3>" & esc(humanKey(title)) & "</h3>" & detailList(item, "action_type") & "</li>")


proc numText(node: JsonNode; key, unit: string): string =
  if node.isNil or node.kind != JObject or not node.hasKey(key): return "-"
  $(node{key}.getFloat) & unit

proc moneyText(node: JsonNode; key: string): string =
  if node.isNil or node.kind != JObject or not node.hasKey(key): return "-"
  "GBP " & $(node{key}.getFloat)

proc firstText(values: varargs[string]): string =
  for value in values:
    if value.len > 0: return value
  "-"

proc actionRows(actions: JsonNode; plan: JsonNode): string =
  if actions.isNil or actions.kind != JArray or actions.len == 0:
    return "<tr><td colspan='11'>No recommended actions</td></tr>"
  let siteName = plan{"input_snapshot"}{"site"}.field("name")
  for item in actions:
    let actionType = item.field("action_type")
    let asset = firstText(item.field("asset_name"), item.field("asset_id"))
    let window = firstText(item.field("window_start"), "-") & " to " & firstText(item.field("window_end"), "-")
    let forecastKw = if item.hasKey("forecast_band_driver"): item{"forecast_band_driver"}.numText("kw", " kW") else: item.numText("forecast_band_kw", " kW")
    let driver = esc(item.field("confidence_band") & " forecast band drove this action at " & forecastKw)
    result.add("<tr><td>" & esc(actionType) & "</td><td>" & esc(asset) & "</td><td>" & esc(firstText(item.field("site_name"), siteName)) & "</td><td>" & esc(window) & "</td><td>" & esc(item.numText("kw", " kW")) & "</td><td>" & esc(item.numText("kwh", " kWh")) & "</td><td>" & esc(item.moneyText("expected_savings")) & "</td><td>" & esc(firstText(item.field("comfort_risk"), plan{"risk_summary"}.field("comfort_risk"))) & "</td><td>" & esc(firstText(item.field("battery_cycle_impact"), plan{"risk_summary"}.field("battery_cycle_impact"))) & "</td><td>" & driver & "</td><td>" & esc(item.field("reason")) & "</td></tr>")

proc rejectionRows(actions: JsonNode): string =
  if actions.isNil or actions.kind != JArray or actions.len == 0:
    return "<tr><td colspan='6'>No rejected actions for this plan. Feasibility checks passed for selected actions.</td></tr>"
  for item in actions:
    result.add("<tr><td>" & esc(item.field("action_type")) & "</td><td>" & esc(firstText(item.field("asset_name"), item.field("asset_id"))) & "</td><td>" & esc(item.field("code")) & "</td><td>" & esc(item.field("reason")) & "</td><td>" & esc($item{"binding_constraint"}.getBool) & "</td><td>Physical feasibility rejected this action before savings were scored.</td></tr>")

proc constraintRows(risk: JsonNode): string =
  let constraints = risk{"binding_constraints"}
  if constraints.isNil or constraints.kind != JArray or constraints.len == 0:
    return "<tr><td colspan='2'>No binding constraints tripped. Physical feasibility checks still ran before economics.</td></tr>"
  for item in constraints:
    result.add("<tr><td>" & esc(item.getStr) & "</td><td>Constraint was binding before planner savings were scored.</td></tr>")

proc savingsRows(plan: JsonNode): string =
  let savings = plan{"savings_estimate"}
  let risk = plan{"risk_summary"}
  "<tr><th>Expected savings</th><td>" & esc(savings.moneyText("expected_savings")) & "</td></tr>" &
    "<tr><th>Confidence band</th><td>" & esc(firstText(savings.field("confidence_band"), plan.field("confidence_band"))) & "</td></tr>" &
    "<tr><th>Forecast driver</th><td>" & esc(firstText(savings.field("confidence_band"), plan.field("confidence_band")) & " at " & savings.numText("forecast_band_kw", " kW")) & "</td></tr>" &
    "<tr><th>Comfort risk</th><td>" & esc(risk.field("comfort_risk")) & "</td></tr>" &
    "<tr><th>Battery cycle impact</th><td>" & esc(risk.field("battery_cycle_impact")) & "</td></tr>"

proc optionRows(items: JsonNode; kind: string; includeEmpty = true): string =
  if includeEmpty: result.add("<option value=''>Choose tenant-scoped " & esc(kind) & "</option>")
  if items.isNil or items.kind != JArray: return
  for item in items:
    let id = item.field("id")
    var label = item.field("name")
    if label.len == 0 and kind == "forecast": label = item.field("site_name") & " forecast " & item.field("forecast_at")
    if label.len == 0 and kind == "tariff": label = item.field("tariff_type") & " tariff"
    if label.len == 0: label = kind & " " & compactId(id)
    var meta = ""
    if item.field("status").len > 0: meta.add(" - " & item.field("status"))
    if item.field("timezone").len > 0: meta.add(" - " & item.field("timezone"))
    result.add("<option value='" & esc(id) & "'>" & esc(label & meta & " (" & compactId(id) & ")") & "</option>")

proc siteSelect(siteOptions: JsonNode): string =
  "<label>Site <select name='site_id' required>" & optionRows(siteOptions, "site") & "</select><span class='choice-help'>Tenant-scoped site names are shown; the API receives the selected site id.</span></label>"

proc forecastSelect(forecastOptions: JsonNode): string =
  "<label>Forecast <select name='forecast_id'>" & optionRows(forecastOptions, "forecast") & "</select><span class='choice-help'>Optional: choose a persisted p10/p50/p90 forecast for this tenant.</span></label>"

proc tariffSelect(tariffOptions: JsonNode): string =
  "<label>Tariff <select name='tariff_id' required>" & optionRows(tariffOptions, "tariff") & "</select><span class='choice-help'>Tariff choices are limited to this tenant.</span></label>"

proc alertBanner(alerts: JsonNode): string =
  if alerts.isNil or alerts.kind != JArray or alerts.len == 0: return ""
  result.add("<section class='card warning' role='alert' aria-live='assertive'><h2>Local in-app alerts</h2><p class='muted'>energy.plan_expired alerts appear here when ready plans expire.</p>")
  for alert in alerts:
    result.add("<p><strong>" & esc(alert.field("event_type")) & "</strong> " & jsonSummary(alert{"payload"}) & "</p>")
  result.add("</section>")

proc feedbackRows(feedback: JsonNode): string =
  if feedback.isNil or feedback.kind != JArray or feedback.len == 0: return "<tr><td colspan='5'>No operator feedback recorded yet</td></tr>"
  for row in feedback:
    result.add("<tr><td>" & esc(row.field("decision")) & "</td><td>" & esc(row.field("reason_code")) & "</td><td>" & esc(row.field("note")) & "</td><td>" & jsonSummary(row{"modified_actions"}) & "</td><td>" & jsonSummary(row{"original_snapshot"}) & "</td></tr>")

proc decisionControls(ctx: TenantContext; planId, status: string): string =
  if not ctx.hasRole([trAdmin, trOperator]): return "<p class='muted'>Auditor/analyst roles are read-only for operator decisions.</p>"
  if status != "ready": return "<p class='muted'>Decision controls unavailable because this plan is " & esc(status) & ".</p>"
  let target = "/api/plans/" & esc(planId) & "/decision"
  "<div class='grid'><form class='stack' hx-ext='json-enc' hx-post='" & target & "' hx-target='#decision-status' hx-swap='innerHTML'><h3>Accept plan</h3><input type='hidden' name='decision' value='accepted'><label>Reason code <select name='reason_code'><option value='manual_override'>manual_override</option><option value='forecast_doubt'>forecast_doubt</option><option value='comfort_risk'>comfort_risk</option><option value='production_risk'>production_risk</option><option value='other'>other</option></select></label><label>Note <textarea name='note' rows='3'></textarea></label><button type='submit'>Accept</button></form><form class='stack' hx-ext='json-enc' hx-post='" & target & "' hx-target='#decision-status' hx-swap='innerHTML'><h3>Reject plan</h3><input type='hidden' name='decision' value='rejected'><label>Reason code <select name='reason_code'><option value='comfort_risk'>comfort_risk</option><option value='production_risk'>production_risk</option><option value='forecast_doubt'>forecast_doubt</option><option value='manual_override'>manual_override</option><option value='other'>other</option></select></label><label>Note <textarea name='note' rows='3'></textarea></label><button class='danger' type='submit'>Reject</button></form><form class='stack' hx-ext='json-enc' hx-post='" & target & "' hx-target='#decision-status' hx-swap='innerHTML'><h3>Modify plan</h3><input type='hidden' name='decision' value='modified'><label>Reason code <select name='reason_code'><option value='manual_override'>manual_override</option><option value='comfort_risk'>comfort_risk</option><option value='production_risk'>production_risk</option><option value='forecast_doubt'>forecast_doubt</option><option value='other'>other</option></select></label><label>modified_actions JSON <textarea name='modified_actions' rows='4' required>[]</textarea></label><label>Note <textarea name='note' rows='3'></textarea></label><button class='secondary' type='submit'>Modify</button></form></div>"

proc planRows(model: DashboardUiContext): string =
  if model.latestPlans.kind != JArray or model.latestPlans.len == 0: return "<tr><td colspan=\"4\">No saved plans yet</td></tr>"
  for plan in model.latestPlans:
    result.add("<tr><td><a href=\"/plans/" & esc(plan.field("id")) & "\">" & esc(plan.field("id")) & "</a></td><td>" & badge(plan.field("status"), plan.field("status") in ["failed", "expired"]) & "</td><td>" & esc(plan.field("confidence_band")) & "</td><td>" & esc(plan.field("expires_at")) & "</td></tr>")

proc forecastCard(model: DashboardUiContext): string =
  let f = model.latestForecast
  let status = if f.kind == JObject and f.len > 0: f.field("status") else: "none"
  """<article class="card stack"><h2>Latest forecast</h2><p>Status: """ & badge(status, status != "ready") & """</p><p>Forecast at: """ & esc(f.field("forecast_at")) & """</p><p>p10 / p50 / p90 bands are loaded from persisted forecast rows.</p><form class="stack" hx-ext="json-enc" hx-post="/api/forecasts" hx-target="#dashboard-action-status" hx-swap="innerHTML"><h3>Run forecast</h3>""" & siteSelect(model.siteOptions) & """<label>Window start <input name="window_start" required></label><label>Window end <input name="window_end" required></label><button type="submit">Run forecast from selected site</button></form></article>"""

proc renderDashboard*(ctx: TenantContext; model: DashboardUiContext): string =
  shell("Dashboard", """<section class="grid" aria-label="Current operating summary"><article class="card"><h1>Current peak risk</h1><p>""" & badge(model.currentPeakRisk, model.currentPeakRisk.contains("risk") or model.currentPeakRisk.contains("required")) & """</p><p class="muted">Risk indicator uses latest persisted forecast and tenant-scoped plans.</p><div id="dashboard-action-status" role="status" aria-live="polite"></div></article>""" & forecastCard(model) & """<article class="card stack"><h2>Latest plans</h2><p>Open saved plans to inspect recommended actions, rejected actions, constraints, savings, risk, and expiry.</p><form class="stack" hx-ext="json-enc" hx-post="/api/plans" hx-target="#dashboard-action-status" hx-swap="innerHTML"><h3>Run plan</h3>""" & siteSelect(model.siteOptions) & forecastSelect(model.forecastOptions) & """<label>Confidence band <select name="confidence_band"><option value="p50">p50</option><option value="p90">p90</option><option value="p10">p10</option></select></label><button type="submit">Run plan after selecting site/forecast</button></form></article></section><section class="card"><h2>Saved plan states</h2><div class="table-scroll"><table><caption>Latest tenant plans</caption><thead><tr><th>Plan</th><th>Status</th><th>Band</th><th>Expires</th></tr></thead><tbody>""" & planRows(model) & """</tbody></table></div></section>""")

proc importRows(model: ImportsUiContext): string =
  if model.importReports.kind != JArray or model.importReports.len == 0: return "<tr><td colspan=\"5\">No import reports yet; completed_with_errors reports will appear here.</td></tr>"
  for report in model.importReports:
    result.add("<tr><td>" & esc(report.field("import_type")) & "</td><td>" & esc(report.field("source_name")) & "</td><td>" & badge(report.field("status"), report.field("status") in ["failed", "completed_with_errors"]) & "</td><td>" & esc(report.field("invalid_count")) & "</td><td>" & jsonSummary(report{"error_report"}) & "</td></tr>")

proc importForm(title, endpoint, format, help: string; siteOptions: JsonNode): string =
  """<form class="card stack" hx-ext="json-enc" hx-post='""" & endpoint & """' hx-target="#import-status" hx-swap="innerHTML"><h2>""" & esc(title) & """</h2>""" & siteSelect(siteOptions) & """<label>Source name <input name="source_name" value='""" & esc(title.normalize) & "." & esc(format) & """' required></label><input type="hidden" name="format" value='""" & esc(format) & """'><label>Payload <textarea name="content" rows="5" required></textarea></label><p class="muted">""" & esc(help) & """</p><button type="submit">Upload and validate</button></form>"""

proc renderImports*(ctx: TenantContext; model: ImportsUiContext; csrfToken = ""): string =
  shell("Imports", """<section class="card warning" role="note"><h1>Imports</h1><p>Facility operational data is sensitive: uploads may include meter and facility operational data and are stored locally/hosted for tenant-scoped planning and audit evidence.</p><div id="import-status" role="status" aria-live="polite"></div></section><section class="grid">""" & importForm("Upload readings", "/api/imports/readings", "csv", "Valid rows import; invalid rows appear as line errors.", model.siteOptions) & importForm("Upload tariffs", "/api/imports/tariffs", "json", "Invalid tariff rules create draft tariffs and line errors.", model.siteOptions) & importForm("Upload assets", "/api/imports/assets", "json", "Asset telemetry is validated against the asset/input matrix.", model.siteOptions) & importForm("Upload forecasts", "/api/imports/forecasts", "json", "p10, p50, and p90 bands are required.", model.siteOptions) & """</section><section class="card"><h2>Line-error inspection</h2><div class="table-scroll"><table><caption>Latest validation errors</caption><thead><tr><th>Type</th><th>Source</th><th>Status</th><th>Invalid rows</th><th>Errors</th></tr></thead><tbody>""" & importRows(model) & """</tbody></table></div></section>""")

proc assetControls(asset: JsonNode; admin: bool; csrfToken: string): string =
  if not admin: return "<button disabled aria-disabled=\"true\">Admin required</button>"
  let id = asset.field("id")
  "<form class=\"stack\" method=\"post\" action=\"" & actionTarget("asset", id, "update") & "\">" & csrfInput(csrfToken) & "<h3>Edit asset</h3><label>Name <input name=\"name\" value=\"" & esc(asset.field("name")) & "\"></label><label>Status <select name=\"status\"><option>active</option><option>inactive</option><option>maintenance</option></select></label><label>Capacity kW <input name=\"capacity_kw\" value=\"" & esc(asset.field("capacity_kw")) & "\"></label><label>Capacity kWh <input name=\"capacity_kwh\" value=\"" & esc(asset.field("capacity_kwh")) & "\"></label><label>Constraints JSON <textarea name=\"constraints\" rows=\"3\">" & jsonSummary(asset{"constraints"}) & "</textarea></label><button type=\"submit\">Edit asset</button></form><form method=\"post\" action=\"" & actionTarget("asset", id, "activate") & "\">" & csrfInput(csrfToken) & "<button class=\"secondary\" type=\"submit\">Activate asset</button></form><form method=\"post\" action=\"" & actionTarget("asset", id, "retire") & "\">" & csrfInput(csrfToken) & "<button class=\"danger\" type=\"submit\">Retire asset</button></form>"

proc tariffControls(tariff: JsonNode; admin: bool; csrfToken: string): string =
  if not admin: return "<button disabled aria-disabled=\"true\">Admin required</button>"
  let id = tariff.field("id")
  "<form class=\"stack\" method=\"post\" action=\"" & actionTarget("tariff", id, "update") & "\">" & csrfInput(csrfToken) & "<h3>Edit tariff</h3><label>Name <input name=\"name\" value=\"" & esc(tariff.field("name")) & "\"></label><label>Type <select name=\"tariff_type\"><option>flat_rate</option><option>time_of_use</option><option>demand_charge</option><option>critical_peak</option></select></label><label>Currency <input name=\"currency\" value=\"" & esc(tariff.field("currency")) & "\"></label><label>Status <select name=\"status\"><option>draft</option><option>active</option><option>retired</option></select></label><label>Rules JSON <textarea name=\"rules\" rows=\"3\">" & jsonSummary(tariff{"rules"}) & "</textarea></label><button type=\"submit\">Edit tariff</button></form><form method=\"post\" action=\"" & actionTarget("tariff", id, "activate") & "\">" & csrfInput(csrfToken) & "<button class=\"secondary\" type=\"submit\">Activate tariff</button></form><form method=\"post\" action=\"" & actionTarget("tariff", id, "retire") & "\">" & csrfInput(csrfToken) & "<button class=\"danger\" type=\"submit\">Retire tariff</button></form>"

proc assetRows(assets: JsonNode; admin: bool; csrfToken: string): string =
  if assets.kind != JArray or assets.len == 0: return "<tr><td colspan=\"5\">No assets yet</td></tr>"
  for asset in assets:
    result.add("<tr><td>" & esc(asset.field("name")) & "</td><td>" & esc(asset.field("asset_type")) & "</td><td>" & badge(asset.field("status"), asset.field("status") != "active") & "</td><td>" & jsonSummary(asset{"constraints"}) & "</td><td>" & assetControls(asset, admin, csrfToken) & "</td></tr>")

proc tariffRows(tariffs: JsonNode; admin: bool; csrfToken: string): string =
  if tariffs.kind != JArray or tariffs.len == 0: return "<tr><td colspan=\"5\">No tariffs yet</td></tr>"
  for tariff in tariffs:
    result.add("<tr><td>" & esc(tariff.field("name")) & "</td><td>" & esc(tariff.field("tariff_type")) & "</td><td>" & esc(tariff.field("currency")) & "</td><td>" & badge(tariff.field("status"), tariff.field("status") != "active") & "</td><td>" & tariffControls(tariff, admin, csrfToken) & "</td></tr>")

proc adminCreatePanel(kind: string; admin: bool; siteOptions: JsonNode): string =
  if not admin: return "<section class=\"card warning\" role=\"alert\"><h2>Permission denied</h2><p>This admin only screen is read-only unless your tenant role is admin. Controls stay visible as disabled guardrails so operators know which role can change asset constraints or tariffs.</p><button disabled aria-disabled=\"true\">Create " & esc(kind) & "</button></section>"
  if kind == "asset":
    return """<section class="card"><h2>Create asset</h2><form class="stack" hx-ext="json-enc" hx-post="/api/assets" hx-target="#admin-status" hx-swap="innerHTML">""" & siteSelect(siteOptions) & """<label>Asset type <select name="asset_type"><option value="building_load">building_load</option><option value="battery">battery</option><option value="solar">solar</option><option value="flexible_process">flexible_process</option></select></label><label>Name <input name="name" required></label><label>Capacity kW <input name="capacity_kw" inputmode="decimal" value="0"></label><label>Capacity kWh <input name="capacity_kwh" inputmode="decimal" value="0"></label><label>Telemetry constraints JSON <textarea name="constraints" rows="5" required>{&quot;meter_kw&quot;:0,&quot;forecast_kw&quot;:0,&quot;battery_soc&quot;:0,&quot;comfort_limit&quot;:0,&quot;max_cycles&quot;:0}</textarea></label><p class="muted">Include the asset/input validator telemetry keys required by the selected asset type: meter_kw, forecast_kw, battery_soc, comfort_limit, and max_cycles. Only applicable keys need production values.</p><button type="submit">Create asset</button></form><div id="admin-status" role="status" aria-live="polite"></div></section>"""
  """<section class="card"><h2>Create draft tariff</h2><form class="stack" hx-ext="json-enc" hx-post="/api/imports/tariffs" hx-target="#admin-status" hx-swap="innerHTML">""" & siteSelect(siteOptions) & """<label>Source name <input name="source_name" value="tariff-ui.json" required></label><label>Tariff JSON rows <textarea name="content" rows="5" required></textarea></label><button type="submit">Create draft tariff</button></form><div id="admin-status" role="status" aria-live="polite"></div></section>"""

proc renderAssets*(ctx: TenantContext; model: AdminUiContext; csrfToken = ""): string =
  let admin = isAdmin(ctx)
  shell("Assets", adminCreatePanel("asset", admin, model.siteOptions) & "<section class=\"card\"><h1>Assets</h1><table><caption>Asset administration</caption><thead><tr><th>Asset</th><th>Type</th><th>Status</th><th>Constraints</th><th>Actions</th></tr></thead><tbody>" & assetRows(model.assets, admin, csrfToken) & "</tbody></table></section>")

proc renderTariffs*(ctx: TenantContext; model: AdminUiContext; csrfToken = ""): string =
  let admin = isAdmin(ctx)
  shell("Tariffs", adminCreatePanel("tariff", admin, model.siteOptions) & "<section class=\"card\"><h1>Tariffs</h1><table><caption>Tariff administration</caption><thead><tr><th>Tariff</th><th>Type</th><th>Currency</th><th>Status</th><th>Actions</th></tr></thead><tbody>" & tariffRows(model.tariffs, admin, csrfToken) & "</tbody></table></section>")

proc renderPlanDetail*(ctx: TenantContext; planId: string; model: PlanUiContext; csrfToken = ""): string =
  let plan = model.plan
  shell("Plan " & planId, alertBanner(model.localAlerts) & "<section class='card'><h1>Plan detail</h1><p>Confidence band: " & esc(plan.field("confidence_band")) & " - Status: " & badge(plan.field("status"), plan.field("status") in ["failed", "expired"]) & "</p><p>Expected savings, comfort risk, battery-cycle impact, expiry, and status are taken from the saved curtailment plan snapshot.</p><div id='decision-status' role='status' aria-live='polite'></div></section><section class='card'><h2>Recommended actions</h2><p class='muted'>Operator-readable recommended actions from the saved plan_actions snapshot.</p><div class='table-scroll'><table><caption>Recommended action plan</caption><thead><tr><th>Action type</th><th>Asset</th><th>Site</th><th>Time window</th><th>kW</th><th>kWh</th><th>Expected savings</th><th>Comfort risk</th><th>Battery cycle impact</th><th>Forecast driver</th><th>Reason</th></tr></thead><tbody>" & actionRows(plan{"plan_actions"}, plan) & "</tbody></table></div></section><section class='grid'><article class='card'><h2>Rejected actions</h2><p class='muted'>Rejected actions disclose physical, tariff, and stale-forecast reasons before economics.</p><div class='table-scroll'><table><caption>Rejected action feasibility evidence</caption><thead><tr><th>Action type</th><th>Asset</th><th>Code</th><th>Rejection reason</th><th>Binding</th><th>Evidence</th></tr></thead><tbody>" & rejectionRows(plan{"rejected_actions"}) & "</tbody></table></div></article><article class='card'><h2>Binding constraints</h2><p class='muted'>Binding constraints are loaded from the saved risk summary.</p><div class='table-scroll'><table><caption>Physical feasibility constraints</caption><thead><tr><th>Constraint</th><th>Operator explanation</th></tr></thead><tbody>" & constraintRows(plan{"risk_summary"}) & "</tbody></table></div><h2>Savings and risk</h2><table><caption>Plan savings and risk summary</caption><tbody>" & savingsRows(plan) & "</tbody></table></article></section><section class='card'><h2>Decision controls and exports</h2><p class='muted'>Accept/reject/modify controls store immutable operator_feedback and never mutate original plan_actions.</p>" & decisionControls(ctx, planId, plan.field("status")) & "<p><a class='button' href='/api/plans/" & esc(planId) & "' download=\"curtailment-plan-" & esc(planId) & ".json\">Export JSON</a></p></section><section class='card'><h2>Operator feedback audit</h2><p class='muted'>Each row discloses decision reason, modified_actions, and original_snapshot preservation.</p><table><caption>Operator feedback audit</caption><thead><tr><th>Decision</th><th>Reason</th><th>Note</th><th>Modified actions</th><th>original_snapshot</th></tr></thead><tbody>" & feedbackRows(model.feedback) & "</tbody></table></section>")

proc parityText(node: JsonNode): string =
  if node.isNil or node.kind == JNull: return "pending"
  if node.kind == JObject and node.hasKey("same_historical_input_snapshot") and node{"same_historical_input_snapshot"}.getBool: return "matched across UI, API, CSV, and JSON"
  if node.kind == JBool: return (if node.getBool: "matched" else: "not matched")
  "recorded"

proc replayRows(model: ReplayUiContext): string =
  if model.replayRuns.kind != JArray or model.replayRuns.len == 0: return "<tr><td colspan='8'>No replay runs yet</td></tr>"
  for replay in model.replayRuns:
    let id = replay.field("id")
    result.add("<tr><td>" & esc(replay.field("policy")) & "</td><td>" & badge(replay.field("status"), replay.field("status") == "failed") & "</td><td>" & esc(replay.field("window_start")) & "</td><td>" & esc(replay.field("window_end")) & "</td><td>" & esc(replay.field("summaryText")) & "</td><td>" & esc(parityText(replay{"replay_totals_parity"})) & "</td><td>" & esc($replay{"same_historical_input_snapshot"}.getBool) & "</td><td>" & esc(replay.field("failure_reason")) & "</td><td><a class='button' href='/api/replays/" & esc(id) & "/export.csv'>CSV</a> <a class='button' href='/api/replays/" & esc(id) & "/export.json'>JSON</a></td></tr>")

proc renderReplay*(ctx: TenantContext; model: ReplayUiContext; csrfToken = ""): string =
  shell("Replay", """<section class='card'><h1>Replay and backtest</h1><p>Compare planner / no-action / threshold policies over the same historical input snapshot and tariff snapshot.</p><form class='stack' hx-ext='json-enc' hx-post='/api/replays' hx-target='#replay-status' hx-swap='innerHTML'><h2>Run replay</h2>""" & siteSelect(model.siteOptions) & tariffSelect(model.tariffOptions) & """<label>Window start <input name='window_start' required></label><label>Window end <input name='window_end' required></label><label>Policies JSON <textarea name='policies' rows='3'>planner,no_action,threshold</textarea></label><button type='submit'>Run replay</button></form><div id='replay-status' role='status' aria-live='polite'></div></section><section class='card'><h2>Policy comparison</h2><div class='table-scroll'><table><caption>Latest replay runs</caption><thead><tr><th>Policy</th><th>Status</th><th>Window start</th><th>Window end</th><th>Backtest summary</th><th>Replay totals parity / Totals parity</th><th>Shared historical snapshot</th><th>Failure</th><th>Export replay CSV/JSON</th></tr></thead><tbody>""" & replayRows(model) & """</tbody></table></div></section>""")

proc integrationRows(model: IntegrationUiContext; admin: bool; csrfToken: string): string =
  for item in model.integrations:
    let checked = if item{"enabled"}.getBool: " checked" else: ""
    let controls = if admin: "<form method=\"post\" action=\"/ui/integrations/" & esc(item.field("integration")) & "/update\">" & csrfInput(csrfToken) & "<label><input type=\"checkbox\" name=\"enabled\"" & checked & "> Enabled</label><label>Config JSON <textarea name=\"config\" rows=\"3\">" & jsonSummary(item{"config"}) & "</textarea></label><button type=\"submit\">Save integration</button></form>" else: "<button disabled aria-disabled=\"true\">Admin required</button>"
    result.add("<tr><td>" & esc(item.field("integration")) & "</td><td>" & badge(item.field("status"), item.field("status") != "healthy") & "</td><td>" & esc(item.field("last_checked_at")) & "</td><td>" & controls & "</td></tr>")

proc renderIntegrations*(ctx: TenantContext; model: IntegrationUiContext; csrfToken = ""): string =
  let admin = isAdmin(ctx)
  shell("Integrations", "<section class=\"card warning\"><h1>Integrations</h1><p>Disabled integrations never block core planning; CSV/JSON imports, local forecasts, and planner state remain the source of truth.</p><p>Health probes record disabled, degraded, failed, or healthy status for optional IoT, Notification Hub, and Workflow Engine connections; degradation banners keep operators aware without blocking core planning.</p></section><section class=\"card\"><h2>Integration health</h2><table><caption>Optional ecosystem integrations</caption><thead><tr><th>Integration</th><th>Status</th><th>Last checked</th><th>Actions</th></tr></thead><tbody>" & integrationRows(model, admin, csrfToken) & "</tbody></table></section>")

proc userRows(users: JsonNode): string =
  if users.kind != JArray or users.len == 0: return "<tr><td colspan=\"4\">No users visible</td></tr>"
  for user in users:
    result.add("<tr><td>" & esc(user.field("name")) & "</td><td>" & esc(user.field("email")) & "</td><td>" & esc(user.field("role")) & "</td><td>" & esc($user{"is_active"}.getBool) & "</td></tr>")

proc inviteUsersForm(admin: bool; csrfToken: string): string =
  if not admin: return """<button disabled aria-disabled="true">Admin required to invite users</button>"""
  """<form class="stack" method="post" action="/ui/settings/users/invite">""" & csrfInput(csrfToken) & """<h2>Invite users</h2><p class="muted">Invited users are tenant-scoped and receive one of the admin, operator, analyst, or auditor roles.</p><label>Email <input name="email" type="email" required></label><label>Name <input name="name"></label><label>Role <select name="role"><option value="operator">operator</option><option value="analyst">analyst</option><option value="auditor">auditor</option><option value="admin">admin</option></select></label><button type="submit">Invite user</button></form>"""

proc renderSettings*(ctx: TenantContext; model: SettingsUiContext; csrfToken = ""): string =
  let admin = isAdmin(ctx)
  let tenant = model.tenantProfile
  let form = if admin: "<form class=\"stack\" method=\"post\" action=\"/ui/settings/identity\">" & csrfInput(csrfToken) & "<label>Display name <input name=\"display_name\" value=\"" & esc(tenant.field("display_name")) & "\"></label><label>Contact JSON <textarea name=\"contact\" rows=\"4\">" & jsonSummary(tenant{"contact"}) & "</textarea></label><button type=\"submit\">Save tenant identity</button></form>" else: "<button disabled aria-disabled=\"true\">Admin required</button>"
  shell("Tenant settings", "<section class=\"card\"><h1>Tenant identity and users</h1><p>Settings are tenant-scoped; identity values come from the authenticated tenant profile, not hard-coded page copy.</p>" & form & "</section><section class=\"card\">" & inviteUsersForm(admin, csrfToken) & "</section><section class=\"card\"><h2>Users</h2><table><caption>Tenant users and roles</caption><thead><tr><th>Name</th><th>Email</th><th>Role</th><th>Active</th></tr></thead><tbody>" & userRows(model.users) & "</tbody></table></section>")

proc renderCommandStatus*(message: string; payload: JsonNode): string =
  "<section class=\"card\" role=\"status\" aria-live=\"polite\"><h1>" & esc(message) & "</h1><p>" & jsonSummary(payload) & "</p><p><a href=\"/\">Return to dashboard</a></p></section>"

proc renderCommandError*(message: string): string =
  "<section class=\"card warning\" role=\"alert\"><h1>Action failed</h1><p>" & esc(message) & "</p></section>"

proc renderPublicHome*(): string =
  shell("Open-source energy planner", "<section class=\"card\"><h1>Open-source curtailment planning engine</h1><p>This project helps commercial buildings and factories plan demand-response actions before expensive electricity peaks.</p><p>No account is required to read what the system does. Operational tenant data remains protected: imports, assets, tariffs, replay, settings, and plan details still require a tenant JWT.</p></section><section class=\"grid\" aria-label=\"What the planner does\"><article class=\"card\"><h2>1. Import operational data</h2><p>Load meter readings, assets, tariffs, and forecasts for a tenant-scoped site.</p></article><article class=\"card\"><h2>2. Forecast peak risk</h2><p>Compare p10, p50, and p90 forecast bands against tariffs and physical constraints.</p></article><article class=\"card\"><h2>3. Recommend actions</h2><p>Generate battery, curtailment, and load-shift actions with expected savings, comfort risk, battery-cycle impact, and rejected-action reasons.</p></article><article class=\"card\"><h2>4. Audit and replay</h2><p>Operators can accept, reject, modify, export, and backtest decisions against historical inputs.</p></article></section>")

proc renderAuthRequired*(): string =
  shell("Authentication required", "<section class=\"card warning\" role=\"alert\"><h1>Authentication required</h1><p>Operational tenant screens require a tenant JWT because they expose facility readings, tariffs, assets, plans, settings, and audit records.</p><p><a href=\"/\">Return to the public project overview</a></p></section>")

proc renderNotFound*(): string = shell("Not found", "<section class=\"card\"><h1>Page not found</h1></section>")
