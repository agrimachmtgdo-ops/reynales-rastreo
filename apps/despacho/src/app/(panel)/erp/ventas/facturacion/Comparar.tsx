'use client';
import { useState } from 'react';
import { compararFacturas, leerRegistro, TIPOS_DIFERENCIA, type FilaFactura } from '@/lib/facturacion';

const cifra = (v: number | null) => (v === null ? '—' : v.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 }));

/** Compara las facturas del período con la lista del registro de facturas emitidas. No guarda nada. */
export default function Comparar({ filas }: { filas: FilaFactura[] }) {
  const [texto, setTexto] = useState('');
  const [visto, setVisto] = useState<string | null>(null);
  const leido = visto === null ? null : leerRegistro(visto);
  const r = leido ? compararFacturas(filas, leido.lineas) : null;
  return (
    <section className="erp-tarjeta">
      <details className="erp-desplegable">
        <summary>Comparar con el registro de facturas emitidas</summary>
        <form onSubmit={(e) => { e.preventDefault(); setVisto(texto); }}>
          <label className="erp-campo">Número e importe, una factura por línea
            <textarea className="erp-registro" rows={6} value={texto} onChange={(e) => setTexto(e.target.value)} placeholder={'Copie dos columnas de Excel: número e importe'} required />
          </label>
          <p className="ayuda">La lista no se guarda. Las notas sin factura no se comparan.</p>
          <button className="boton boton-chico" style={{ justifySelf: 'start' }}>Comparar</button>
        </form>
        <div aria-live="polite">
          {leido && leido.errores.length > 0 && <p className="erp-aviso error">{leido.errores.slice(0, 5).join(' ')}{leido.errores.length > 5 ? ` Y ${leido.errores.length - 5} líneas más.` : ''}</p>}
          {r && <p>{r.coinciden} {r.coinciden === 1 ? 'factura coincide' : 'facturas coinciden'} y hay {r.diferencias.length} {r.diferencias.length === 1 ? 'diferencia' : 'diferencias'}.</p>}
          {r && r.diferencias.length > 0 && (
            <div className="erp-tabla-envoltura"><table className="erp-tabla">
              <thead><tr><th>Factura</th><th>Diferencia</th><th>Cliente</th><th className="num">En el ERP</th><th className="num">En el registro</th></tr></thead>
              <tbody>{r.diferencias.map((d, i) => <tr key={i}><td><strong>{d.numero}</strong></td><td>{TIPOS_DIFERENCIA[d.tipo]}</td><td>{d.fila?.cliente ?? '—'}</td><td className="num">{cifra(d.erp)}{d.fila && d.erp !== null ? ` ${d.fila.moneda === 'USD' ? 'USD' : 'Bs'}` : ''}</td><td className="num">{cifra(d.registro)}</td></tr>)}</tbody>
            </table></div>
          )}
        </div>
      </details>
    </section>
  );
}
