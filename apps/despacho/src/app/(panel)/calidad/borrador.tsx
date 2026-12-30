'use client';
import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react';
import { useRouter } from 'next/navigation';
import { useConfirmar } from '@/componentes/Confirmar';

/**
 * Borrador de UN formulario, guardado en este equipo con una clave por persona y operación: dos camiones, dos extrusoras o
 * dos lotes nunca comparten borrador. Lleva el identificador del envío: si se reintenta, la base no lo duplica.
 */
export function useBorrador<T extends object>(clave: string, inicial: T) {
  const [datos, poner] = useState<T & { uid: string }>(() => ({ ...inicial, uid: '' }));
  const [sucio, setSucio] = useState(false);
  const [recuperado, setRecuperado] = useState(false);
  const base = useRef(inicial);
  const ruta = `calidad:${clave}`;

  useEffect(() => {
    let previo: (T & { uid: string }) | null = null;
    try { previo = JSON.parse(localStorage.getItem(ruta) ?? 'null'); } catch { /* borrador ilegible o sin almacenamiento */ }
    // El borrador vive fuera de React: se lee una sola vez, al abrir el formulario.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    if (previo?.uid) { poner({ ...base.current, ...previo }); setSucio(true); setRecuperado(true); }
    else poner((d) => ({ ...d, uid: crypto.randomUUID() }));
  }, [ruta]);

  const cambiar = useCallback((c: Partial<T>) => {
    setSucio(true);
    poner((d) => {
      const n = { ...d, ...c };
      try { localStorage.setItem(ruta, JSON.stringify(n)); } catch { /* sin espacio: el formulario sigue igual */ }
      return n;
    });
  }, [ruta]);

  const limpiar = useCallback(() => {
    try { localStorage.removeItem(ruta); } catch { /* nada que borrar */ }
    setSucio(false); setRecuperado(false);
    poner({ ...base.current, uid: crypto.randomUUID() });
  }, [ruta]);

  return { datos, cambiar, limpiar, sucio, recuperado };
}

/** Avisa antes de salir con cambios sin guardar: al cerrar la pestaña y al pulsar cualquier enlace del panel. */
export function useAvisoSalida(sucio: boolean): ReactNode {
  const router = useRouter();
  const { pedir, dialogo } = useConfirmar();
  useEffect(() => {
    if (!sucio) return;
    const alCerrar = (e: BeforeUnloadEvent) => { e.preventDefault(); };
    const alPulsar = (e: MouseEvent) => {
      const a = (e.target as Element | null)?.closest?.('a[href]') as HTMLAnchorElement | null;
      if (!a || e.defaultPrevented || e.button !== 0 || e.ctrlKey || e.metaKey || e.shiftKey || a.target === '_blank' || a.origin !== location.origin || a.getAttribute('href')!.startsWith('#')) return;
      e.preventDefault(); e.stopPropagation();
      void pedir({ titulo: '¿Salir sin guardar?', texto: 'Lo escrito queda como borrador en este equipo; las fotos y archivos adjuntos no.', accion: 'Salir' }).then((r) => { if (r.ok) router.push(a.pathname + a.search + a.hash); });
    };
    window.addEventListener('beforeunload', alCerrar);
    document.addEventListener('click', alPulsar, true);
    return () => { window.removeEventListener('beforeunload', alCerrar); document.removeEventListener('click', alPulsar, true); };
  }, [sucio, pedir, router]);
  return dialogo;
}
