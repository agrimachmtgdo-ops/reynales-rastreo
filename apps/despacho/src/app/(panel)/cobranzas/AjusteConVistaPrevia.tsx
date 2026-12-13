'use client';

import { useState } from 'react';
import { Req } from '@/componentes/Obligatorio';
import { cifra, monto as conMoneda, vistaPreviaAjuste, type Moneda } from '@/lib/cobranzas';

/**
 * K2 · Campos «tipo» y «monto» del ajuste con vista previa: si se anotan las toneladas con que se
 * cierra la cuota, calcula la nota de crédito o débito y el saldo nuevo (lo aprueba gerencia).
 */
export default function AjusteConVistaPrevia({ moneda, toneladas, precioT, monto, ajustes, pagadoConfirmado }: {
  moneda: Moneda; toneladas: number | null; precioT: number | null; monto: number; ajustes: number; pagadoConfirmado: number;
}) {
  const [tipo, setTipo] = useState<'credito' | 'debito'>('credito');
  const [valor, setValor] = useState('');
  const [tn, setTn] = useState('');
  const previa = tn.trim() ? vistaPreviaAjuste({ toneladas, precio_t: precioT, monto, ajustes, pagado_confirmado: pagadoConfirmado }, Number(tn.replace(',', '.'))) : null;
  const usarToneladas = (t: string) => {
    setTn(t);
    const v = t.trim() ? vistaPreviaAjuste({ toneladas, precio_t: precioT, monto, ajustes, pagado_confirmado: pagadoConfirmado }, Number(t.replace(',', '.'))) : null;
    if (v?.tipo) { setTipo(v.tipo); setValor(String(v.monto)); }
  };
  const num = Number(valor.replace(',', '.'));
  const saldoManual = Number.isFinite(num) && num > 0 ? monto + ajustes + (tipo === 'credito' ? -num : num) - pagadoConfirmado : null;
  const mon = moneda === 'USD' ? 'USD' : 'Bs';
  return (
    <>
      <div className="rejilla rejilla-3">
        {toneladas != null && precioT != null && (
          <label>Toneladas al cerrar (opcional)
            <input inputMode="decimal" autoComplete="off" value={tn} onChange={(e) => usarToneladas(e.target.value)} placeholder={`Hoy ${toneladas.toLocaleString('es-BO')} t`} />
          </label>
        )}
        <label>Tipo
          <select name="tipo" value={tipo} onChange={(e) => setTipo(e.target.value as 'credito' | 'debito')}>
            <option value="credito">Nota de crédito (baja la deuda)</option>
            <option value="debito">Nota de débito (sube la deuda)</option>
          </select>
        </label>
        <label>Monto ({mon})<Req /><input name="monto" required inputMode="decimal" autoComplete="off" value={valor} onChange={(e) => setValor(e.target.value)} /></label>
      </div>
      {(previa?.tipo || saldoManual != null) && (
        <div className="cob-vista-ajuste" role="status">
          <strong>Vista previa del ajuste</strong>
          {previa?.tipo && <span>Con {Number(tn.replace(',', '.')).toLocaleString('es-BO')} t en vez de {toneladas?.toLocaleString('es-BO')} t: {previa.tipo === 'credito' ? 'nota de crédito' : 'nota de débito'} de {conMoneda(previa.monto, moneda)}.</span>}
          {saldoManual != null && <span>Saldo nuevo de la cuota: <strong>{mon} {cifra(Math.max(saldoManual, 0))}</strong>{saldoManual < 0 ? ` (queda ${mon} ${cifra(-saldoManual)} a favor del cliente)` : ''}.</span>}
        </div>
      )}
    </>
  );
}
