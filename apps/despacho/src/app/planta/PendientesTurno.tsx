'use client';
import Link from 'next/link';
import { horaBolivia } from '@/lib/turnos';
import { pendientesDe } from '@/lib/colaPlanta';
import { useState } from 'react';
import { firmarYReintentar, reintentar, sacarDeCola, useCola } from './cola';
import type { ItemCola } from '@/lib/colaPlanta';

/**
 * C5 · Acciones de un registro que no se envió: si falta la firma del jefe, se pide el PIN (queda solo en memoria)
 * y se vuelve a enviar; si la base lo rechazó, «Reintentar» o «Descartar».
 */
function AccionesRegistro({ x }: { x: ItemCola }) {
  const [pin, setPin] = useState('');
  if (x.pidePin) {
    return (
      <form className="pl-pin-cola" onSubmit={(e) => { e.preventDefault(); if (/^[0-9]{4,6}$/.test(pin)) { firmarYReintentar(x.evento.uid, pin); setPin(''); } }}>
        <label>PIN del jefe <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
          <input type="password" inputMode="numeric" autoComplete="off" pattern="[0-9]{4,6}" maxLength={6} required aria-required="true"
            value={pin} onChange={(e) => setPin(e.target.value.replace(/\D/g, ''))} />
        </label>
        <button type="submit" className="boton boton-chico" disabled={!/^[0-9]{4,6}$/.test(pin)}>Firmar y enviar</button>
        <button type="button" className="boton secundario boton-chico" onClick={() => sacarDeCola(x.evento.uid)}>Descartar</button>
      </form>
    );
  }
  return (<>
    <button type="button" className="boton boton-chico" onClick={() => reintentar(x.evento.uid)}>Reintentar</button>
    <button type="button" className="boton secundario boton-chico" onClick={() => sacarDeCola(x.evento.uid)}>Descartar</button>
  </>);
}

/** Eventos de este turno guardados en la tableta que aún no llegan a la base («sin enviar»). */
export function PendientesTurno({ turnoId }: { turnoId: string }) {
  const items = pendientesDe(useCola(), turnoId);
  if (!items.length) return null;
  return (
    <ul className="pl-registro pl-registro-cola">
      {[...items].reverse().map((x) => (
        <li key={x.evento.uid} className={`pl-evento pl-evento-cola${x.error ? ' con-error' : ''}`}>
          <strong>{x.titulo}</strong>
          <span>{[x.detalle, horaBolivia(x.creado), x.pidePin ? 'falta la firma' : x.error ? 'no se registró' : 'sin enviar'].filter(Boolean).join(' · ')}</span>
          {x.error && (<>
            <span className="pl-evento-anulado">{x.error}</span>
            <AccionesRegistro x={x} />
          </>)}
        </li>
      ))}
    </ul>
  );
}

/**
 * Cerrar el turno solo sin registros con error. C5: los que solo esperan señal ya no bloquean: el cierre
 * se guarda en la cola detrás de ellos (CierreConCola).
 */
export function SinPendientes({ turnoId, children }: { turnoId: string; children: React.ReactNode }) {
  const errores = pendientesDe(useCola(), turnoId).filter((x) => x.error).length;
  if (!errores) return <>{children}</>;
  return (
    <div role="alert" className="mensaje-error pl-bloqueo-cierre">
      <strong>No se puede cerrar todavía.</strong>{' '}
      {`Hay ${errores} registro${errores === 1 ? '' : 's'} con error: revíselo${errores === 1 ? '' : 's'} y descárte${errores === 1 ? 'lo' : 'los'} en «Lo registrado». `}
      <Link href={`/planta/${turnoId}`}>Volver al turno</Link>
    </div>
  );
}

/**
 * Pantalla de inicio de la tableta (T0): los registros que la base rechazó, de cualquier turno, con
 * «Descartar». Así un registro de un turno ya cerrado o vencido no queda trabado en la tableta.
 */
export function ErroresCola() {
  const items = useCola().filter((x) => x.error);
  if (!items.length) return null;
  return (
    <section className="pl-errores-cola" role="alert">
      <strong>{items.length === 1 ? 'Un registro no se guardó' : `${items.length} registros no se guardaron`}</strong>
      <p>No es falta de señal. Si falta la firma, escriba el PIN del jefe; si la base los rechazó, pulse «Reintentar» o anótelos de nuevo en el turno que corresponde y descártelos aquí.</p>
      <ul className="pl-registro pl-registro-cola">
        {items.map((x) => (
          <li key={x.evento.uid} className="pl-evento pl-evento-cola con-error">
            <strong>{x.titulo}</strong>
            <span>{[x.detalle, horaBolivia(x.creado)].filter(Boolean).join(' · ')}</span>
            <span className="pl-evento-anulado">{x.error}</span>
            <AccionesRegistro x={x} />
          </li>
        ))}
      </ul>
    </section>
  );
}
