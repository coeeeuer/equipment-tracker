const V = 'eq-v17';
const SHELL = ['./', './index.html', './generators.html', './manifest.json', './icon-192.png', './icon-512.png'];

self.addEventListener('install', event => {
  event.waitUntil(
    caches.open(V).then(cache =>
      Promise.all(SHELL.map(url => cache.add(url).catch(() => {}))).then(() => self.skipWaiting())
    )
  );
});

// New app releases activate automatically so installed hospital phones receive fixes.
self.addEventListener('message', event => {
  if (event.data && event.data.type === 'SKIP_WAITING') self.skipWaiting();
});

self.addEventListener('activate', event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(key => key !== V).map(key => caches.delete(key))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', event => {
  const request = event.request;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);

  // Never cache live data or API responses.
  if (url.hostname.endsWith('supabase.co')) return;

  // Generator management is a separate page: fetch that exact page rather than
  // falling back to the equipment dashboard during navigation.
  if (url.origin === self.location.origin && url.pathname.endsWith('/equipment-tracker/generators.html')) {
    event.respondWith(
      fetch(request)
        .then(response => {
          if (response && response.ok) {
            const copy = response.clone();
            caches.open(V).then(cache => cache.put('./generators.html', copy));
          }
          return response;
        })
        .catch(() => caches.match('./generators.html'))
    );
    return;
  }

  // Always check the network for the app shell; use the cached shell only offline.
  if (request.mode === 'navigate' ||
      (url.origin === self.location.origin &&
       (url.pathname.endsWith('/') || url.pathname.endsWith('/index.html')))) {
    event.respondWith(
      fetch(request)
        .then(response => {
          if (response && response.ok) {
            const copy = response.clone();
            caches.open(V).then(cache => cache.put('./index.html', copy));
          }
          return response;
        })
        .catch(() => caches.match('./index.html').then(cached => cached || caches.match('./')))
    );
    return;
  }

  // Other static resources are cache-first and refreshed when online.
  event.respondWith(
    caches.match(request).then(cached => {
      const network = fetch(request)
        .then(response => {
          if (response && (response.ok || response.type === 'opaque')) {
            const copy = response.clone();
            caches.open(V).then(cache => cache.put(request, copy));
          }
          return response;
        })
        .catch(() => cached);
      return cached || network;
    })
  );
});
