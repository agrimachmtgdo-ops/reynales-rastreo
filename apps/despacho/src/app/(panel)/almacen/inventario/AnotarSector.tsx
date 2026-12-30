'use client';
import { useEffect, useRef, useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import type { ResultadoFormulario } from '@/componentes/errorCampo';

type Accion = (previo: ResultadoFormulario | null, datos: FormData) => Promise<ResultadoFormulario>;

/** Conteo de sacos y big bags por sector. No muestra saldos ni dice si lo escrito coincide. */
export default function AnotarSector({ accion, lotes, sectores }: { accion: Accion; lotes: { id: string; nombre: string; detalle: string }[]; sectores: { id: string; nombre: string }[] }) {
  const caja = useRef<HTMLDivElement>(null), [metodo, setMetodo] = useState(''), [resp, setResp] = useState('');
  useEffect(() => { const e = caja.current, limpiar = () => setMetodo(''); e?.addEventListener('reset', limpiar); return () => e?.removeEventListener('reset', limpiar); }, []);
  return (<div ref={caja} className="alm-conteo"><FormularioAccion accion={accion} boton="Anotar"><div className="alm-campos">
    <label>Lote <Req /><select name="lote_id" required defaultValue=""><option value="" disabled>Elija</option>{lotes.map((l) => <option key={l.id} value={l.id}>{l.nombre} · {l.detalle}</option>)}</select></label>
    <label>Nave y sector <Req /><select name="sector_id" required defaultValue=""><option value="" disabled>Elija</option>{sectores.map((s) => <option key={s.id} value={s.id}>{s.nombre}</option>)}<option value="sin">Otro lugar, sin sector</option></select></label>
    <label>Cómo se contó <Req /><select name="metodo" required value={metodo} onChange={(e) => setMetodo(e.target.value)}><option value="" disabled>Elija</option><option value="nominal">Contado, sin pesar</option><option value="individual">Contado y pesado</option><option value="muestreo">Contado, con muestra pesada</option><option value="vacio">Vacío, comprobado</option></select></label>
    {metodo && metodo !== 'vacio' && <><label>Envases completos <Req /><input name="completos" required inputMode="numeric" autoComplete="off" /></label>
      <label>Peso de cada parcial (kg)<input name="parciales" inputMode="decimal" autoComplete="off" placeholder="Ej. 23,5 18" /></label></>}
    {metodo === 'individual' && <><label>Peso neto total (kg) <Req /><input name="kg_total" required inputMode="decimal" autoComplete="off" /></label><label>Comprobante de balanza <Req /><input name="comprobante" required minLength={3} maxLength={60} autoComplete="off" /></label></>}
    {metodo === 'muestreo' && <><label>Envases pesados <Req /><input name="muestra_n" required inputMode="numeric" autoComplete="off" /></label><label>Peso neto de la muestra (kg) <Req /><input name="muestra_kg" required inputMode="decimal" autoComplete="off" /></label></>}
    <label>Quién contó <Req /><input name="responsable" required minLength={3} maxLength={80} value={resp} onChange={(e) => setResp(e.target.value)} autoComplete="off" /></label>
    <label>Nota<input name="nota" maxLength={300} placeholder="Opcional" autoComplete="off" /></label>
  </div></FormularioAccion></div>);
}
