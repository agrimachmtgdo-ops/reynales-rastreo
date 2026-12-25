'use client';
import { useState } from 'react';
import CampoFecha from '../(panel)/erp/CampoFecha';

/** Vigencia de un certificado, dicha y no supuesta: con vencimiento, todavía no se sabe, o confirmado que no vence (Contabilidad o Gerencia). */
export default function CamposVigencia({ confirma, permiteDesconocida = false, desde = null, hasta = null }: { confirma: boolean; permiteDesconocida?: boolean; desde?: string | null; hasta?: string | null }) {
  const [v, setV] = useState('con');
  return (
    <>
      <label className="erp-campo">Vigencia
        <select name="vigencia" value={v} onChange={(e) => setV(e.target.value)}><option value="con">Tiene vencimiento</option>{permiteDesconocida ? <option value="desconocida">No lo sé todavía</option> : null}{confirma && !hasta ? <option value="sin">No vence (confirmado)</option> : null}</select>
      </label>
      {v !== 'desconocida' ? <CampoFecha nombre="vigente_desde" etiqueta="Vigente desde" valor={desde} /> : null}
      {v === 'con' ? <CampoFecha nombre="vigente_hasta" etiqueta="Vigente hasta" valor={hasta} /> : null}
      {v === 'sin' ? <label className="erp-campo ancho">En qué se basa<input name="motivo_vigencia" required minLength={5} maxLength={300} placeholder="El certificado dice «validez indefinida»" /></label> : null}
      {v === 'desconocida' ? <p className="erp-campo ancho">Se guarda, pero no cubre el requisito hasta completar la vigencia.</p> : null}
    </>
  );
}
