'use client';
import { useState } from 'react';

/** Lo que entró y salió entre el conteo y el 31 de diciembre. */
export default function Movimientos({ desde, hasta }: { desde: string; hasta: string }) {
  const [n, setN] = useState(1); const [sin, setSin] = useState(false);
  return (
    <><label className="gd-casilla"><input type="checkbox" name="sin_movimientos" value="si" checked={sin} onChange={(e) => setSin(e.target.checked)} /> No hubo movimientos después del conteo</label>
      {sin ? null : <>{Array.from({ length: n }, (_, i) => <fieldset key={i} className="erp-rejilla"><legend>Movimiento {i + 1}</legend>
        <label className="erp-campo">Fecha<input type="date" name="m_fecha" min={desde} max={hasta} /></label><label className="erp-campo">Tipo<select name="m_sentido"><option value="entrada">Entrada</option><option value="salida">Salida</option></select></label><label className="erp-campo">Toneladas<input name="m_tm" inputMode="decimal" maxLength={15} /></label>
        <label className="erp-campo doble">Concepto<input name="m_concepto" maxLength={200} /></label><label className="erp-campo doble">Respaldo<input name="m_respaldo" maxLength={200} /></label></fieldset>)}
        <button type="button" className="boton secundario boton-chico" onClick={() => setN(n + 1)}>Agregar otro movimiento</button></>}</>);
}
