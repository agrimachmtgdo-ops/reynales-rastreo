'use client';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useRef, useState } from 'react';
import { esFaltaDeSenal, eventoParaEnviar } from '@/lib/colaPlanta';
import { registrarEvento, type EventoNuevo } from './acciones';
import { anotarError, colaActual, sacarDeCola, useCola } from './cola';

/**
 * Aviso «N eventos sin enviar» en la barra de la tableta y envío automático: al volver la
 * señal, al abrir la pantalla y cada 20 segundos. Un evento que la base rechaza queda
 * marcado con su error (se ve en «Lo registrado» del turno) y no se reintenta.
 */
const esVersionVieja = (e: unknown) => /server action/i.test(e instanceof Error ? e.message : String(e));
function recargarUnaVez() {
  try {
    const clave = 'reynales.planta.recarga';
    const antes = Number(window.sessionStorage.getItem(clave) ?? 0);
    if (Date.now() - antes < 60_000) return;
    window.sessionStorage.setItem(clave, String(Date.now()));
  } catch { /* sin almacenamiento: se recarga igual */ }
  window.location.reload();
}

export default function ColaPlanta() {
  const router = useRouter();
  const cola = useCola();
  const [enviando, setEnviando] = useState(false);
  const ocupado = useRef(false);

  const enviar = useCallback(async () => {
    if (ocupado.current || (typeof navigator !== 'undefined' && !navigator.onLine)) return;
    const items = colaActual().filter((x) => !x.error);
    if (!items.length) return;
    ocupado.current = true;
    setEnviando(true);
    let enviados = 0;
    try {
      for (const item of items) {
        try {
          const r = await registrarEvento(item.turnoId, eventoParaEnviar(item) as unknown as EventoNuevo);
          if (r.ok) { sacarDeCola(item.evento.uid); enviados += 1; } else anotarError(item.evento.uid, r.mensaje);
        } catch (e) {
          if (esFaltaDeSenal(e, navigator.onLine)) break; // sigue sin señal: se reintenta después
          // Se publicó una versión nueva del panel: la acción vieja ya no existe. Se recarga la tableta
          // (una vez por minuto como máximo) y el evento sigue en la cola para enviarse con la versión nueva.
          if (esVersionVieja(e)) { recargarUnaVez(); break; }
          anotarError(item.evento.uid, 'No se pudo enviar. Revise el registro.');
        }
      }
    } finally {
      ocupado.current = false;
      setEnviando(false);
      if (enviados) router.refresh();
    }
  }, [router]);

  useEffect(() => {
    void enviar();
    const alVolver = () => void enviar();
    window.addEventListener('online', alVolver);
    const reloj = window.setInterval(alVolver, 20_000);
    return () => {
      window.removeEventListener('online', alVolver);
      window.clearInterval(reloj);
    };
  }, [enviar]);

  const pendientes = cola.filter((x) => !x.error).length;
  const conError = cola.length - pendientes;
  if (!cola.length) return null;
  return (
    <span className={`pl-cola${conError ? ' con-error' : ''}`} role="status" aria-live="polite">
      {pendientes > 0 && <>{enviando ? 'Enviando ' : ''}{pendientes} evento{pendientes === 1 ? '' : 's'} sin enviar</>}
      {pendientes > 0 && conError > 0 && ' · '}
      {conError > 0 && <>{conError} con error</>}
    </span>
  );
}
