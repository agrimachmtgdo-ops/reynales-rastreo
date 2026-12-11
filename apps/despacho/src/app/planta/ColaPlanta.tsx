'use client';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useRef, useState } from 'react';
import { esperandoSenal, eventoParaEnviar, necesitaPin, vaciarCola, type ItemCola, type ResultadoEnvio } from '@/lib/colaPlanta';
import {
  cerrarTurnoEnCola, envasar, registrarEvento, transferir, type EnvasadoNuevo, type EventoNuevo, type TransferenciaNueva,
} from './acciones';
import { anotarError, colaActual, EVENTO_REINTENTAR, pinDe, reintentarErrores, sacarDeCola, useCola } from './cola';

/**
 * Aviso «N registros esperando señal» en la barra de la tableta y envío automático: al volver la
 * señal, al abrir la pantalla y cada 20 segundos. Un registro que la base rechaza queda
 * marcado con su error (se ve en «Lo registrado» del turno) y no se reintenta.
 */
// El PIN no se guarda en la tableta: si se recargó antes de enviar, se pide de nuevo (no se marca como error).
const SIN_PIN = 'Falta la firma del jefe (la tableta se recargó y el PIN no se guarda en el equipo): escriba su PIN para enviar.';

/** C5 · Cada tipo de registro va a su acción, con el mismo identificador (la base no lo duplica). */
async function enviarUno(item: ItemCola): Promise<ResultadoEnvio> {
  const e = eventoParaEnviar(item);
  const uid = item.evento.uid;
  if (e.tipo === 'envasado') {
    const { tipo: _t, ...datos } = e as unknown as EnvasadoNuevo & { tipo: string; pide_pin?: boolean };
    const pin = pinDe(uid);
    if (datos.pide_pin && !pin) return { ok: false, mensaje: SIN_PIN, pidePin: true };
    delete datos.pide_pin;
    return envasar(item.turnoId, { ...datos, pin });
  }
  if (e.tipo === 'transferencia') {
    const { tipo: _t, ...datos } = e as unknown as TransferenciaNueva & { tipo: string };
    return transferir(item.turnoId, datos);
  }
  if (e.tipo === 'cierre') {
    const pin = pinDe(uid);
    if (!pin) return { ok: false, mensaje: SIN_PIN, pidePin: true };
    return cerrarTurnoEnCola(item.turnoId, (e.entradas as [string, string][]) ?? [], pin);
  }
  return registrarEvento(item.turnoId, e as unknown as EventoNuevo);
}
const esVersionVieja = (e: unknown) => /server action/i.test(e instanceof Error ? e.message : String(e));
/** ¿Hay registros firmados cuyo PIN está solo en la memoria de esta pantalla? Recargar lo borraría. */
const hayPinEnMemoria = () => colaActual().some((x) => !x.error && necesitaPin(x) && !!pinDe(x.evento.uid));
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
  const [sinSesion, setSinSesion] = useState(false);
  // Versión nueva publicada con registros firmados en cola: no se recarga sola (borraría los PIN de la memoria).
  const [versionNueva, setVersionNueva] = useState(false);
  const ocupado = useRef(false);

  const enviar = useCallback(async () => {
    if (ocupado.current || (typeof navigator !== 'undefined' && !navigator.onLine)) return;
    if (!colaActual().some((x) => !x.error)) return;
    ocupado.current = true;
    setEnviando(true);
    let enviados = 0;
    try {
      let sesion: boolean | undefined;
      ({ enviados, sinSesion: sesion } = await vaciarCola({
        leer: colaActual,
        quitar: sacarDeCola,
        anotarError,
        enviarUno,
        enLinea: () => navigator.onLine,
        // Se publicó una versión nueva del panel: la acción vieja ya no existe. Se recarga la tableta
        // (una vez por minuto como máximo) y el registro sigue en la cola para enviarse con la versión nueva.
        // Con registros firmados en cola, avisa y espera a que el jefe decida actualizar (al recargar se pide el PIN de nuevo).
        detener: (e) => {
          if (!esVersionVieja(e)) return false;
          if (hayPinEnMemoria()) setVersionNueva(true); else recargarUnaVez();
          return true;
        },
      }));
      // Sesión vencida o sin permiso: nada se marcó como error; se avisa para iniciar sesión.
      setSinSesion(!!sesion);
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
    window.addEventListener(EVENTO_REINTENTAR, alVolver);
    const reloj = window.setInterval(alVolver, 20_000);
    return () => {
      window.removeEventListener('online', alVolver);
      window.removeEventListener(EVENTO_REINTENTAR, alVolver);
      window.clearInterval(reloj);
    };
  }, [enviar]);

  const pendientes = esperandoSenal(cola);
  const conError = cola.length - pendientes;
  if (!cola.length) return null;
  const firmas = cola.filter((x) => x.pidePin).length;
  return (
    <span className={`pl-cola${conError || sinSesion ? ' con-error' : ''}`} role="status" aria-live="polite">
      {pendientes > 0 && <>{enviando ? 'Enviando ' : ''}{pendientes} registro{pendientes === 1 ? '' : 's'} esperando {sinSesion ? 'sesión' : 'señal'}</>}
      {pendientes > 0 && conError > 0 && ' · '}
      {conError - firmas > 0 && <>{conError - firmas} con error</>}
      {conError - firmas > 0 && firmas > 0 && ' · '}
      {firmas > 0 && <>{firmas} esperando el PIN del jefe</>}
      {sinSesion && <> · <a href="/login">La sesión venció: inicie sesión</a> para enviarlos</>}
      {versionNueva && <> · Hay una versión nueva del panel. Al actualizar se pedirá otra vez el PIN de los registros firmados.{' '}
        <button type="button" className="boton secundario boton-chico" onClick={() => window.location.reload()}>Actualizar ahora</button></>}
      {(conError > 0 || sinSesion) && <>{' '}<button type="button" className="boton secundario boton-chico" onClick={() => { setSinSesion(false); reintentarErrores(); }}>Reintentar</button></>}
    </span>
  );
}
