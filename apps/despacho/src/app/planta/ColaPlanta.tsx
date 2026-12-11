'use client';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useRef, useState } from 'react';
import { esperandoSenal, eventoParaEnviar, vaciarCola, type ItemCola, type ResultadoEnvio } from '@/lib/colaPlanta';
import {
  cerrarTurnoEnCola, envasar, registrarEvento, transferir, type EnvasadoNuevo, type EventoNuevo, type TransferenciaNueva,
} from './acciones';
import { anotarError, colaActual, pinDe, sacarDeCola, useCola } from './cola';

/**
 * Aviso «N registros esperando señal» en la barra de la tableta y envío automático: al volver la
 * señal, al abrir la pantalla y cada 20 segundos. Un registro que la base rechaza queda
 * marcado con su error (se ve en «Lo registrado» del turno) y no se reintenta.
 */
const SIN_PIN = 'La tableta se recargó antes de enviar y el PIN no se guarda en el equipo. Descarte este registro y vuelva a anotarlo con la firma del jefe.';

/** C5 · Cada tipo de registro va a su acción, con el mismo identificador (la base no lo duplica). */
async function enviarUno(item: ItemCola): Promise<ResultadoEnvio> {
  const e = eventoParaEnviar(item);
  const uid = item.evento.uid;
  if (e.tipo === 'envasado') {
    const { tipo: _t, ...datos } = e as unknown as EnvasadoNuevo & { tipo: string; pide_pin?: boolean };
    const pin = pinDe(uid);
    if (datos.pide_pin && !pin) return { ok: false, mensaje: SIN_PIN };
    delete datos.pide_pin;
    return envasar(item.turnoId, { ...datos, pin });
  }
  if (e.tipo === 'transferencia') {
    const { tipo: _t, ...datos } = e as unknown as TransferenciaNueva & { tipo: string };
    return transferir(item.turnoId, datos);
  }
  if (e.tipo === 'cierre') {
    const pin = pinDe(uid);
    if (!pin) return { ok: false, mensaje: SIN_PIN };
    return cerrarTurnoEnCola(item.turnoId, (e.entradas as [string, string][]) ?? [], pin);
  }
  return registrarEvento(item.turnoId, e as unknown as EventoNuevo);
}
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
    if (!colaActual().some((x) => !x.error)) return;
    ocupado.current = true;
    setEnviando(true);
    let enviados = 0;
    try {
      ({ enviados } = await vaciarCola({
        leer: colaActual,
        quitar: sacarDeCola,
        anotarError,
        enviarUno,
        enLinea: () => navigator.onLine,
        // Se publicó una versión nueva del panel: la acción vieja ya no existe. Se recarga la tableta
        // (una vez por minuto como máximo) y el registro sigue en la cola para enviarse con la versión nueva.
        detener: (e) => { if (!esVersionVieja(e)) return false; recargarUnaVez(); return true; },
      }));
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

  const pendientes = esperandoSenal(cola);
  const conError = cola.length - pendientes;
  if (!cola.length) return null;
  return (
    <span className={`pl-cola${conError ? ' con-error' : ''}`} role="status" aria-live="polite">
      {pendientes > 0 && <>{enviando ? 'Enviando ' : ''}{pendientes} registro{pendientes === 1 ? '' : 's'} esperando señal</>}
      {pendientes > 0 && conError > 0 && ' · '}
      {conError > 0 && <>{conError} con error</>}
    </span>
  );
}
