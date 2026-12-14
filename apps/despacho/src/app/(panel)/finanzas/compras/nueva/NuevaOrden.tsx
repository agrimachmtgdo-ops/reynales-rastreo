'use client';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { monto as dinero, type Moneda } from '@/lib/tesoreria';
import { CATEGORIAS, UNIDADES, leerNumero, montoLinea, quienFirma, totalOrden, type Categoria, type Firmas, type Unidad } from '@/lib/compras';
import { crearOrden } from '../acciones';

export interface Opcion { id: string; nombre: string; codigo?: string; pide_centro?: boolean }
interface Fila { descripcion: string; unidad: Unidad; cantidadTxt: string; precioTxt: string }

/** F2 · Nueva orden de compra: proveedor, qué se compra, líneas con cantidad y precio; muestra quién debe firmar. */
export default function NuevaOrden({ proveedores, conceptos, centros, hoy, tcHoy, firmas }: {
  proveedores: Opcion[]; conceptos: Opcion[]; centros: Opcion[]; hoy: string; tcHoy: number | null; firmas: Firmas;
}) {
  const router = useRouter();
  const [tercero, setTercero] = useState('');
  const [categoria, setCategoria] = useState<Categoria>('soya');
  const [fecha, setFecha] = useState(hoy);
  const [entrega, setEntrega] = useState('');
  const [moneda, setMoneda] = useState<Moneda>('BOB');
  const [concepto, setConcepto] = useState('');
  const [centro, setCentro] = useState('');
  const [plazo, setPlazo] = useState('30');
  const [descripcion, setDescripcion] = useState('');
  const [filas, setFilas] = useState<Fila[]>([{ descripcion: '', unidad: 'kg', cantidadTxt: '', precioTxt: '' }]);
  const [error, setError] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState(false);

  const lineas = filas.map((f) => ({ cantidad: leerNumero(f.cantidadTxt) ?? 0, precio: leerNumero(f.precioTxt) ?? 0 }));
  const total = totalOrden(lineas);
  const equivalente = moneda === 'USD' ? (tcHoy ? total * tcHoy : null) : total;
  const firma = equivalente !== null && total > 0 ? quienFirma(equivalente, firmas) : null;
  const cambiar = (i: number, c: Partial<Fila>) => setFilas((fs) => fs.map((f, j) => (j === i ? { ...f, ...c } : f)));

  async function guardar() {
    setError(null);
    setOcupado(true);
    const r = await crearOrden({
      tercero_id: tercero, categoria, fecha, entrega_esperada: entrega || null, moneda, concepto_id: concepto,
      centro_id: centro || null, plazo_dias: Number(plazo) || 0, descripcion: descripcion.trim() || null,
      lineas: filas.map((f, i) => ({ descripcion: f.descripcion.trim(), unidad: f.unidad, cantidad: lineas[i]?.cantidad ?? 0, precio: lineas[i]?.precio ?? 0 })),
    });
    setOcupado(false);
    if (!r.ok) return setError(r.mensaje);
    router.push(`/finanzas/compras/${r.id}?ok=${encodeURIComponent('Orden de compra guardada.')}`);
  }

  return (
    <section className="tarjeta teso-panel">
      <div className="teso-form teso-form-2">
        <label className="teso-ancho">Proveedor
          <select value={tercero} onChange={(e) => setTercero(e.target.value)} required>
            <option value="">Elija…</option>
            {proveedores.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
          </select>
        </label>
        <label>Qué se compra
          <select value={categoria} onChange={(e) => setCategoria(e.target.value as Categoria)}>
            {Object.entries(CATEGORIAS).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
          </select>
        </label>
        <label>Fecha de la orden <input type="date" value={fecha} max={hoy} onChange={(e) => setFecha(e.target.value)} /></label>
        <label>Entrega esperada <input type="date" value={entrega} onChange={(e) => setEntrega(e.target.value)} /></label>
        <label>Moneda
          <select value={moneda} onChange={(e) => setMoneda(e.target.value as Moneda)}><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select>
        </label>
        <label>Plazo de pago (días desde la factura) <input type="number" min={0} max={365} value={plazo} onChange={(e) => setPlazo(e.target.value)} /></label>
        <label>Concepto
          <select value={concepto} onChange={(e) => setConcepto(e.target.value)}>
            <option value="">Elija…</option>
            {conceptos.map((c) => <option key={c.id} value={c.id}>{c.codigo} {c.nombre}</option>)}
          </select>
        </label>
        <label>Centro de costo
          <select value={centro} onChange={(e) => setCentro(e.target.value)}>
            <option value="">Sin centro</option>
            {centros.map((c) => <option key={c.id} value={c.id}>{c.codigo} {c.nombre}</option>)}
          </select>
        </label>
      </div>
      <div className="teso-form"><label>Nota (opcional) <input value={descripcion} maxLength={300} onChange={(e) => setDescripcion(e.target.value)} placeholder="Por ejemplo: cotización del 10 de diciembre" /></label></div>

      <h2>Líneas</h2>
      <div className="tabla-desplazable">
        <table className="teso-tabla">
          <thead><tr><th>Descripción</th><th>Unidad</th><th className="num">Cantidad</th><th className="num">Precio unitario</th><th className="num">Monto</th><th /></tr></thead>
          <tbody>
            {filas.map((f, i) => (
              <tr key={i}>
                <td><input value={f.descripcion} onChange={(e) => cambiar(i, { descripcion: e.target.value })} placeholder="Qué se compra" aria-label={`Descripción de la línea ${i + 1}`} /></td>
                <td>
                  <select value={f.unidad} onChange={(e) => cambiar(i, { unidad: e.target.value as Unidad })} aria-label={`Unidad de la línea ${i + 1}`}>
                    {Object.entries(UNIDADES).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
                  </select>
                </td>
                <td className="num"><input inputMode="decimal" value={f.cantidadTxt} onChange={(e) => cambiar(i, { cantidadTxt: e.target.value })} aria-label={`Cantidad de la línea ${i + 1}`} /></td>
                <td className="num"><input inputMode="decimal" value={f.precioTxt} onChange={(e) => cambiar(i, { precioTxt: e.target.value })} aria-label={`Precio de la línea ${i + 1}`} /></td>
                <td className="num">{(() => { const l = lineas[i]; return l && l.cantidad > 0 && l.precio > 0 ? dinero(montoLinea(l.cantidad, l.precio), moneda) : '—'; })()}</td>
                <td>{filas.length > 1 && <button type="button" className="boton secundario" onClick={() => setFilas((fs) => fs.filter((_, j) => j !== i))}>Quitar</button>}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <p><button type="button" className="boton secundario" onClick={() => setFilas((fs) => [...fs, { descripcion: '', unidad: fs[fs.length - 1]?.unidad ?? 'kg', cantidadTxt: '', precioTxt: '' }])}>Agregar línea</button></p>

      <p><strong>Total: {dinero(total, moneda)}</strong>{firma && <span className="ayuda"> · {firma.texto}</span>}{moneda === 'USD' && !tcHoy && <span className="ayuda"> · falta el tipo de cambio de hoy para saber quién firma</span>}</p>
      {error && <div className="mensaje-error">{error}</div>}
      <button type="button" className="boton" disabled={ocupado} onClick={guardar}>{ocupado ? 'Guardando…' : 'Guardar orden de compra'}</button>
    </section>
  );
}
