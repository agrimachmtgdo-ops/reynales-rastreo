'use client';
import { useEffect, useState, useTransition } from 'react';
import { desuscribirAvisos, suscribirAvisos } from './acciones';

type Estado = 'cargando' | 'no_soportado' | 'sin_clave' | 'bloqueado' | 'inactivo' | 'activo';

const clave = (base64: string) => {
  const relleno = '='.repeat((4 - (base64.length % 4)) % 4);
  const bruto = atob((base64 + relleno).replace(/-/g, '+').replace(/_/g, '/'));
  return Uint8Array.from(bruto, (c) => c.charCodeAt(0));
};
const b64 = (b: ArrayBuffer | null) => (b ? btoa(String.fromCharCode(...new Uint8Array(b))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '') : '');

/** Esperar al service worker del panel (solo existe en la versión publicada), sin quedarse colgado. */
async function registro(): Promise<ServiceWorkerRegistration | null> {
  const r = await navigator.serviceWorker.getRegistration('/');
  if (r) return r;
  return Promise.race([navigator.serviceWorker.ready, new Promise<null>((ok) => setTimeout(() => ok(null), 4000))]);
}

/**
 * E3 · «Recibir avisos en este celular»: suscribe este navegador a los avisos (Web Push), una vez por celular.
 * Urgentes a cualquier hora; «Por decidir» y «Escaladas» fuera del horario de silencio.
 */
export default function ActivarAvisos({ vapid, silencio, texto }: { vapid: string | null; silencio: { desde: string; hasta: string }; texto?: string }) {
  const [estado, setEstado] = useState<Estado>('cargando');
  const [mensaje, setMensaje] = useState<{ ok: boolean; texto: string } | null>(null);
  const [pendiente, iniciar] = useTransition();

  useEffect(() => {
    (async () => {
      if (!('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) return setEstado('no_soportado');
      if (!vapid) return setEstado('sin_clave');
      if (Notification.permission === 'denied') return setEstado('bloqueado');
      const r = await registro();
      const s = await r?.pushManager.getSubscription();
      setEstado(s ? 'activo' : 'inactivo');
    })().catch(() => setEstado('no_soportado'));
  }, [vapid]);

  const activar = () => iniciar(async () => {
    setMensaje(null);
    try {
      const permiso = await Notification.requestPermission();
      if (permiso !== 'granted') {
        setEstado(permiso === 'denied' ? 'bloqueado' : 'inactivo');
        return;
      }
      const r = await registro();
      if (!r) {
        setMensaje({ ok: false, texto: 'Abra el panel instalado (o recargue la página) e intente de nuevo.' });
        return;
      }
      const s = (await r.pushManager.getSubscription()) ?? await r.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: clave(vapid!) });
      const res = await suscribirAvisos({ endpoint: s.endpoint, p256dh: b64(s.getKey('p256dh')), auth: b64(s.getKey('auth')), agente: navigator.userAgent });
      setMensaje({ ok: res.ok, texto: res.mensaje });
      if (res.ok) setEstado('activo');
      else await s.unsubscribe().catch(() => undefined);
    } catch {
      setMensaje({ ok: false, texto: 'No se pudieron activar los avisos en este navegador.' });
    }
  });

  const desactivar = () => iniciar(async () => {
    setMensaje(null);
    const r = await registro();
    const s = await r?.pushManager.getSubscription();
    if (s) {
      const res = await desuscribirAvisos(s.endpoint);
      await s.unsubscribe().catch(() => undefined);
      setMensaje({ ok: res.ok, texto: res.mensaje });
    }
    setEstado('inactivo');
  });

  if (estado === 'cargando' || estado === 'sin_clave') return null;

  if (estado === 'activo') {
    return (
      <div className="alr-avisos-activos">
        <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M22 11.1V12a10 10 0 1 1-5.9-9.1" /><path d="m22 4-10 10-3-3" /></svg>
        <strong>Avisos activos en este celular</strong>
        <button type="button" className="boton-texto" disabled={pendiente} onClick={desactivar}>Dejar de recibir</button>
        {mensaje && !mensaje.ok && <span className="alr-error" role="status">{mensaje.texto}</span>}
      </div>
    );
  }

  return (
    <section className="alr-avisos" aria-labelledby="alr-avisos-titulo">
      <div className="alr-avisos-cabeza">
        <span className="alr-avisos-icono" aria-hidden="true">
          <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><rect x="5" y="2" width="14" height="20" rx="2" /><path d="M12 18h.01" /></svg>
        </span>
        <div>
          <strong id="alr-avisos-titulo">Recibir avisos en este celular</strong>
          <small>Aunque el panel esté cerrado</small>
        </div>
      </div>
      <p>{texto ?? `Urgentes a cualquier hora. «Por decidir» y «Escaladas» de ${silencio.hasta} a ${silencio.desde}; las de la noche llegan en el resumen de la mañana.`}</p>
      {estado === 'no_soportado' ? (
        <p className="alr-avisos-nota">Este navegador no recibe avisos. En Android use Chrome con el panel instalado.</p>
      ) : estado === 'bloqueado' ? (
        <p className="alr-avisos-nota">Los avisos están bloqueados para este sitio. Actívelos en la configuración del navegador (candado junto a la dirección → Notificaciones → Permitir) y vuelva aquí.</p>
      ) : (
        <>
          <button type="button" className="boton" disabled={pendiente} onClick={activar}>{pendiente ? 'Activando…' : 'Activar avisos'}</button>
          <p className="alr-avisos-nota">El celular le pedirá permiso. Para quitarlos: «Dejar de recibir» aquí mismo.</p>
        </>
      )}
      {mensaje && <span className={mensaje.ok ? 'alr-ok' : 'alr-error'} role="status">{mensaje.texto}</span>}
    </section>
  );
}
