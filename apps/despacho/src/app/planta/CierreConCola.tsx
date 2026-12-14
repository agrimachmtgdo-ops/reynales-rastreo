'use client';
import { useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { esFaltaDeSenal, pendientesDe } from '@/lib/colaPlanta';
import { cerrarTurno } from './acciones';
import { encolar, guardarPin, useCola } from './cola';
import { nuevoUid } from './Teclado';
import CierreVivo, { type DatosCierre } from './CierreVivo';

const esRedireccion = (e: unknown) =>
  !!e && typeof e === 'object' && 'digest' in e && String((e as { digest: unknown }).digest).startsWith('NEXT_REDIRECT');

/**
 * C5 · Cerrar y firmar el turno con la cola de la tableta. Cada cierre lleva su identificador: un reintento
 * no se registra dos veces. Sin señal (o con registros del turno aún esperando señal) el cierre queda en la
 * cola, detrás de esos registros, y se envía solo al volver la señal. El PIN queda solo en la memoria de
 * la pantalla, nunca en el equipo.
 */
export default function CierreConCola({ turnoId, titulo, datos, aditivos, enProceso, novedades, firma, extra }: {
  turnoId: string; titulo: string; datos: DatosCierre;
  aditivos?: React.ReactNode; enProceso?: React.ReactNode; novedades: React.ReactNode; firma: React.ReactNode; extra?: React.ReactNode;
}) {
  const [uid, setUid] = useState(nuevoUid);
  // Obs. 27: horómetro con más horas que el turno abierto → el botón queda apagado (la base también lo rechaza).
  const [bloqueo, setBloqueo] = useState(false);
  const esperan = pendientesDe(useCola(), turnoId).filter((x) => !x.error);
  const cierreEnCola = esperan.some((x) => x.evento.tipo === 'cierre');
  const otros = esperan.filter((x) => x.evento.tipo !== 'cierre').length;

  function aCola(datos: FormData): Resultado {
    const entradas = [...datos.entries()]
      .filter((e): e is [string, string] => typeof e[1] === 'string' && e[0] !== 'pin' && !e[0].startsWith('$'));
    const pin = String(datos.get('pin') ?? '');
    const ok = encolar({
      turnoId, evento: { uid, tipo: 'cierre', entradas }, creado: new Date().toISOString(),
      titulo: 'Cierre del turno', detalle: titulo,
    });
    if (!ok) return { ok: false, mensaje: 'Sin señal y este equipo no pudo guardar el cierre. Vuelva a intentar cuando tenga señal.' };
    guardarPin(uid, pin);
    setUid(nuevoUid());
    return { ok: true, mensaje: 'Sin señal: el cierre quedó guardado en este equipo y se enviará solo cuando vuelva la señal, después de los registros pendientes. No recargue la página hasta que se envíe.' };
  }

  async function accion(previo: Resultado | null, datos: FormData): Promise<Resultado> {
    datos.set('uid', uid);
    // Validación mínima antes de guardar en la cola (lo demás lo revisa la base al enviar).
    if (!/^[0-9]{4,8}$/.test(String(datos.get('pin') ?? ''))) {
      return { ok: false, mensaje: 'Escriba el PIN del jefe de turno (4 a 8 números).', campo: 'pin', errorCampo: 'De 4 a 8 números.' };
    }
    if (otros > 0 || (typeof navigator !== 'undefined' && !navigator.onLine)) return aCola(datos);
    try {
      return await cerrarTurno(turnoId, previo, datos);
    } catch (e) {
      if (esRedireccion(e)) throw e;
      if (esFaltaDeSenal(e, typeof navigator === 'undefined' || navigator.onLine)) return aCola(datos);
      throw e;
    }
  }

  if (cierreEnCola) {
    return (
      <div role="status" className="mensaje-ok pl-guardado-tableta">
        El cierre de este turno está guardado en este equipo y se enviará solo cuando vuelva la señal
        {otros > 0 ? `, después de ${otros} registro${otros === 1 ? '' : 's'} pendiente${otros === 1 ? '' : 's'}` : ''}. No recargue la página hasta que se envíe.
      </div>
    );
  }
  return (
    <FormularioAccion accion={accion} boton="Cerrar y entregar el turno" claseBoton="boton pt-boton-cerrar" clase="tn-form-cierre pt-cierre-form" botonApagado={bloqueo}>
      {otros > 0 && (
        <p role="status" className="mensaje-ok pl-guardado-tableta">
          Hay {otros} registro{otros === 1 ? '' : 's'} de este turno esperando señal. Puede cerrar igual: el cierre se guarda en este equipo y se envía después de ellos.
        </p>
      )}
      <CierreVivo datos={datos} onBloqueo={setBloqueo} aditivos={aditivos} enProceso={enProceso} novedades={novedades} firma={firma} extra={extra} />
    </FormularioAccion>
  );
}
