// Add the opt-in control to account settings. Delivery is disabled server-side until configured.
const cliqueSettingsWithoutEmail = window.settings;
window.settings = function () {
  cliqueSettingsWithoutEmail();
  const root = document.createElement('div');
  root.className = 'card';
  root.innerHTML = '<h3>League email reminders</h3><p class="muted">Get emails when your league starts, rounds open and results are ready.</p><label class="chk"><input type="checkbox" disabled> Email reminders</label><p class="muted" aria-live="polite">Loading preference…</p>';
  const screen = document.querySelector('#app') || document.body;
  screen.append(root);
  const box = root.querySelector('input'), status = root.querySelector('[aria-live]');
  window.__clicqueLeagues.emailPreference(null).then(enabled => {
    box.checked = Boolean(enabled);
    box.disabled = false;
    status.textContent = 'Email delivery requires the Clique email service to be enabled.';
  }).catch(() => { status.textContent = 'Sign in with a verified account to manage email reminders.'; });
  box.addEventListener('change', async () => {
    box.disabled = true;
    try { await window.__clicqueLeagues.emailPreference(box.checked); status.textContent = 'Preference saved.'; }
    catch { box.checked = !box.checked; status.textContent = 'Could not save your preference.'; }
    finally { box.disabled = false; }
  });
};
