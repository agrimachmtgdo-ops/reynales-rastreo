'use client';
import { useEffect, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { crearClienteNavegador } from '@/lib/supabase/client';

/** Respaldo: el «Sin conexión» depende del tiempo, no de un cambio en la base, así que se relee cada 15 s. */
const RESPALDO_MS = 15_000;

/**
 * Mantiene al día el Centro de control: cada cambio en iot_latest_state (tiempo real) recarga la página
 * como máximo una vez cada 3 s; además, cada 15 s y al volver a la pestaña.
 */
export default function EnVivoExtrusoras() {
  const router = useRouter();
  const [conectado, setConectado] = useState(false);
  const ultimo = useRef(0);
  const pendiente = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(() => {
    const refrescar = () => {
      if (document.visibilityState !== 'visible' || pendiente.current) return;
      const espera = Math.max(0, ultimo.current + 3_000 - Date.now());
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
    const reloj = setInterval(refrescar, RESPALDO_MS);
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
