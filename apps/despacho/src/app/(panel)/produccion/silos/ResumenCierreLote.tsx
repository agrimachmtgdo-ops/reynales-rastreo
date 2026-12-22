'use client';
import { useEffect, useState } from 'react';
import type { DesdeCierre } from '@/lib/conteoSilos';
import type { EstimadoReal } from '@/lib/estimado';

const kg = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
const fecha = (f: string) => new Date(f).toLocaleDateString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'America/La_Paz' });

/**
 * E2: vista previa del cierre de lote del silo elegido en el select «cierre-silo» (diseño D2): lo recibido desde el
 * último cierre, la salida registrada y lo que el sistema todavía tiene; eso es la merma no registrada.
 */
export default function ResumenCierreLote({ silos, siloId }: {
  silos: { id: string; codigo: string; resumen: DesdeCierre; estimado?: EstimadoReal | null }[];
  /** Obs. 47 · silo fijo (cierre desde su fila); sin él, sigue al select «cierre-silo». */
  siloId?: string;
}) {
  const [elegido, setId] = useState(silos[0]?.id ?? '');
  const id = siloId ?? elegido;
  useEffect(() => {
    if (siloId) return;
    const sel = document.getElementById('cierre-silo') as HTMLSelectElement | null;
    if (!sel) return;
    const cambiar = () => setId(sel.value);
    cambiar();
    sel.addEventListener('change', cambiar);
    return () => sel.removeEventListener('change', cambiar);
  }, [siloId]);
  const s = silos.find((x) => x.id === id);
  if (!s) return null;
  const r = s.resumen;
  const recibido = Number(r.recibido_kg);
  const saldo = Number(r.saldo_kg);
  const otros = Number(r.otros_kg) + Number(r.ajustes_kg);
  const pct = recibido > 0 ? (saldo / recibido) * 100 : null;
  // E3b: silo de producto (harina): lo recibido es estimado; lo real es lo envasado.
  const e = s.estimado;
  if (e) {
    const dif = Number(e.diferencia_kg);
    return (
      <div className="st-cierre-resumen" aria-live="polite">
        <div className="cs-balance-fila"><span>Desde</span><strong>{e.desde ? `el cierre del ${fecha(e.desde)}` : 'el primer llenado'}</strong></div>
        <div className="cs-balance-fila"><span>Estimado al llenar ({Number(e.horas_extrusora).toLocaleString('es-BO', { maximumFractionDigits: 1 })} h de extrusora)</span><strong>{kg(Number(e.estimado_kg))}</strong></div>
        <div className="cs-balance-fila"><span>Envasado real</span><strong>{kg(Number(e.real_kg))}</strong></div>
        <div className="cs-balance-fila st-merma"><span>Diferencia</span>
          <strong className={dif < 0 ? 'rojo' : undefined}>{dif > 0 ? '+' : dif < 0 ? '−' : ''}{kg(Math.abs(dif))}{e.diferencia_pct != null ? ` (${Number(e.diferencia_pct).toLocaleString('es-BO', { maximumFractionDigits: 1 })} %)` : ''}</strong></div>
        {e.factor_propuesto != null && <p className="ayuda">Dato real para el factor: {kg(Number(e.real_kg))} ÷ capacidad nominal de las horas de marcha = {Number(e.factor_propuesto).toLocaleString('es-BO', { minimumFractionDigits: 2 })}. Se propone en el corte quincenal.</p>}
      </div>
    );
  }
  return (
    <div className="st-cierre-resumen" aria-live="polite">
      <div className="cs-balance-fila"><span>Desde</span><strong>{r.desde ? `el cierre del ${fecha(r.desde)}` : 'el primer registro'}</strong></div>
      <div className="cs-balance-fila"><span>Recibido{Number(r.recepciones) ? ` (${r.recepciones} ${Number(r.recepciones) === 1 ? 'recepción' : 'recepciones'})` : ''}</span><strong>{kg(recibido)}</strong></div>
      <div className="cs-balance-fila"><span>Salida registrada</span><strong>−{kg(Number(r.salida_kg))}</strong></div>
      {Math.round(otros) !== 0 && <div className="cs-balance-fila"><span>Ajustes y correcciones</span><strong>{otros > 0 ? '+' : '−'}{kg(Math.abs(otros))}</strong></div>}
      <div className="cs-balance-fila"><span>Quedó en el silo</span><strong>0 kg</strong></div>
      <div className="cs-balance-fila st-merma"><span>Merma no registrada</span>
        <strong className={saldo > 0 ? 'rojo' : undefined}>{saldo > 0 ? '−' : ''}{kg(saldo)}{pct != null ? ` (${pct.toLocaleString('es-BO', { maximumFractionDigits: 1 })} % de lo recibido)` : ''}</strong></div>
      {Number(r.lotes_no_granel) > 0 && <p className="ayuda rojo">El silo tiene lotes en sacos o big bags con saldo: ajústelos en Lotes antes del cierre.</p>}
    </div>
  );
}
