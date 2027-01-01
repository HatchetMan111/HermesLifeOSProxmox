/* Hermes Life OS – Service Worker (App-Shell + Lese-Cache für Offline).
   POSTs werden nie gecacht; Check-ins landen bei Offline in der Browser-Outbox. */

const CACHE_VERSION = 'hlo-shell-v1.2.0'
const APP_SHELL = [
  '/',
  '/index.html',
  '/manifest.webmanifest',
  '/favicon.svg',
  '/icons/icon-192.png',
  '/icons/icon-512.png',
  '/icons/maskable-512.png',
  '/icons/apple-touch-icon.png',
]
const API_CACHEABLE = ['/api/dashboard-data', '/api/day', '/api/recent']

function isCacheableApi(pathname) {
  return API_CACHEABLE.includes(pathname)
}

self.addEventListener('install', (event) => {
  event.waitUntil(
    (async () => {
      const cache = await caches.open(CACHE_VERSION)
      await Promise.all(APP_SHELL.map((url) => cache.add(url).catch(() => null)))
      try {
        const res = await fetch('/index.html', { cache: 'no-store' })
        if (res.ok) {
          const html = await res.text()
          await cache.put('/index.html', new Response(html, { headers: res.headers }))
          const assets = [...html.matchAll(/(?:src|href)="(\/assets\/[^"]+)"/g)].map((m) => m[1])
          await Promise.all(assets.map((url) => cache.add(url).catch(() => null)))
        }
      } catch {
        /* Beim allerersten Offline-Start gibt es noch nichts zu cachen. */
      }
      await self.skipWaiting()
    })()
  )
})

self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      const keys = await caches.keys()
      await Promise.all(
        keys
          .filter((key) => key.startsWith('hlo-shell-') && key !== CACHE_VERSION)
          .map((key) => caches.delete(key))
      )
      await self.clients.claim()
    })()
  )
})

async function navigationHandler(request) {
  const cache = await caches.open(CACHE_VERSION)
  try {
    const res = await fetch(request)
    if (res && res.ok) {
      const html = await res.clone().text()
      await cache.put('/index.html', new Response(html, { headers: res.headers }))
    }
    return res
  } catch {
    const cached = (await cache.match('/index.html')) || (await cache.match('/'))
    if (cached) return cached
    return new Response(
      '<!doctype html><html lang="de"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Offline</title><body style="font-family:system-ui;padding:24px;background:#090d12;color:#eef4fa"><h1>Offline</h1><p>Die App wurde noch nicht zwischengespeichert. Bitte einmal online öffnen.</p></body></html>',
      { status: 503, headers: { 'Content-Type': 'text/html; charset=utf-8' } }
    )
  }
}

async function apiHandler(request) {
  const url = new URL(request.url)
  const cacheable = isCacheableApi(url.pathname)
  const cache = await caches.open(CACHE_VERSION)
  try {
    const res = await fetch(request)
    if (cacheable && res && res.ok) {
      await cache.put(request, res.clone())
    }
    return res
  } catch {
    if (cacheable) {
      const cached = await cache.match(request)
      if (cached) return cached
    }
    return new Response(
      JSON.stringify({
        error: 'offline',
        detail: 'Du bist offline und für diese Ansicht liegen noch keine gespeicherten Daten vor.',
      }),
      { status: 503, headers: { 'Content-Type': 'application/json; charset=utf-8' } }
    )
  }
}

async function assetHandler(request) {
  const cache = await caches.open(CACHE_VERSION)
  const cached = await cache.match(request)
  if (cached) return cached
  try {
    const res = await fetch(request)
    if (res && res.ok && request.method === 'GET' && new URL(request.url).origin === self.location.origin) {
      await cache.put(request, res.clone())
    }
    return res
  } catch {
    return new Response('Offline', { status: 503, headers: { 'Content-Type': 'text/plain; charset=utf-8' } })
  }
}

self.addEventListener('fetch', (event) => {
  const request = event.request
  if (request.method !== 'GET') return
  const url = new URL(request.url)
  if (url.origin !== self.location.origin) return
  if (url.pathname === '/sw.js') return
  if (request.mode === 'navigate') {
    event.respondWith(navigationHandler(request))
    return
  }
  if (url.pathname.startsWith('/api/')) {
    event.respondWith(apiHandler(request))
    return
  }
  event.respondWith(assetHandler(request))
})
