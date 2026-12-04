const scope = new URL(self.registration.scope);
const revision = new URL(self.location.href).searchParams.get('version');
const prefix = `home-recipes:${scope.pathname}:`;
const cacheName = `${prefix}${revision}`;
const rootFiles = ['./', 'index.html', 'flutter_bootstrap.js', 'flutter.js',
  'register-offline.js', 'manifest.json', 'favicon.png', 'version.json'];

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const response = await fetch(new URL('precache_manifest.json', scope), { cache: 'no-store' });
    if (!response.ok) throw new Error('Offline manifest is missing');
    const manifest = await response.json();
    const entries = Array.isArray(manifest) ? manifest : manifest.entries;
    const assets = entries
      .map((entry) => entry.url)
      .filter((path) => !path.endsWith('.map') && !path.endsWith('.map.json'));
    const cache = await caches.open(cacheName);
    await cache.addAll([...new Set([...rootFiles, ...assets].map((path) => new URL(path, scope).href))]
      .map((url) => new Request(url, { cache: 'reload' })));
    await self.skipWaiting();
  })());
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const names = await caches.keys();
    await Promise.all(names.filter((name) => name.startsWith(prefix) && name !== cacheName)
      .map((name) => caches.delete(name)));
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  const url = new URL(request.url);
  if (request.method !== 'GET' || request.headers.has('Authorization') ||
      url.origin !== scope.origin || !url.pathname.startsWith(scope.pathname) ||
      url.searchParams.has('check')) return;

  const navigation = request.mode === 'navigate';
  const appFile = url.pathname.slice(scope.pathname.length);
  const networkFirst = navigation || rootFiles.includes(appFile);
  event.respondWith((async () => {
    const cache = await caches.open(cacheName);
    const cached = navigation ? await cache.match(new URL('index.html', scope)) : await cache.match(request);
    if (!networkFirst && cached) return cached;
    try {
      return await fetch(request, networkFirst ? { cache: 'no-cache' } : undefined);
    } catch (error) {
      if (cached) return cached;
      throw error;
    }
  })());
});
