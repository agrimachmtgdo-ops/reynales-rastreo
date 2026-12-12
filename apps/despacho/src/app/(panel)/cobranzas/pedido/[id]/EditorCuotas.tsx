'use client';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { useConfirmar } from '@/componentes/Confirmar';
import { leerNumero } from '@/lib/numeros';
import { cifra, cuadreCuotas, monto, TERMINOS, type Moneda } from '@/lib/cobranzas';
import { guardarCuotas, type CuotaEditada } from '../../acciones';

export interface FilaInicial {
  numero: number; toneladas: number | null; monto: number; termino: string; vence_regla: string; vence_dias: number | null;
  vence_hecho: string | null; vence_el: string | null; nota: string | null; pagado: number; factura: string | null;
}

interface Fila {
  numero: number; toneladas: string; monto: string; termino: string; vence_regla: string; vence_dias: string;
  vence_hecho: string; vence_el: string; nota: string | null; pagado: number; factura: string | null;
}

const REGLAS = [
  { id: 'al_confirmar', nombre: 'Al confirmar el pedido' },
  { id: 'dias_factura', nombre: 'Días desde la factura' },
  { id: 'fecha', nombre: 'Fecha fija' },
  { id: 'hecho', nombre: 'Al ocurrir un hecho' },
];

const aFila = (q: FilaInicial): Fila => ({
  numero: q.numero, toneladas: q.toneladas != null ? String(q.toneladas).replace('.', ',') : '', monto: cifra(q.monto),
  termino: q.termino, vence_regla: q.vence_regla, vence_dias: q.vence_dias != null ? String(q.vence_dias) : '',
  vence_hecho: q.vence_hecho ?? '', vence_el: q.vence_el ?? '', nota: q.nota, pagado: q.pagado, factura: q.factura,
});

const num = (t: string) => { const n = leerNumero(t); return n == null || Number.isNaN(n) ? NaN : n; };

/** Editor de cuotas del pedido (Tesorería, gerencia, administrador). La base vuelve a validar todo al guardar. */
export default function EditorCuotas({
  pedido, moneda, valorPedido, precio, toneladas, cerrado, ajustes, filas: iniciales, volver,
}: {
  pedido: string; moneda: Moneda; valorPedido: number; precio: number; toneladas: number; cerrado: boolean;
  ajustes: Record<number, number>; filas: FilaInicial[]; volver: string;
}) {
  const router = useRouter();
  const [filas, setFilas] = useState<Fila[]>(() => iniciales.map(aFila));
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const mapaAjustes = new Map(Object.entries(ajustes).map(([k, v]) => [Number(k), v]));
  const c = cuadreCuotas(valorPedido, mapaAjustes, filas.map((f) => ({ numero: f.numero, monto: num(f.monto) })));
  const tons = filas.reduce((s, f) => s + (Number.isFinite(num(f.toneladas)) ? num(f.toneladas) : 0), 0);

  const cambiar = (i: number, campo: keyof Fila, valor: string) => setFilas(filas.map((f, j) => (j === i ? { ...f, [campo]: valor } : f)));

  function dividir() {
    const siguiente = Math.max(0, ...filas.map((f) => f.numero)) + 1;
    setFilas([...filas, {
      numero: siguiente, toneladas: '', monto: c.diferencia > 0 ? cifra(c.diferencia) : '', termino: 'credito', vence_regla: 'dias_factura',
      vence_dias: '15', vence_hecho: '', vence_el: '', nota: null, pagado: 0, factura: null,
    }]);
  }

  const { pedir, dialogo } = useConfirmar();
  async function guardar() {
    setEstado(null);
    for (const f of filas) {
      if (!(num(f.monto) > 0)) return setEstado({ tipo: 'error', texto: `La cuota ${f.numero} necesita un monto mayor que cero.` });
      if (num(f.monto) < f.pagado) return setEstado({ tipo: 'error', texto: `La cuota ${f.numero} ya tiene pagos por ${monto(f.pagado, moneda)}: no puede bajar de eso.` });
      if (f.vence_regla === 'dias_factura' && f.vence_dias.trim() === '') return setEstado({ tipo: 'error', texto: `Indique los días de crédito de la cuota ${f.numero}.` });
      if (f.vence_regla === 'hecho' && f.vence_hecho.trim().length < 2) return setEstado({ tipo: 'error', texto: `Indique el hecho que vence la cuota ${f.numero}.` });
      if (f.vence_regla === 'fecha' && !f.vence_el) return setEstado({ tipo: 'error', texto: `Indique la fecha de vencimiento de la cuota ${f.numero}.` });
    }
    if (!c.cuadra) return setEstado({ tipo: 'error', texto: `Las cuotas suman ${monto(c.suma, moneda)} y deben sumar ${monto(c.objetivo, moneda)}.` });
    if (!(await pedir({ titulo: `¿Guardar ${filas.length} cuota${filas.length === 1 ? '' : 's'} por un total de ${monto(c.suma, moneda)}?`,
      texto: 'Las cuotas del pedido quedan como están en esta pantalla. Los pagos ya aplicados se conservan.', accion: 'Sí, guardar cuotas' })).ok) return;
    setOcupado(true);
    const datos: CuotaEditada[] = filas.map((f) => ({
      numero: f.numero, toneladas: Number.isFinite(num(f.toneladas)) && num(f.toneladas) > 0 ? num(f.toneladas) : null,
      monto: Math.round(num(f.monto) * 100) / 100, termino: f.termino, vence_regla: f.vence_regla,
      vence_dias: f.vence_regla === 'dias_factura' ? Number(f.vence_dias) : null,
      vence_hecho: f.vence_regla === 'hecho' ? f.vence_hecho.trim() : null,
      vence_el: f.vence_regla === 'fecha' || f.vence_regla === 'hecho' || f.vence_regla === 'al_confirmar' ? f.vence_el || null : null,
      nota: f.nota,
    }));
    const r = await guardarCuotas(pedido, datos);
    setOcupado(false);
    if (!r.ok) return setEstado({ tipo: 'error', texto: r.mensaje ?? 'No se pudo guardar.' });
    setEstado({ tipo: 'ok', texto: r.mensaje ?? 'Cuotas guardadas.' });
    router.push(volver);
    router.refresh();
  }

  return (
    <div className="cob-rejilla">
      {dialogo}
      <div className="cob-principal">
        <section className="tarjeta cob-paso">
          <div className="cob-paso-cabeza">
            <h2>Cuotas (cómo y cuándo paga)</h2>
            <button type="button" className="boton secundario" onClick={dividir}>+ Dividir en otra cuota</button>
          </div>
          <div className="cob-editor-cuotas" role="table" aria-label="Cuotas del pedido">
            <div className="cob-editor-fila cabeza" role="row">
              <span role="columnheader">N.º</span><span role="columnheader">Toneladas</span><span role="columnheader">Monto {moneda === 'USD' ? 'USD' : 'Bs'}</span>
              <span role="columnheader">Término</span><span role="columnheader">Vence</span><span role="columnheader">Factura</span><span role="columnheader" />
            </div>
            {filas.map((f, i) => (
              <div key={f.numero} className="cob-editor-fila" role="row">
                <strong role="cell">{f.numero}</strong>
                <input role="cell" aria-label={`Toneladas de la cuota ${f.numero}`} inputMode="decimal" value={f.toneladas} onChange={(e) => cambiar(i, 'toneladas', e.target.value)} />
                <input role="cell" aria-label={`Monto de la cuota ${f.numero}`} inputMode="decimal" className="numero" value={f.monto} onChange={(e) => cambiar(i, 'monto', e.target.value)} />
                <select role="cell" aria-label={`Término de la cuota ${f.numero}`} value={f.termino} onChange={(e) => cambiar(i, 'termino', e.target.value)}>
                  {Object.entries(TERMINOS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
                </select>
                <div role="cell" className="cob-editor-vence">
                  <select aria-label={`Cómo vence la cuota ${f.numero}`} value={f.vence_regla} onChange={(e) => cambiar(i, 'vence_regla', e.target.value)}>
                    {REGLAS.map((r) => <option key={r.id} value={r.id}>{r.nombre}</option>)}
                  </select>
                  {f.vence_regla === 'dias_factura' && <input aria-label="Días de crédito" inputMode="numeric" value={f.vence_dias} onChange={(e) => cambiar(i, 'vence_dias', e.target.value.replace(/\D/g, ''))} placeholder="días" />}
                  {f.vence_regla === 'hecho' && <input aria-label="Hecho que vence la cuota" value={f.vence_hecho} onChange={(e) => cambiar(i, 'vence_hecho', e.target.value)} placeholder="ej. antes de la nacionalización" />}
                  {(f.vence_regla === 'fecha' || f.vence_regla === 'hecho') && <input aria-label="Fecha de vencimiento" type="date" value={f.vence_el} onChange={(e) => cambiar(i, 'vence_el', e.target.value)} />}
                </div>
                <span role="cell" className="ayuda">{f.factura ? `Fac. ${f.factura}` : 'Sin factura'}{f.pagado > 0 ? ` · pagado ${cifra(f.pagado)}` : ''}</span>
                <span role="cell">
                  {f.pagado <= 0 && filas.length > 1 && (
                    <button type="button" className="boton-texto peligro" onClick={() => setFilas(filas.filter((_, j) => j !== i))} aria-label={`Quitar la cuota ${f.numero}`}>Quitar</button>
                  )}
                </span>
              </div>
            ))}
            <div className="cob-editor-fila total" role="row">
              <span role="cell" /><strong role="cell">{tons.toLocaleString('es-BO')} t</strong><strong role="cell" className="numero">{cifra(c.suma)}</strong>
              <span role="cell" className={`cob-cuadre ${c.cuadra ? 'ok' : 'mal'}`}>
                {c.cuadra ? `✓ Cuadra con el pedido: ${monto(c.objetivo, moneda)}` : `Faltan ${monto(c.diferencia, moneda)} para cuadrar con ${monto(c.objetivo, moneda)}`}
              </span>
            </div>
          </div>
          <p className="cob-nota">Una diferencia real (descuento, menos toneladas) no se escribe aquí: se pide como ajuste que aprueba gerencia.{cerrado ? ' Pedido cerrado con lo entregado: la base cuadra contra lo entregado.' : ''}</p>
        </section>
      </div>
      <aside className="cob-lateral">
        <div className="cob-resumen-verde">
          <span>Valor del pedido</span>
          <strong>{monto(valorPedido, moneda)}</strong>
          <small>{toneladas.toLocaleString('es-BO')} t × {cifra(precio)}</small>
          {c.objetivo !== valorPedido && <small>Ajustes anotados: {monto(valorPedido - c.objetivo, moneda)}</small>}
        </div>
        <button type="button" className="boton cob-boton-confirmar" onClick={guardar} disabled={ocupado || !c.cuadra}>{ocupado ? 'Guardando…' : 'Guardar cuotas'}</button>
        {estado && <div className={estado.tipo === 'ok' ? 'mensaje-ok' : 'mensaje-error'} role={estado.tipo === 'ok' ? 'status' : 'alert'}>{estado.texto}</div>}
        <p className="ayuda">Una cuota con pagos no se quita ni baja de lo pagado. Crédito sin factura: no vence hasta anotar la factura.</p>
      </aside>
    </div>
  );
}
