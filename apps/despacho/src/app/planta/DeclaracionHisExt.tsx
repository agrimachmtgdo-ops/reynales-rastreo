'use client';
import { useId, useState, useTransition } from 'react';
import { sinCantidades } from '@/lib/operacionTurno';
import { kg1, lineasPrevia, resumenMovimientos, type PreviaHis } from '@/lib/revisionHise';
import { declararHisExt, guardarBorradorHis, previaHisExt, type DatosHis } from './accionesRevision';
import './declaracionHis.css';

const OPCIONES = [
  { id: 'pesado', titulo: 'Se pesó', ayuda: 'Kilos de la balanza' },
  { id: 'big_bags', titulo: 'Por big bags', ayuda: 'Cuántos y cuánto pesa cada uno' },
  { id: 'estimado', titulo: 'Estimado', ayuda: 'Con su fundamento' },
  { id: 'no_usado', titulo: 'No se usó', ayuda: 'Confirmar que no entró' },
] as const;
const VACIO: DatosHis = { metodo: '', kg: '', unidades: '', peso_unidad_kg: '', fundamento: '', es_total: '' };

/**
 * Declara cuánto HIS-EXT entró a la mezcla. Primero muestra el recálculo de la soya y los movimientos; solo al confirmar los
 * registra, una vez. Lo que no se declara queda pendiente: nunca pasa a cero.
 */
export default function DeclaracionHisExt({ turnoId, uid, silo, saldoKg, registradoKg = 0, avanza = false, borrador = null }: {
  turnoId: string; /** Identifica el envío: lo da el servidor en cada carga. */ uid: string; silo: string; /** null: hay un conteo físico abierto y el saldo no se muestra. */ saldoKg: number | null; registradoKg?: number; avanza?: boolean; borrador?: Record<string, string> | null;
}) {
  const [d, setD] = useState<DatosHis>({ ...VACIO, ...(borrador ?? {}) });
  const [previa, setPrevia] = useState<PreviaHis | null>(null);
  const [aviso, setAviso] = useState<{ ok: boolean; mensaje: string; campo?: string } | null>(null);
  const [ocupado, empezar] = useTransition();
  const id = useId();
  const cambiar = (campo: keyof DatosHis, valor: string) => { setD((x) => ({ ...x, [campo]: valor })); setPrevia(null); setAviso(null); };
  const pedir = (tarea: () => Promise<void>) => empezar(async () => {
    try { await tarea(); } catch {
      setAviso({ ok: false, mensaje: typeof navigator !== 'undefined' && !navigator.onLine ? 'Sin conexión: no se registró nada. Lo escrito sigue aquí.' : 'No se pudo completar. Lo escrito sigue aquí; intente de nuevo.' });
    }
  });
  const ver = () => pedir(async () => {
    const r = await previaHisExt(turnoId, d);
    if (r.ok) { setPrevia(r.previa); setAviso(null); } else { setPrevia(null); setAviso(r); }
  });
  const declarar = () => pedir(async () => {
    const r = await declararHisExt(turnoId, uid, d, previa?.huella ?? '');
    setAviso(r); setPrevia(null);
    if (r.ok) setD(VACIO);
  });
  const guardar = () => pedir(async () => setAviso(await guardarBorradorHis(turnoId, d)));
  const campo = (nombre: 'kg' | 'unidades' | 'peso_unidad_kg' | 'fundamento', etiqueta: string, ejemplo: string, opcional = false) => (
    <label className={nombre === 'fundamento' ? 'dh-ancho' : undefined}>{etiqueta}{opcional ? ' (opcional)' : ' *'}
      <input name={nombre} value={d[nombre]} onChange={(e) => cambiar(nombre, e.target.value)} inputMode={nombre === 'fundamento' ? undefined : 'decimal'} maxLength={nombre === 'fundamento' ? 200 : 9} autoComplete="off" placeholder={ejemplo}
        aria-invalid={aviso?.campo === nombre || undefined} aria-describedby={aviso?.campo === nombre ? `${id}-aviso` : undefined} /></label>
  );
  const lineas = previa ? lineasPrevia(previa) : [];
  const faltante = Number(previa?.despues?.faltante_kg ?? 0);
  return (
    <div className="dh">
      {saldoKg == null ? <p className="dh-nota"><strong>El saldo de {silo} no se muestra durante el conteo físico.</strong> Declare lo que usó este turno{registradoKg > 0 ? `; ya se declararon ${kg1(registradoKg)}` : ''}.</p>
        : <p className="dh-nota"><strong>Hay {kg1(saldoKg)} en {silo}.</strong> Es el saldo del silo, no lo que usó este turno{registradoKg > 0 ? `; ya se declararon ${kg1(registradoKg)}` : ''}.</p>}
      {saldoKg != null && saldoKg <= 0 && <p className="mensaje-aviso">No queda HIS-EXT en libros. Si este turno lo usó, primero corrija lo que declaró otro turno o registre el ingreso que falte. Si no lo usó, confírmelo: el resto se descuenta de soya.</p>}
      <fieldset className="dh-opciones" disabled={ocupado}>
        <legend>¿Cómo se conoce lo que se usó?</legend>
        {OPCIONES.filter((o) => saldoKg == null || saldoKg > 0 || o.id === 'no_usado').map((o) => (
          <label key={o.id} className={d.metodo === o.id ? 'elegida' : undefined}>
            <input type="radio" name={`${id}-metodo`} value={o.id} checked={d.metodo === o.id} onChange={() => cambiar('metodo', o.id)} />
            <span><strong>{o.id === 'no_usado' && registradoKg > 0 ? 'No se usó más' : o.titulo}</strong><small>{o.ayuda}</small></span>
          </label>
        ))}
      </fieldset>
      {d.metodo && (
        <fieldset className="dh-campos" disabled={ocupado}>
          <legend className="solo-lector">Datos de la declaración</legend>
          {(d.metodo === 'pesado' || d.metodo === 'estimado') && campo('kg', 'Kilos usados', 'Ej. 2.700')}
          {d.metodo === 'big_bags' && campo('unidades', 'Big bags', 'Ej. 3')}
          {d.metodo === 'big_bags' && campo('peso_unidad_kg', 'Kilos de cada uno', 'Ej. 900')}
          {campo('fundamento', { pesado: 'Balanza o boleta', big_bags: 'De dónde sale ese peso', estimado: 'En qué se basa', no_usado: 'Cómo se comprobó' }[d.metodo as 'pesado'] ?? 'Fundamento',
            { pesado: 'Ej. balanza de planta', big_bags: 'Ej. tres big bags pesados al llenarse', estimado: 'Ej. medio big bag por hora, según el jefe', no_usado: 'Ej. big bags contados, sin movimiento' }[d.metodo as 'pesado'] ?? '',
            d.metodo === 'pesado' || (d.metodo === 'no_usado' && registradoKg > 0))}
          {d.metodo !== 'no_usado' && (
            <label className="dh-total"><input type="checkbox" checked={d.es_total === '1'} onChange={(e) => cambiar('es_total', e.target.checked ? '1' : '')} />
              <span>Es todo el HIS-EXT del turno <small>Si no lo marca, el resto sigue por declarar.</small></span></label>
          )}
        </fieldset>
      )}
      {aviso && <p id={`${id}-aviso`} role={aviso.ok ? 'status' : 'alert'} className={aviso.ok ? 'mensaje-ok' : 'mensaje-error'}>{saldoKg == null && !aviso.ok ? sinCantidades(aviso.mensaje) : aviso.mensaje}</p>}
      {previa && (
        <div className="dh-previa" role="region" aria-label="Vista previa de la declaración">
          <h4>Esto cambiará al confirmar</h4>
          <table>
            <thead><tr><th scope="col">Cantidad</th><th scope="col" className="num">Ahora</th><th scope="col" className="num">Después</th></tr></thead>
            <tbody>{lineas.map((l) => <tr key={l.concepto} className={l.antes !== l.despues ? 'cambia' : undefined}><th scope="row">{l.concepto}</th><td className="num">{kg1(l.antes)}</td><td className="num">{kg1(l.despues)}</td></tr>)}</tbody>
          </table>
          <p>{saldoKg == null ? 'Los movimientos por lote no se muestran durante el conteo físico.' : resumenMovimientos(previa)}</p>
          {saldoKg != null && faltante > 0 && <p className="mensaje-aviso">En los silos faltan {kg1(faltante)} de soya para cubrir el cálculo: quedarán como diferencia por investigar.</p>}
        </div>
      )}
      <div className="dh-botones">
        {previa ? <button type="button" className="boton" onClick={declarar} disabled={ocupado}>{ocupado ? 'Registrando…' : 'Confirmar declaración'}</button>
          : <button type="button" className="boton" onClick={ver} disabled={ocupado || !d.metodo}>{ocupado ? 'Calculando…' : 'Ver qué cambia'}</button>}
        {avanza && d.metodo && <button type="button" className="boton secundario" onClick={guardar} disabled={ocupado}>Guardar avance</button>}
      </div>
    </div>
  );
}
