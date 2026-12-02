'use client';
import { useEffect, useRef, useState } from 'react';
import { usePathname } from 'next/navigation';

const VERSION = process.env.NEXT_PUBLIC_VERSION_APP ?? 'local';
/** Interruptor de emergencia: con NEXT_PUBLIC_PWA_APAGADA=1 en Netlify se quita el service worker de todos los equipos. */
const APAGADA = process.env.NEXT_PUBLIC_PWA_APAGADA === '1';

/**
 * Registra el service worker del panel y, cuando hay una publicación nueva, muestra
 * «Hay una versión nueva · Actualizar» en lugar de quedarse con la versión vieja.
 */
/** Páginas públicas para clientes: no instalan la app del panel ni muestran sus avisos. */
const esPaginaCliente = (ruta: string | null) => !!ruta && ruta.startsWith('/seguimiento/');

export default function RegistroApp() {
  const cliente = esPaginaCliente(usePathname());
  const [nueva, setNueva] = useState<ServiceWorker | null>(null);
  const recargando = useRef(false);

  useEffect(() => {
    if (cliente || !('serviceWorker' in navigator) || process.env.NODE_ENV !== 'production') return;
    if (APAGADA) {
      navigator.serviceWorker.getRegistrations().then((rs) => rs.forEach((r) => r.unregister())).catch(() => undefined);
      return;
    }
    let registro: ServiceWorkerRegistration | undefined;
    const vigilar = (r: ServiceWorkerRegistration) => {
      // Ya había una versión esperando (se publicó mientras la app estaba cerrada).
      if (r.waiting && navigator.serviceWorker.controller) setNueva(r.waiting);
      r.addEventListener('updatefound', () => {
        const w = r.installing;
        w?.addEventListener('statechange', () => {
          if (w.state === 'installed' && navigator.serviceWorker.controller) setNueva(w);
        });
      });
    };
    navigator.serviceWorker.register(`/sw.js?v=${encodeURIComponent(VERSION)}`, { scope: '/' })
      .then((r) => { registro = r; vigilar(r); })
      .catch(() => undefined);
    // Al pasar a la versión nueva, se recarga una sola vez.
    const alCambiar = () => {
      if (recargando.current) return;
      recargando.current = true;
      window.location.reload();
    };
    navigator.serviceWorker.addEventListener('controllerchange', alCambiar);
    // Al volver a la app, revisa si hay publicación nueva.
    const alVolver = () => { if (document.visibilityState === 'visible') registro?.update().catch(() => undefined); };
    document.addEventListener('visibilitychange', alVolver);
    return () => {
      navigator.serviceWorker.removeEventListener('controllerchange', alCambiar);
      document.removeEventListener('visibilitychange', alVolver);
    };
  }, [cliente]);

  if (!nueva || cliente) return null;
  return (
    <div className="aviso-version" role="status">
      <span>Hay una versión nueva del panel.</span>
      <button type="button" className="boton boton-chico" onClick={() => nueva.postMessage({ tipo: 'actualizar' })}>Actualizar</button>
    </div>
  );
}
