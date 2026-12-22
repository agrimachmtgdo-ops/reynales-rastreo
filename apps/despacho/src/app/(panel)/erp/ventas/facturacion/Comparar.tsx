'use client';
import { useState } from 'react';
import { deCentavos } from '@/lib/centavos';
import { fechaBo } from '@/lib/fechas';
import { CLASES_FACTURA, compararFacturas, identificacion, leerRegistro, TIPOS_DIFERENCIA, type FilaFactura } from '@/lib/facturacion';

const cifra = (v: number, m: string | null) => `${v.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}${m ? ` ${m === 'USD' ? 'USD' : 'Bs'}` : ''}`;
const documento = (f: FilaFactura) => [CLASES_FACTURA[f.clase], f.documento, f.cliente, cifra(Number(f.total), f.moneda), identificacion(f)].filter(Boolean).join(' · ');

/** Compara las facturas del período con la lista del registro de facturas emitidas. No guarda nada. */
export default function Comparar({ filas, desde, hasta }: { filas: FilaFactura[]; desde: string; hasta: string }) {
  const [texto, setTexto] = useState('');
  const [visto, setVisto] = useState<string | null>(null);
  const leido = visto === null ? null : leerRegistro(visto);
  const r = leido ? compararFacturas(filas, leido.lineas, { desde, hasta }) : null;
  return (
    <section className="erp-tarjeta">
      <details className="erp-desplegable">
        <summary>Comparar con el registro de facturas emitidas</summary>
        <form onSubmit={(e) => { e.preventDefault(); setVisto(texto); }}>
          <label className="erp-campo">Copie las columnas del registro, con sus encabezados
            <textarea className="erp-registro" rows={6} value={texto} onChange={(e) => setTexto(e.target.value)} placeholder={'Número de factura e importe total. Si los tiene, también fecha, NIT, moneda, sucursal, punto de venta, código de autorización y estado.'} required />
          </label>
          <p className="ayuda">La lista no se guarda. Cuantas más columnas copie, menos coincidencias quedan para revisar a mano. Las notas sin factura no se comparan.</p>
          <button className="boton boton-chico" style={{ justifySelf: 'start' }}>Comparar</button>
        </form>
        <div aria-live="polite">
          {leido && leido.errores.length > 0 && <p className="erp-aviso error">{leido.errores.slice(0, 5).join(' ')}{leido.errores.length > 5 ? ` Y ${leido.errores.length - 5} líneas más.` : ''}</p>}
          {r && leido!.lineas.length > 0 && <p>{r.coinciden} {r.coinciden === 1 ? 'factura coincide' : 'facturas coinciden'}{r.anuladas > 0 ? ` (${r.anuladas} ${r.anuladas === 1 ? 'anulada' : 'anuladas'} en ambos lados)` : ''} y hay {r.diferencias.length} para revisar.{r.sinMoneda > 0 ? ` ${r.sinMoneda} ${r.sinMoneda === 1 ? 'línea no dice' : 'líneas no dicen'} la moneda: se comparó solo el importe.` : ''}</p>}
          {r && r.diferencias.length > 0 && (
            <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-comparar">
              <thead><tr><th>Factura</th><th>Diferencia</th><th>En el ERP</th><th>En el registro</th></tr></thead>
              <tbody>{r.diferencias.map((d, i) => (
                <tr key={i}><td><strong>{d.numero}</strong></td>
                  <td>{d.tipos.map((t) => TIPOS_DIFERENCIA[t]).join('. ')}{d.detalle ? <span className="erp-secundario">{d.detalle}</span> : null}</td>
                  <td>{d.fila ? <>{documento(d.fila)}{d.fila.emision ? <span className="erp-secundario">Emitida el {fechaBo(d.fila.emision)}{d.fila.nit ? ` · NIT ${d.fila.nit}` : ''}</span> : null}</> : d.opciones.length > 0 ? d.opciones.map((o) => <span className="erp-secundario" key={o.id}>{documento(o)}</span>) : '—'}</td>
                  <td>{d.linea ? <>{cifra(deCentavos(d.linea.centavos), d.linea.moneda)}<span className="erp-secundario">{[`Línea ${d.linea.linea}`, d.linea.fecha ? fechaBo(d.linea.fecha) : null, d.linea.nit ? `NIT ${d.linea.nit}` : null, identificacion(d.linea), d.linea.anulada ? 'anulada' : null].filter(Boolean).join(' · ')}</span></> : '—'}</td></tr>
              ))}</tbody>
            </table></div>
          )}
        </div>
      </details>
    </section>
  );
}
