/* Private owner dashboard. Data is fetched only through the passcode- and
   account-guarded admin-config Edge Function. */
(function () {
  let devPass = "", accounts = [], accountQuery = "", accountPage = 0, accountFilter = "all";
  const esc = (v) => String(v ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
  const panel = () => document.getElementById("devPanel");
  const call = (action, extra = {}) => {
    if (!window.__clicqueAdmin) throw new Error("Developer server is not configured.");
    return window.__clicqueAdmin.call({ action, passcode: devPass, ...extra });
  };
  const n = (value) => value === null || value === undefined ? "—" : Number(value).toLocaleString();
  const date = (value) => value ? new Date(value).toLocaleString() : "Never";
  const card = (label, value, note = "") => `<div class="card"><div class="muted">${esc(label)}</div><h2>${esc(n(value))}</h2>${note ? `<div class="muted">${esc(note)}</div>` : ""}</div>`;
  const tabs = (active) => `<div class="tabs">${[["overview","Overview"],["accounts","Accounts"],["leagues","Leagues"],["access","League access"],["reports","Reports"],["deletions","Deletion requests"],["payments","Payments"],["diagnostics","Diagnostics"],["ai","AI settings"]].map(([key,label]) => `<button class="${key===active?"on":""}" onclick="${key==="access"?"leagueAccessAdmin()":`devDashLoad('${key}')`}">${label}</button>`).join("")}</div>`;

  function renderDeveloper(pass, status) {
    devPass = pass;
    screen(hdr("Developer dashboard", "settings()") + `<p class="muted">Private owner tools for Clique. Account data and moderation records are returned only to the signed-in developer account after passcode verification.</p>${tabs("overview")}<div id="devPanel" class="card"><p class="muted">Loading account overview…</p></div>`);
    window.devDashLoad("overview");
  }

  async function devDashLoad(section) {
    const root = panel();
    if (!root) return;
    root.innerHTML = `<p class="muted">Loading ${esc(section)}…</p>`;
    const tabsHtml = tabs(section);
    try {
      if (section === "diagnostics") {
        const online = navigator.onLine, secure = window.isSecureContext;
        const worker = "serviceWorker" in navigator && !!navigator.serviceWorker.controller;
        let server = "Unavailable";
        try { await call("dashboard"); server = "Responding"; } catch { server = "Request failed"; }
        root.innerHTML = tabsHtml + `<h2>Connection diagnostics</h2><p class="muted">Checks this browser and the protected admin connection.</p><div class="card"><p>Browser network · ${online ? "Online" : "Offline"}</p><p>Secure context · ${secure ? "Yes" : "No"}</p><p>Offline worker · ${worker ? "Controlling this page" : "Not controlling this page"}</p><p>Admin connection · ${server}</p><p class="muted">Checked ${esc(new Date().toLocaleString())}</p><button class="btn ghost" onclick="devDashLoad('diagnostics')">Check again</button></div>`;
      } else if (section === "overview") {
        const d = await call("dashboard");
        root.innerHTML = tabsHtml + `<div class="row dev-heading"><h2>Account overview</h2><button class="btn ghost" onclick="devDashLoad('overview')">Refresh</button></div><p class="muted">Updated ${esc(new Date().toLocaleString())}</p><div class="grid">${card("Registered accounts",d.accounts.total)}${card("Verified accounts",d.accounts.verified)}${card("Guest accounts",d.accounts.guests)}${card("Signed in · last 24 hours",d.accounts.active24h)}${card("Signed in · last 7 days",d.accounts.active7d)}${card("Signed in · last 30 days",d.accounts.active30d)}${card("New accounts · last 24 hours",d.accounts.created24h)}${card("All leagues",d.leagues.total)}${card("Active leagues",d.leagues.active)}${card("Recruiting leagues",d.leagues.recruiting)}${card("Pending reports",d.moderation.pendingReports)}${card("Deletion requests",d.moderation.pendingDeletions)}</div><div class="card"><h3>Usage notes</h3><p class="muted">“Active” counts accounts with a recorded sign-in timestamp in the selected window; it is a sign-in activity measure, not a count of individual game sessions. It does not represent game sessions or unique active days.</p><button class="btn ghost" onclick="devDashLoad('accounts')">Open account list</button><button class="btn ghost" onclick="devDashLoad('reports')">Review reports</button><button class="btn ghost" onclick="leagueAccessAdmin()">Manage approved league testers</button></div><div class="card"><h3>Payment status</h3><p>${esc(d.payments.note)}</p><p class="muted">Revenue is unavailable while payments are locked. No dollar totals are estimated.</p></div>`;
        return;
      }
      if (section === "accounts") {
        const d = await call("accounts");
        accounts = d.accounts || []; accountPage = 0;
        root.innerHTML = tabsHtml + `<h2>Accounts · ${esc(n(d.total))}</h2><label for="devAccountSearch">Search by email, display name, or account ID</label><input id="devAccountSearch" type="search" value="${esc(accountQuery)}" oninput="devDashSearch(this.value)" placeholder="Search accounts"><label for="devAccountFilter">Account status</label><select id="devAccountFilter" onchange="devDashFilter(this.value)"><option value="all">All accounts</option><option value="verified">Verified</option><option value="unverified">Unverified</option><option value="guest">Guests</option><option value="suspended">Suspended</option></select><div id="devAccountsRows"></div>`;
        document.getElementById("devAccountFilter").value = accountFilter; renderAccounts(); return;
      }
      if (section === "leagues") {
        const d = await call("leagues");
        root.innerHTML = tabsHtml + `<h2>League monitoring · ${esc(n(d.leagues.length))}</h2><p class="muted">Private and public leagues are included. Participant counts include the user rows stored for each league.</p>` + (d.leagues.length ? d.leagues.map((l) => `<article class="card"><h3>${esc(l.title)} · ${esc(l.status)}</h3><p>${esc(l.mode)} · ${esc(l.duration_days)} days · ${esc(l.visibility)}</p><p>Round ${esc(l.current_round)} · ${esc((l.members?.joined||0)+(l.members?.eliminated||0)+(l.members?.completed||0))}/${esc(l.max_players)} joined · ${esc(l.members?.forfeited||0)} forfeited</p><p class="muted">Host: ${esc(l.host_email)} · Created: ${esc(date(l.created_at))}<br>Recruit deadline: ${esc(date(l.recruit_deadline))}</p></article>`).join("") : `<p class="muted">No league records found.</p>`);
        return;
      }
      if (section === "access") { leagueAccessAdmin(); return; }
      if (section === "reports") {
        const d = await call("reports");
        root.innerHTML = tabsHtml + `<h2>Moderation report queue · ${esc(n(d.reports.length))}</h2><p class="muted">Review player reports, record a decision, and add notes. Urgent reports should be reviewed within 24 hours; all reports within 48 hours.</p>` + (d.reports.length ? d.reports.map((r) => `<article class="card"><h3>${esc(r.reason)} · ${esc(r.status)}</h3><p class="muted">${esc(reportAge(r.created_at, r.status))}</p><p><b>Reported account:</b> ${esc(r.target_email)}<br><b>Reporter:</b> ${esc(r.reporter_email)}<br><b>Room:</b> ${esc(r.room_code)} · ${esc(date(r.created_at))}</p><blockquote>${esc(r.message_excerpt)}</blockquote>${r.details?`<p>${esc(r.details)}</p>`:""}<label>Status</label><select id="reportStatus-${esc(r.id)}">${["pending","reviewing","actioned","no_violation","escalated"].map((s)=>`<option value="${s}" ${s===r.status?"selected":""}>${s.replace("_"," ")}</option>`).join("")}</select><label>Moderator notes</label><textarea id="reportNotes-${esc(r.id)}" maxlength="2000" rows="3">${esc(r.moderator_notes)}</textarea><button class="btn" onclick="devDashReviewReport('${esc(r.id)}')">Save review</button>${r.reviewed_by?`<p class="muted">Last reviewed by ${esc(r.reviewed_by)} · ${esc(date(r.reviewed_at))}</p>`:""}</article>`).join("") : `<p class="muted">The report queue is empty.</p>`);
        return;
      }
      if (section === "deletions") {
        const d = await call("deletions");
        root.innerHTML = tabsHtml + `<h2>Account deletion requests · ${esc(n(d.requests.length))}</h2><p class="muted">This queue records and tracks requests. Marking a request complete does not remove its Auth account; finish account deletion in Supabase Auth and then record the outcome here.</p>` + (d.requests.length ? d.requests.map((r) => `<article class="card"><h3>${esc(r.email)} · ${esc(r.status)}</h3><p class="muted">Request ${esc(r.id)} · ${esc(date(r.created_at))}</p><label>Moderator notes</label><textarea id="deletionNotes-${esc(r.id)}" maxlength="2000" rows="3">${esc(r.moderator_notes)}</textarea><div class="tabs"><button onclick="devDashReviewDeletion('${esc(r.id)}','processing')">Mark processing</button><button onclick="devDashReviewDeletion('${esc(r.id)}','rejected')">Reject</button><button onclick="devDashReviewDeletion('${esc(r.id)}','completed')">Mark complete</button></div></article>`).join("") : `<p class="muted">No deletion requests.</p>`);
        return;
      }
      if (section === "payments") {
        root.innerHTML = tabsHtml + `<h2>Payments and revenue</h2><div class="card"><h3>Payments are locked</h3><p>League purchases, credit purchases, and subscriptions are paused. The checkout function returns a service-unavailable response.</p><p class="muted">Because no payments are being collected, the dashboard does not show estimated revenue. Re-enable payments only after provider configuration and purchase testing.</p></div>`;
        return;
      }
      if (section === "ai") {
        const d = await call("status");
        root.innerHTML = tabsHtml + `<h2>AI provider settings</h2><div class="card"><p class="muted">The provider key stays in the server-side private configuration and is never displayed here.</p><label>AI agent</label><select id="dvr"><option value="anthropic">Claude (Anthropic)</option><option value="nvidia">NVIDIA (NIM)</option><option value="pollinations">Pollinations</option><option value="custom">Other (OpenAI-compatible)</option></select><label>Model name (empty uses provider default)</label><input id="dvm" maxlength="80"><label>Base URL (custom providers)</label><input id="dvb" maxlength="200"><label>API key (leave empty to keep current)</label><input id="dvk" type="password" autocomplete="off"><button class="btn" onclick="devDashAIAction('set')">Save provider</button><button class="btn ghost" onclick="devDashAIAction('test')">Test provider</button><button class="btn ghost" onclick="devDashAIAction('clear')">Remove stored provider key</button><p class="muted" id="devAIStatus">${d.status.hasKey?`Provider key is set (…${esc(d.status.keyTail)}).`:"No provider key is set."}</p></div>`;
        document.getElementById("dvr").value = d.status.provider || "anthropic";
        document.getElementById("dvm").value = d.status.model || "";
        document.getElementById("dvb").value = d.status.base || "";
        return;
      }
      root.innerHTML = tabsHtml + `<p class="muted">Unknown dashboard section.</p>`;
    } catch (error) {
      root.innerHTML = tabsHtml + `<div class="card"><h3>Could not load ${esc(section)}</h3><p class="muted">${esc(error?.message || "Server request failed")}</p><button class="btn ghost" onclick="devDashLoad('${esc(section)}')">Retry</button></div>`;
    }
  }

  function reportAge(created, status) {
    const age = Math.max(0, Date.now() - Date.parse(created));
    if (!Number.isFinite(age)) return "Report time unavailable";
    const hours = Math.floor(age / 3600000);
    return `Received ${hours}h ago${status === "pending" && hours >= 48 ? " · Review overdue" : ""}`;
  }

  function renderAccounts() {
    const root = document.getElementById("devAccountsRows");
    if (!root) return;
    const filtered = accounts.filter((u) => {
      const match = !accountQuery || `${u.email} ${u.display_name} ${u.id}`.toLowerCase().includes(accountQuery.toLowerCase());
      const suspended = u.banned_until && Date.parse(u.banned_until) > Date.now();
      return match && (accountFilter === "all" || (accountFilter === "verified" && !!u.email_confirmed_at && !u.anonymous) || (accountFilter === "unverified" && !u.email_confirmed_at && !u.anonymous) || (accountFilter === "guest" && u.anonymous) || (accountFilter === "suspended" && suspended));
    });
    const pages = Math.max(1, Math.ceil(filtered.length / 25));
    accountPage = Math.min(accountPage, pages - 1);
    const visible = filtered.slice(accountPage * 25, (accountPage + 1) * 25);
    root.innerHTML = visible.map((u) => {
      const suspended = u.banned_until && Date.parse(u.banned_until) > Date.now();
      return `<article class="card"><h3>${esc(u.display_name || u.email || "Guest account")}</h3><p>${esc(u.email || "Guest / anonymous")}${u.email_confirmed_at?" · email verified":" · not email-verified"}${u.anonymous?" · guest":""}</p><p class="muted">ID: ${esc(u.id)}<br>Created: ${esc(date(u.created_at))} · Last sign-in: ${esc(date(u.last_sign_in_at))}<br>Status: ${suspended?"suspended":"active"}</p><button class="btn ${suspended?"ghost":""}" onclick="devDashAccountAction('${esc(u.id)}','${suspended?"restore":"suspend"}')">${suspended?"Restore account":"Suspend account"}</button></article>`;
    }).join("") || `<p class="muted">No matching accounts.</p>`;
    root.innerHTML += `<div class="row"><button class="btn ghost" ${accountPage===0?"disabled":""} onclick="devDashAccountPage(-1)">‹ Previous</button><span class="muted">Page ${accountPage+1} of ${pages} · ${filtered.length} accounts</span><button class="btn ghost" ${accountPage+1>=pages?"disabled":""} onclick="devDashAccountPage(1)">Next ›</button></div>`;
  }

  async function devDashAccountAction(id, operation) {
    const verb = operation === "suspend" ? "suspend" : "restore";
    if (!confirm(`${verb === "suspend" ? "Suspend" : "Restore"} this account? ${verb === "suspend" ? "The user will be unable to sign in until restored." : "The user will be able to sign in again."}`)) return;
    try { const r = await call("account_action", { id, operation }); alert(r.msg || "Account updated."); devDashLoad("accounts"); }
    catch (error) { alert(error?.message || "Could not update account."); }
  }
  async function devDashReviewReport(id) {
    const status = document.getElementById(`reportStatus-${id}`)?.value;
    const notes = document.getElementById(`reportNotes-${id}`)?.value || "";
    try { const r = await call("review_report", { id, status, notes }); alert(r.msg || "Review saved."); devDashLoad("reports"); }
    catch (error) { alert(error?.message || "Could not save report review."); }
  }
  async function devDashReviewDeletion(id, status) {
    if (status === "completed" && !confirm("Mark this request completed? This does not delete the Auth account; you must delete it separately in Supabase Auth.")) return;
    const notes = document.getElementById(`deletionNotes-${id}`)?.value || "";
    try { const r = await call("review_deletion", { id, status, notes }); alert(r.msg || "Request updated."); devDashLoad("deletions"); }
    catch (error) { alert(error?.message || "Could not update deletion request."); }
  }
  async function devDashAIAction(action) {
    const output = document.getElementById("devAIStatus");
    const body = { action, provider: document.getElementById("dvr").value, model: document.getElementById("dvm").value.trim(), base: document.getElementById("dvb").value.trim(), apiKey: document.getElementById("dvk").value.trim() };
    output.textContent = "Saving…";
    try { const r = await call(action, body); document.getElementById("dvk").value = ""; output.textContent = r.msg || (r.status?.hasKey ? `Provider key is set (…${r.status.keyTail}).` : "Saved."); }
    catch (error) { output.textContent = error?.message || "Request failed."; }
  }

  window.renderDeveloper = renderDeveloper;
  window.devDashLoad = devDashLoad;
  window.devDashSearch = (value) => { accountQuery = value; accountPage = 0; renderAccounts(); };
  window.devDashFilter = (value) => { accountFilter = value; accountPage = 0; renderAccounts(); };
  window.devDashAccountPage = (delta) => { accountPage += Number(delta) || 0; renderAccounts(); };
  window.devDashAccountAction = devDashAccountAction;
  window.devDashReviewReport = devDashReviewReport;
  window.devDashReviewDeletion = devDashReviewDeletion;
  window.devDashAIAction = devDashAIAction;
})();

