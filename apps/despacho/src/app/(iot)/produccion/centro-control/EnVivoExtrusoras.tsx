'use client';
import { useEffect, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { crearClienteNavegador } from '@/lib/supabase/client';

/** Entre dos recargas, al menos 15 s: el ESP32 envía cada 15 s y los relojes corren solos en el navegador. */
const MINIMO_MS = 15_000;
/** Respaldo si el tiempo real se corta: se relee si pasó 1 minuto sin recargar. */
const RESPALDO_MS = 60_000;

/**
 * Mantiene al día el Centro de control: cada cambio en iot_latest_state (tiempo real) recarga la página
 * como máximo una vez cada 15 s; además, si pasó 1 minuto sin recargar y al volver a la pestaña.
 * El «Sin conexión» y los relojes los calcula el navegador con la hora, sin recargar.
 */
export default function EnVivoExtrusoras() {
  const router = useRouter();
  const [conectado, setConectado] = useState(false);
  const ultimo = useRef(0);
  const pendiente = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(() => {
    ultimo.current = Date.now(); // la página recién se leyó
    const refrescar = () => {
      if (document.visibilityState !== 'visible' || pendiente.current) return;
      const espera = Math.max(0, ultimo.current + MINIMO_MS - Date.now());
      pendiente.current = setTimeout(() => {
        pendiente.current = null;
        ultimo.current = Date.now();
        router.refresh();
      }, espera);
    };
    const supabase = crearClienteNavegador();
    const canal = supabase
      .channel('centro-control')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'iot_latest_state' }, refrescar)
      .subscribe((estado) => setConectado(estado === 'SUBSCRIBED'));
    const reloj = setInterval(() => { if (Date.now() - ultimo.current >= RESPALDO_MS) refrescar(); }, MINIMO_MS);
    document.addEventListener('visibilitychange', refrescar);
    return () => {
      clearInterval(reloj);
      document.removeEventListener('visibilitychange', refrescar);
      if (pendiente.current) clearTimeout(pendiente.current);
      supabase.removeChannel(canal);
    };
  }, [router]);

  return <span className={`cc-vivo ${conectado ? 'cc-vivo-si' : ''}`}>{conectado ? 'En vivo' : 'Conectando…'}</span>;
}
