'use client';
import Link from 'next/link';
import { horaBolivia } from '@/lib/turnos';
import { pendientesDe } from '@/lib/colaPlanta';
import { sacarDeCola, useCola } from './cola';

/** Eventos de este turno guardados en la tableta que aún no llegan a la base («sin enviar»). */
export function PendientesTurno({ turnoId }: { turnoId: string }) {
  const items = pendientesDe(useCola(), turnoId);
  if (!items.length) return null;
  return (
    <ul className="pl-registro pl-registro-cola">
      {[...items].reverse().map((x) => (
        <li key={x.evento.uid} className={`pl-evento pl-evento-cola${x.error ? ' con-error' : ''}`}>
          <strong>{x.titulo}</strong>
          <span>{[x.detalle, horaBolivia(x.creado), x.error ? 'no se registró' : 'sin enviar'].filter(Boolean).join(' · ')}</span>
          {x.error && (<>
            <span className="pl-evento-anulado">{x.error}</span>
            <button type="button" className="boton secundario boton-chico" onClick={() => sacarDeCola(x.evento.uid)}>Descartar</button>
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
      <p>La base los rechazó (no es falta de señal). Anótelos de nuevo en el turno que corresponde si hace falta, y descártelos aquí.</p>
      <ul className="pl-registro pl-registro-cola">
        {items.map((x) => (
          <li key={x.evento.uid} className="pl-evento pl-evento-cola con-error">
            <strong>{x.titulo}</strong>
            <span>{[x.detalle, horaBolivia(x.creado)].filter(Boolean).join(' · ')}</span>
            <span className="pl-evento-anulado">{x.error}</span>
            <button type="button" className="boton secundario boton-chico" onClick={() => sacarDeCola(x.evento.uid)}>Descartar</button>
          </li>
        ))}
      </ul>
    </section>
  );
}
