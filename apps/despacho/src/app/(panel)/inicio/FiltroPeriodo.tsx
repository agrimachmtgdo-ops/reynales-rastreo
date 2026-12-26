'use client';
import { useRef, useState } from 'react';
import { COMPARACIONES, PERIODOS, type ClaveComparacion, type ClavePeriodo } from '@/lib/panel/periodo';

/** Período y comparación en una sola línea. Se aplica al cambiar; sin JavaScript queda el botón «Ver». */
export default function FiltroPeriodo({ accion, vista, periodo, comparar, desde, hasta, hoy }: { accion: string; vista: string; periodo: ClavePeriodo; comparar: ClaveComparacion; desde: string; hasta: string; hoy: string }) {
  const form = useRef<HTMLFormElement>(null), [clave, setClave] = useState(periodo), rango = clave === 'rango';
  return (
    <form ref={form} className="pg-filtro" method="get" action={accion} role="search" aria-label="Período y comparación" onChange={() => { if (form.current?.checkValidity()) form.current.requestSubmit(); }}>
      {vista !== 'resumen' && <input type="hidden" name="vista" value={vista} />}
      <label><span>Período</span><select name="periodo" defaultValue={periodo} onChange={(e) => setClave(e.target.value as ClavePeriodo)}>{PERIODOS.map((x) => <option key={x.id} value={x.id}>{x.texto}</option>)}</select></label>
      {rango && <><label><span>Desde</span><input type="date" name="desde" defaultValue={desde} max={hoy} required /></label><label><span>Hasta</span><input type="date" name="hasta" defaultValue={hasta} max={hoy} required /></label></>}
      <label><span>Comparar con</span><select name="comparar" defaultValue={comparar}>{COMPARACIONES.map((x) => <option key={x.id} value={x.id}>{x.texto}</option>)}</select></label>
      <noscript><button className="boton secundario">Ver</button></noscript>
    </form>
  );
}
