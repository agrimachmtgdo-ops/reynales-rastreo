'use client';
import { useState } from 'react';

export interface LineaRecibir {
  linea_id: string; descripcion: string; unidad: string | null; pedido: number; llegado: number; falta: number;
}

const cant = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 3 });
const leer = (v: string) => {
  const n = Number(v.replace(/\s/g, '').replace(',', '.'));
  return v.trim() === '' || !Number.isFinite(n) ? 0 : n;
};

/**
 * Renglones de la compra con «Llega hoy» (por omisión, lo que falta) y el aviso en vivo cuando llega incompleto.
 * Sin precios ni montos: producción solo anota cantidades.
 */
export default function RecibirLineas({ lineas }: { lineas: LineaRecibir[] }) {
  const pendientes = lineas.filter((l) => l.falta > 0);
  const [llega, setLlega] = useState<Record<string, string>>(() => Object.fromEntries(pendientes.map((l) => [l.linea_id, String(l.falta)])));

  const quedan = pendientes
    .map((l) => ({ l, resta: Math.round((l.falta - leer(llega[l.linea_id] ?? '')) * 1000) / 1000 }))
    .filter((x) => x.resta > 0);
  const demas = pendientes.find((l) => leer(llega[l.linea_id] ?? '') > l.falta);
  const nada = pendientes.every((l) => leer(llega[l.linea_id] ?? '') <= 0);

  return (
    <>
      <table className="erp-lineas">
        <thead>
          <tr><th>Qué</th><th className="num">Pedido</th><th className="num">Ya llegó</th><th className="num">Llega hoy</th><th className="num">Falta</th></tr>
        </thead>
        <tbody>
          {lineas.map((l) => {
            const u = l.unidad ? ` ${l.unidad}` : '';
            const resta = l.falta - leer(llega[l.linea_id] ?? '');
            return (
              <tr key={l.linea_id}>
                <td>{l.descripcion}</td>
                <td className="num">{cant(l.pedido)}{u}</td>
                <td className="num">{cant(l.llegado)}{u}</td>
                <td className="num">
                  {l.falta > 0 ? (
                    <input name={`llega_${l.linea_id}`} inputMode="decimal" aria-label={`Llega hoy de ${l.descripcion}`}
                      value={llega[l.linea_id] ?? ''} onChange={(e) => setLlega((s) => ({ ...s, [l.linea_id]: e.target.value }))} />
                  ) : '—'}
                </td>
                <td className="num">{l.falta > 0 ? `${cant(Math.max(resta, 0))}${u}` : 'Completo'}</td>
              </tr>
            );
          })}
        </tbody>
      </table>
      {demas ? (
        <p className="erp-aviso error" role="alert">De «{demas.descripcion}» faltan {cant(demas.falta)}{demas.unidad ? ` ${demas.unidad}` : ''}: no se recibe más de lo que falta.</p>
      ) : nada ? (
        <p className="erp-aviso" role="status">Anote cuánto llegó de al menos un renglón.</p>
      ) : quedan.length > 0 ? (
        <p className="erp-aviso" role="status">
          Llega incompleto: faltan {quedan.map(({ l, resta }) => `${cant(resta)}${l.unidad ? ` ${l.unidad}` : ''} de ${l.descripcion}`).join('; ')}.
          {' '}La compra queda Parcial y se avisa a Rosalía.
        </p>
      ) : null}
    </>
  );
}
