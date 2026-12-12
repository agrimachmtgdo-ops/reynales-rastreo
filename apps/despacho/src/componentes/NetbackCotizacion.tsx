'use client';
import { useState } from 'react';
import { calcularNetback } from '@/lib/netback';

/** Un producto de la cotización con su neto y el piso de la planta, ya en USD por tonelada. */
export interface FilaNetback {
  producto_id: string;
  nombre: string;
  netoUsd: number | null;
  pisoPlanta: number | null;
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
  return (
    <section className="tarjeta netback-cot" id="netback" aria-labelledby="titulo-netback">
      <h2 id="titulo-netback">Netback para gerencia</h2>
      <p className="ayuda">Solo informativo: lo que queda en la planta por tonelada después del flete hasta {destino}{maritima ? ', los gastos portuarios y el flete marítimo' : ''}. No cambia la emisión ni se guarda.</p>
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
            <tr><th scope="col">Producto</th><th scope="col">Precio neto</th><th scope="col">Netback planta</th><th scope="col">Piso de la planta</th><th scope="col">Diferencia</th></tr>
          </thead>
          <tbody>
            {filas.map((f) => {
              if (f.netoUsd == null) {
                return <tr key={f.producto_id}><th scope="row">{f.nombre}</th><td colSpan={4}>Sin tipo de cambio: no se puede pasar a USD.</td></tr>;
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
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </section>
  );
}
