(() => {
const Capacitor = window.Capacitor;
const PushNotifications = Capacitor?.registerPlugin?.('PushNotifications') || Capacitor?.Plugins?.PushNotifications;
if (Capacitor?.isNativePlatform() && PushNotifications) {
  let token = localStorage.getItem('clique_push_token') || '', enabled = false, initialized = false;
  const platform = Capacitor.getPlatform();
  const key = 'clique_native_push';
  const save = value => localStorage.setItem(key, value ? 'yes' : 'no');
  const init = async () => {
    if (initialized) return;
    initialized = true;
    await PushNotifications.addListener('registration', async result => {
      token = result.value; localStorage.setItem('clique_push_token', token);
      if (enabled) {
        try { await window.__clicqueLeagues.pushRegister(token, platform); }
        catch { save(false); enabled = false; }
      }
    });
    await PushNotifications.addListener('registrationError', () => { enabled = false; save(false); });
    await PushNotifications.addListener('pushNotificationActionPerformed', async event => {
      const id = event.notification?.data?.league_id;
      if (!id || !/^[0-9a-f-]{36}$/i.test(id)) return;
      try {
        const leagues = await window.__clicqueLeagues.list('mine');
        if (leagues.some(l => l.id === id)) window.leagueOpen(id);
      } catch { /* User can open the league from the menu. */ }
    });
  };
  window.cliquePushEnable = async () => {
    await init();
    const permission = await PushNotifications.requestPermissions();
    if (permission.receive !== 'granted') throw Error('Notification permission was denied.');
    enabled = true;
    await PushNotifications.register();
    // Registration event supplies the platform token asynchronously.
    save(true);
  };
  window.cliquePushDisable = async () => {
    if (token) await window.__clicqueLeagues.pushDisable(token);
    enabled = false; save(false); localStorage.removeItem('clique_push_token');
    await PushNotifications.unregister();
  };
  window.cliquePushResume = async () => {
    if (localStorage.getItem(key) !== 'yes') return;
    const account = await window.__clicqueAuth.state();
    if (!account.verified) return;
    await init(); enabled = true; await PushNotifications.register();
  };
}

})();
