'use client';
import type { MovimientosOp } from '@/lib/operacionTurno';
import { Etiqueta, Seccion, kg } from './comun';

const TIPO: Record<string, string> = { consumo: 'Consumo', llenado: 'Entrada a silo' };
const CLASE: Record<string, string> = { aditivo: 'ingredientes', materia_prima: 'soya', subproducto: 'HIS-EXT' };

/** Registros frente a movimientos: cada consumo descuenta una sola vez. Solo supervisión, y se oculta durante un conteo. */
export default function Movimientos({ m }: { m: MovimientosOp }) {
  if (!m.visible) return m.motivo === 'conteo' ? <Seccion id="ot-movimientos" titulo="Consumos y movimientos"><p className="ayuda">Hay un conteo físico abierto: los saldos no se muestran a quien opera la planta.</p></Seccion> : null;
  const c = m.conciliacion ?? [], mal = c.filter((x) => Math.abs(Number(x.diferencia_kg)) > 0.05).length + Number(m.anulados_sin_devolver ?? 0);
  return (
    <Seccion id="ot-movimientos" titulo="Consumos y movimientos" plegada={!mal} estado={<Etiqueta clase={mal ? 'rojo' : 'verde'}>{mal ? 'No coincide: avise al administrador' : 'Cada registro movió lo que dice'}</Etiqueta>}>
      {c.length === 0 ? <p className="ayuda">El turno todavía no movió existencias.</p> : (
        <div className="tabla-desplazable"><table className="ot-tabla"><thead><tr><th>Movimiento</th><th>Registros</th><th>Registrado</th><th>Movido</th><th>Diferencia</th></tr></thead>
          <tbody>{c.map((x) => <tr key={`${x.tipo}${x.clase}${x.calculado}`}><td>{TIPO[x.tipo] ?? x.tipo}{x.clase ? ` de ${CLASE[x.clase] ?? x.clase}` : ''}{x.calculado ? ' (calculado al cerrar)' : ''}</td><td data-t="Registros">{x.registros}</td><td data-t="Registrado">{kg(x.registrado_kg)}</td><td data-t="Movido">{kg(x.movido_kg)}</td><td data-t="Diferencia">{kg(x.diferencia_kg)}</td></tr>)}</tbody></table></div>)}
      {(m.lotes ?? []).length > 0 && <details className="ot-historial"><summary>Por lote ({m.lotes!.length})</summary><ul>{m.lotes!.map((l) => <li key={l.lote}><span><b>{l.lote}</b> · {l.producto}{l.silo ? ` · ${l.silo}` : ''}</span><small>{kg(l.antes_kg)} antes, {kg(l.aplicado_kg)} del turno, {kg(l.saldo_kg)} ahora</small></li>)}</ul></details>}
    </Seccion>
  );
}
