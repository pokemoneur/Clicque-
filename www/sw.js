// Keep the app available offline while preferring fresh releases online.
const C = 'clicque-v24';
const FILES = ['./', 'index.html', 'platform.js?v=24', 'admin-dashboard.js?v=2', 'league-rounds.js?v=22', 'league-rounds.css?v=22', 'league-email-settings.js?v=1', 'config.js', 'manifest.webmanifest', 'icon-192.png', 'icon-512.png', 'apple-touch-icon.png'];
self.addEventListener('install', e => {
  e.waitUntil(caches.open(C).then(c => Promise.allSettled(FILES.map(u => c.add(u)))).then(() => self.skipWaiting()));
});
self.addEventListener('activate', e => {
  e.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => k.startsWith('clicque-v') && k !== C).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});
self.addEventListener('fetch', e => {
  const req = e.request, url = new URL(req.url), scope = new URL(self.registration.scope);
  if (req.method !== 'GET' || url.origin !== scope.origin || !url.pathname.startsWith(scope.pathname)) return;
  const navigation = req.mode === 'navigate';
  const asset = /\.(js|css|png|webmanifest)$/i.test(url.pathname);
  if (!navigation && !asset) return;
  e.respondWith((async () => {
    const cache = await caches.open(C);
    try {
      const response = await fetch(req);
      if (response.ok && response.type === 'basic' && (!navigation || !url.search)) {
        const key = navigation ? new URL('index.html', scope).href : req;
        await cache.put(key, response.clone()).catch(() => {});
      }
      return response;
    } catch {
      return (await cache.match(navigation ? new URL('index.html', scope).href : req)) ||
        new Response('Offline. Reconnect and try again.', { status: 503, headers: { 'Content-Type': 'text/plain' } });
    }
  })());
});
