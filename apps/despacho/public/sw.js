/*
 * Service worker del panel (PWA). Reglas:
 * - Las páginas con datos SIEMPRE se piden a la red. Sin señal se muestra «Sin conexión».
 * - Solo se guardan archivos fijos: código y estilos de /_next/static, fuentes, íconos y logo.
 * - Nunca se guardan pedidos, misiones, documentos, respuestas de Supabase ni la sesión.
 * La versión llega en la dirección (/sw.js?v=...): cada publicación instala un service worker nuevo
 * y el panel ofrece «Actualizar».
 */
const VERSION = new URL(self.location.href).searchParams.get('v') || 'local';
const CACHE = `reynales-fijos-${VERSION}`;
const SIN_CONEXION = '/sin-conexion';
const FIJOS = [SIN_CONEXION, '/logo.png', '/iconos/icono-192.png', '/iconos/icono-32.png'];

self.addEventListener('install', (evento) => {
  evento.waitUntil((async () => {
    const cache = await caches.open(CACHE);
    await cache.addAll(FIJOS);
    // La página «Sin conexión» debe verse bien sin red: se guardan también sus estilos y código.
    const html = await (await cache.match(SIN_CONEXION)).text();
    const recursos = [...new Set([...html.matchAll(/(?:href|src)="(\/_next\/static\/[^"]+)"/g)].map((m) => m[1]))];
    await Promise.all(recursos.map((r) => cache.add(r).catch(() => undefined)));
  })());
});

self.addEventListener('activate', (evento) => {
  evento.waitUntil((async () => {
    const nombres = await caches.keys();
    await Promise.all(nombres.filter((n) => n.startsWith('reynales-') && n !== CACHE).map((n) => caches.delete(n)));
    await self.clients.claim();
  })());
});

// El panel pide pasar a la versión nueva cuando la persona pulsa «Actualizar».
self.addEventListener('message', (evento) => {
  if (evento.data && evento.data.tipo === 'actualizar') self.skipWaiting();
});

const esFijo = (url) =>
  url.pathname.startsWith('/_next/static/') || url.pathname.startsWith('/iconos/') || url.pathname === '/logo.png';

self.addEventListener('fetch', (evento) => {
  const pedido = evento.request;
  if (pedido.method !== 'GET') return;
  const url = new URL(pedido.url);
  if (url.origin !== self.location.origin) return; // Supabase, mapas y otros servicios: directo a la red.

  // Navegación (abrir una página): siempre de la red; sin señal, la página «Sin conexión».
  if (pedido.mode === 'navigate') {
    evento.respondWith(fetch(pedido).catch(async () => (await caches.match(SIN_CONEXION)) || Response.error()));
    return;
  }

  // Archivos fijos con nombre único: primero lo guardado, si no, la red (y se guarda).
  if (esFijo(url)) {
    evento.respondWith((async () => {
      const guardado = await caches.match(pedido);
      if (guardado) return guardado;
      const respuesta = await fetch(pedido);
      if (respuesta.ok) {
        const cache = await caches.open(CACHE);
        cache.put(pedido, respuesta.clone());
      }
      return respuesta;
    })());
  }
  // Todo lo demás (datos de las páginas, acciones): pasa sin tocar y no se guarda.
});

// Centro de alarmas (E3): avisos al celular aunque el panel esté cerrado.
self.addEventListener('push', (evento) => {
  let d = {};
  try { d = evento.data ? evento.data.json() : {}; } catch { d = { cuerpo: evento.data ? evento.data.text() : '' }; }
  const titulo = d.titulo || 'Reynales · Pendientes';
  evento.waitUntil(self.registration.showNotification(titulo, {
    body: d.cuerpo || '',
    icon: '/iconos/icono-192.png',
    badge: '/iconos/icono-192.png',
    tag: d.etiqueta || undefined,
    renotify: Boolean(d.etiqueta),
    requireInteraction: Boolean(d.urgente),
    vibrate: d.urgente ? [300, 120, 300, 120, 300] : [200],
    data: { enlace: typeof d.enlace === 'string' && d.enlace.startsWith('/') ? d.enlace : '/pendientes' },
  }));
});

// Al tocar el aviso: si el panel ya está abierto, se usa esa ventana; si no, se abre.
self.addEventListener('notificationclick', (evento) => {
  evento.notification.close();
  const destino = new URL((evento.notification.data && evento.notification.data.enlace) || '/pendientes', self.location.origin).href;
  evento.waitUntil((async () => {
    const ventanas = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const v of ventanas) {
      if (new URL(v.url).origin === self.location.origin && 'focus' in v) {
        await v.focus();
        if ('navigate' in v) return v.navigate(destino).catch(() => self.clients.openWindow(destino));
        return undefined;
      }
    }
    return self.clients.openWindow(destino);
  })());
});
