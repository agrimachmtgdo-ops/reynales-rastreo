'use client';
import { useState } from 'react';
import { PAISES, PAISES_FRECUENTES } from '@/lib/paises';
import { MODALIDAD, modalidadesDe } from '@/lib/gd/textos';

export interface Producto { id: string; nombre: string }

/** Nacional o exportación, destino, modalidad y productos: lo que decide qué documentos se piden. */
export default function CamposOperacion({ mercado = '', pais = '', modalidad = '', productos = [], elegidos = [], soloExportacion = false }: { mercado?: string; pais?: string; modalidad?: string; productos?: Producto[]; elegidos?: string[]; soloExportacion?: boolean }) {
  const [m, setM] = useState(soloExportacion ? 'exportacion' : mercado);
  const [lista, setLista] = useState<string[]>(elegidos.length ? elegidos : ['']);
  const frecuentes = PAISES_FRECUENTES.filter((c) => c !== 'BO');
  const nombre = (c: string) => PAISES.find((p) => p.codigo === c)?.nombre ?? c;
  return (
    <>
      <label className="erp-campo">Operación
        <select name="mercado" required value={m} onChange={(e) => setM(e.target.value)}>
          <option value="" disabled>Elija</option>
          {soloExportacion ? null : <option value="nacional">Venta nacional</option>}
          <option value="exportacion">Exportación</option>
          {soloExportacion ? null : <option value="pendiente">Por definir</option>}
        </select>
      </label>
      {m === 'exportacion' ? (
        <label className="erp-campo">País de destino
          <select name="pais" required defaultValue={pais === 'BO' ? '' : pais}>
            <option value="" disabled>Elija</option>
            <optgroup label="Frecuentes">{frecuentes.map((c) => <option key={c} value={c}>{nombre(c)}</option>)}</optgroup>
            <optgroup label="Otros">{PAISES.filter((p) => p.codigo !== 'BO' && !frecuentes.includes(p.codigo)).map((p) => <option key={p.codigo} value={p.codigo}>{p.nombre}</option>)}</optgroup>
          </select>
        </label>
      ) : null}
      {modalidadesDe(m).length ? (
        <label className="erp-campo">Modalidad
          <select key={m} name="modalidad" defaultValue={modalidadesDe(m).includes(modalidad) ? modalidad : ''}><option value="">Sin definir</option>{modalidadesDe(m).map((x) => <option key={x} value={x}>{MODALIDAD[x]}</option>)}</select>
        </label>
      ) : null}
      {lista.map((x, i) => (
        <label key={i} className="erp-campo">{i ? `Producto ${i + 1}` : 'Producto'}
          <select name="productos" value={x} onChange={(e) => setLista(lista.map((y, k) => (k === i ? e.target.value : y)))}><option value="">Sin definir</option>{productos.filter((p) => p.id === x || !lista.includes(p.id)).map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select>
        </label>))}
      {lista.length < 20 && lista.every(Boolean) ? <button type="button" className="boton-texto gd-mas-producto" onClick={() => setLista([...lista, ''])}>Agregar otro producto</button> : null}
    </>
  );
}
