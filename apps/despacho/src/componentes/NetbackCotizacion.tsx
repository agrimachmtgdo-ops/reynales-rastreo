'use client';
import { useState } from 'react';
import { calcularNetback } from '@/lib/netback';
import { margenPlanta, nombreMes } from '@/lib/costoCierre';

/** Un producto de la cotización con su neto y el piso de la planta, ya en USD por tonelada. */
export interface FilaNetback {
  producto_id: string;
  nombre: string;
  netoUsd: number | null;
  pisoPlanta: number | null;
  /** Toneladas de la línea (para el margen total). */
  toneladas?: number;
  /**
   * Etapa 2B · Costo de cierre aprobado en la planta de carga. Solo llega para administración y gerencia;
   * undefined = sin permiso (no se muestra la columna), null = sin costo aprobado.
   */
  costoCierre?: { mes: string; costo: number } | null;
}

const usd = (n: number) => `USD ${n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const leer = (v: string) => {
  const n = Number(v.replace(/\s/g, '').replace(',', '.'));
  return Number.isFinite(n) && n >= 0 ? n : 0;
};

/**
 * O5 · Netback para gerencia: solo informativo (no cambia la emisión ni se guarda). El flete terrestre viene de la tarifa
 * vigente de Catálogos → Tarifas; los gastos portuarios y el flete marítimo se anotan a mano, en USD por tonelada.
 */
export default function NetbackCotizacion({ filas, flete, fleteTexto, maritima, destino }: {
  filas: FilaNetback[];
  /** Flete terrestre en USD/t, o null si no hay tarifa vigente. */
  flete: number | null;
  fleteTexto: string;
  maritima: boolean;
  destino: string;
}) {
  const [portuarios, setPortuarios] = useState('');
  const [maritimo, setMaritimo] = useState('');
  const [fleteMano, setFleteMano] = useState('');
  const fleteUsado = flete ?? leer(fleteMano);
  const conCosto = filas.some((f) => f.costoCierre !== undefined);
  return (
    <section className="tarjeta netback-cot" id="netback" aria-labelledby="titulo-netback">
      <h2 id="titulo-netback">Netback para gerencia</h2>
      <p className="ayuda">Solo informativo: lo que queda en la planta por tonelada después del flete hasta {destino}{maritima ? ', los gastos portuarios y el flete marítimo' : ''}. No cambia la emisión ni se guarda.{conCosto && ' Margen de planta = netback − costo de cierre aprobado (solo administración y gerencia).'}</p>
      <div className="rejilla rejilla-netback">
        <label>Flete terrestre (USD/t)
          {flete != null
            ? <><input value={flete.toLocaleString('es-BO', { maximumFractionDigits: 2 })} readOnly aria-readonly="true" /><span className="ayuda-campo">{fleteTexto}</span></>
            : <><input value={fleteMano} inputMode="decimal" placeholder="Ej. 95" onChange={(e) => setFleteMano(e.target.value)} /><span className="ayuda-campo">{fleteTexto}</span></>}
        </label>
        {maritima && (
          <>
            <label>Gastos portuarios (USD/t)
              <input value={portuarios} inputMode="decimal" placeholder="Ej. 12" onChange={(e) => setPortuarios(e.target.value)} />
              <span className="ayuda-campo">A mano</span>
            </label>
            <label>Flete marítimo (USD/t)
              <input value={maritimo} inputMode="decimal" placeholder="Ej. 45" onChange={(e) => setMaritimo(e.target.value)} />
              <span className="ayuda-campo">A mano (0 si lo paga el comprador)</span>
            </label>
          </>
        )}
      </div>
      <div className="tabla-desplazable">
        <table className="tabla-netback">
          <thead>
            <tr><th scope="col">Producto</th><th scope="col">Precio neto</th><th scope="col">Netback planta</th><th scope="col">Piso de la planta</th><th scope="col">Diferencia</th>{conCosto && <><th scope="col">Costo de cierre aprobado</th><th scope="col">Margen de planta</th></>}</tr>
          </thead>
          <tbody>
            {filas.map((f) => {
              if (f.netoUsd == null) {
                return <tr key={f.producto_id}><th scope="row">{f.nombre}</th><td colSpan={conCosto ? 6 : 4}>Sin tipo de cambio: no se puede pasar a USD.</td></tr>;
              }
              const n = calcularNetback(f.netoUsd, fleteUsado, maritima ? leer(portuarios) : 0, maritima ? leer(maritimo) : 0, f.pisoPlanta);
              return (
                <tr key={f.producto_id}>
                  <th scope="row">{f.nombre}</th>
                  <td>{usd(f.netoUsd)}</td>
                  <td><strong>{usd(n.netback)}</strong></td>
                  <td>{f.pisoPlanta != null ? usd(f.pisoPlanta) : 'Sin piso FCA/EXW en el lugar de carga'}</td>
                  <td className={n.sobrePiso == null ? undefined : n.sobrePiso ? 'netback-sobre' : 'netback-bajo'}>
                    {n.diferencia == null ? '—' : `${n.diferencia >= 0 ? '+' : '−'}${usd(Math.abs(n.diferencia))}${n.sobrePiso ? ' sobre el piso' : ' bajo el piso'}`}
                  </td>
                  {conCosto && (f.costoCierre
                    ? (() => {
                      const m = margenPlanta(n.netback, f.costoCierre.costo, f.toneladas ?? 0);
                      return (
                        <>
                          <td>
                            {usd(f.costoCierre.costo)}<span className="ayuda-campo">{nombreMes(f.costoCierre.mes)}</span>
                            {f.pisoPlanta != null && f.pisoPlanta < f.costoCierre.costo && <span className="ayuda-campo netback-bajo">El piso de la planta está por debajo de este costo</span>}
                          </td>
                          <td className={m.porTn >= 0 ? 'netback-sobre' : 'netback-bajo'}>
                            {`${m.porTn >= 0 ? '+' : '−'}${usd(Math.abs(m.porTn))}/t`}
                            {f.toneladas ? <span className="ayuda-campo">{`${m.total >= 0 ? '+' : '−'}${usd(Math.abs(m.total))} por ${f.toneladas.toLocaleString('es-BO')} t`}</span> : null}
                          </td>
                        </>
                      );
                    })()
                    : <td colSpan={2}>Sin costo de cierre aprobado</td>)}
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </section>
  );
}
