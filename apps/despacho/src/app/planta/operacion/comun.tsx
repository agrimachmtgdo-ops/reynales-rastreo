'use client';
import { useState } from 'react';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { guardarYEnviar } from '../cola';
import { nuevoUid } from '../Teclado';

export const kg = (n: number | null | undefined, d = 1) => (n == null ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: d })} kg`);
export const leerNumero = (t: string) => { const x = t.trim().replace(/\.(?=\d{3}(\D|$))/g, '').replace(',', '.'); return x === '' || !Number.isFinite(Number(x)) ? null : Number(x); };

/** Guarda en la cola del equipo y pide el envío: el mismo camino con señal o sin ella. */
export function usarRegistro(turnoId: string) {
  const [aviso, setAviso] = useState<{ ok: boolean; texto: string } | null>(null);
  function registrar(evento: { tipo: string } & Record<string, unknown>, titulo: string, detalle = ''): boolean {
    const ok = guardarYEnviar({ turnoId, evento: { uid: nuevoUid(), ...evento }, creado: new Date().toISOString(), titulo, detalle });
    setAviso(ok ? { ok: true, texto: `Guardado: ${titulo}.${navigator.onLine ? '' : ' Sin señal: saldrá solo cuando vuelva.'}` }
      : { ok: false, texto: 'Este equipo no pudo guardar el registro. Anótelo en papel y avise a Producción.' });
    return ok;
  }
  return { registrar, aviso, setAviso };
}
export function Aviso({ a }: { a: { ok: boolean; texto: string } | null }) {
  return a ? <p role="status" className={a.ok ? 'mensaje-ok' : 'mensaje-error'}>{a.texto}</p> : null;
}

export function Seccion({ id, titulo, estado, accion, children }: { id: string; titulo: string; estado?: React.ReactNode; accion?: React.ReactNode; children: React.ReactNode }) {
  return (
    <section className="tarjeta ot-seccion" id={id} aria-labelledby={`${id}-t`} tabIndex={-1}>
      <div className="ot-cabeza"><h2 id={`${id}-t`}>{titulo}</h2>{estado}{accion}</div>
      {children}
    </section>
  );
}
export const Etiqueta = ({ clase, children }: { clase: string; children: React.ReactNode }) => <span className={`ot-etiqueta ${clase}`}>{children}</span>;

/** Hora real del hecho. Vacía: vale el momento en que se guarda. */
export function CampoHora({ valor, cambiar, etiqueta = 'Hora real', obligatoria = false }: { valor: string; cambiar: (v: string) => void; etiqueta?: string; obligatoria?: boolean }) {
  return (
    <label>{etiqueta}{obligatoria ? ' *' : ''}
      <span className="ot-hora"><input type="time" value={valor} required={obligatoria} onChange={(e) => cambiar(e.target.value)} />
        <button type="button" className="boton secundario boton-chico" onClick={() => cambiar(horaLaPaz(Date.now()))}>Ahora</button></span>
      <small>{obligatoria ? 'La hora en que ocurrió.' : 'Vacía: el momento en que guarda.'}</small>
    </label>
  );
}
/** Hora del hecho y, si se cargó más tarde, la de registro. */
export function HoraDoble({ real, registro }: { real: string; registro: string }) {
  const tarde = Date.parse(registro) - Date.parse(real) > 5 * 60_000;
  return <time dateTime={real}>{horaLaPaz(real)}{tarde && <small> registrado {horaLaPaz(registro)}</small>}</time>;
}
