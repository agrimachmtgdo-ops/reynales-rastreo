'use client';
import { useState } from 'react';
import { pctN, sumaPct } from '@/lib/lineaContinua';

const leer = (v: string) => { const n = Number(v.replace(',', '.')); return v.trim() && Number.isFinite(n) ? n : null; };

/** Porcentajes de la fórmula con la suma a la vista: solo se guarda si da 100 %. */
export default function CamposFormula({ ingredientes, valores = {}, cantidad, tolerancia, objetivos, nota }: {
  ingredientes: { id: string; nombre: string; estimado: boolean }[]; valores?: Record<string, number>; cantidad?: number | null; tolerancia?: number | null; objetivos?: Record<string, string>; nota?: string | null;
}) {
  const [v, setV] = useState<Record<string, string>>(() => Object.fromEntries(Object.entries(valores).map(([k, n]) => [k, String(n).replace('.', ',')])));
  const suma = sumaPct(ingredientes.map((x) => leer(v[x.id] ?? '')));
  return (<>
    <div className="mz-pcts">{ingredientes.map((x) => (
      <label key={x.id}>{x.nombre}{x.estimado ? ' (se estima)' : ''}, %
        <input name={`pct_${x.id}`} inputMode="decimal" autoComplete="off" maxLength={6} value={v[x.id] ?? ''} onChange={(e) => setV({ ...v, [x.id]: e.target.value })} /></label>))}</div>
    <p className={`todo mz-suma ${suma === 100 ? 'bien' : 'mal'}`} role="status">Suma: {pctN(suma, 2)}{suma === 100 ? '' : ' · debe dar 100 %'}</p>
    <label>Cantidad objetivo, kg <input name="cantidad" inputMode="decimal" defaultValue={cantidad ?? ''} placeholder="Opcional" /></label>
    <label>Desvío que avisa, puntos <input name="tolerancia" inputMode="decimal" defaultValue={String(tolerancia ?? 3).replace('.', ',')} /></label>
    <label className="todo">Valores buscados <small>(uno por línea, ej. «Proteína: mínimo 36 %»)</small><textarea name="objetivos" rows={2} defaultValue={Object.entries(objetivos ?? {}).map(([k, x]) => `${k}: ${x}`).join('\n')} /></label>
    <label className="todo">Nota<input name="nota" maxLength={1000} defaultValue={nota ?? ''} /></label>
  </>);
}
