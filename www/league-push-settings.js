if (window.Capacitor?.isNativePlatform()) {
  const settingsBeforePush = window.settings;
  window.settings = function () {
    settingsBeforePush();
    const root = document.createElement('div');
    root.className = 'card';
    root.innerHTML = '<h3>League push notifications</h3><p class="muted">Get round opening, deadline and ranking alerts on this device.</p><label><input type="checkbox"> Enable push notifications</label><p class="muted" aria-live="polite"></p>';
    (document.querySelector('#app') || document.body).append(root);
    const box = root.querySelector('input'), status = root.querySelector('[aria-live]');
    box.checked = localStorage.getItem('clique_native_push') === 'yes';
    box.onchange = async () => {
      box.disabled = true;
      try {
        const account = await window.__clicqueAuth.state();
        if (!account.verified) throw Error('Sign in with a verified account first.');
        await (box.checked ? window.cliquePushEnable() : window.cliquePushDisable());
        status.textContent = box.checked ? 'Permission granted. Device registration is in progress.' : 'Push notifications disabled.';
      } catch (e) { box.checked = !box.checked; status.textContent = e.message || 'Could not update notifications.'; }
      finally { box.disabled = false; }
    };
  };
  window.addEventListener('load', () => {
    setTimeout(() => window.cliquePushResume?.().catch(() => {}), 2500);
  });
}
