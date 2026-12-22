'use client';
import { useState } from 'react';
import { PAISES, PAISES_FRECUENTES } from '@/lib/paises';

/** Nacional o exportación; el destino solo se pregunta en exportación y decide qué documentos se piden. */
export default function CamposOperacion({ mercado = '', pais = '', soloExportacion = false }: { mercado?: string; pais?: string; soloExportacion?: boolean }) {
  const [m, setM] = useState(soloExportacion ? 'exportacion' : mercado);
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
    </>
  );
}
