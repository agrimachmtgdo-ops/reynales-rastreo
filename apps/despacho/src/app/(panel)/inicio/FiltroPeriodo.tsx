'use client';
import { useState } from 'react';
import { COMPARACIONES, PERIODOS, type ClaveComparacion, type ClavePeriodo } from '@/lib/panel/periodo';

/** Período y comparación en una sola línea. Se aplica con «Ver»: con el teclado se puede recorrer cada lista sin recargar la página. */
export default function FiltroPeriodo({ accion, vista, periodo, comparar, desde, hasta, hoy, opciones = PERIODOS, fijos, linea }: { accion: string; vista: string; periodo: ClavePeriodo; comparar: ClaveComparacion; desde: string; hasta: string; hoy: string; opciones?: typeof PERIODOS; /** Lo que se conserva al filtrar. */ fijos?: Record<string, string>; linea?: { valor: string; opciones: readonly { id: string; texto: string }[] } }) {
  const [clave, setClave] = useState(periodo), rango = clave === 'rango';
  return (
    <form className="pg-filtro" method="get" action={accion} role="search" aria-label="Período y comparación">
      {vista !== 'resumen' && <input type="hidden" name="vista" value={vista} />}
      {Object.entries(fijos ?? {}).map(([k, v]) => <input key={k} type="hidden" name={k} value={v} />)}
      {linea && <label><span>Línea</span><select name="linea" defaultValue={linea.valor}><option value="">Ambas</option>{linea.opciones.map((x) => <option key={x.id} value={x.id}>{x.texto}</option>)}</select></label>}
      <label><span>Período</span><select name="periodo" defaultValue={periodo} onChange={(e) => setClave(e.target.value as ClavePeriodo)}>{opciones.map((x) => <option key={x.id} value={x.id}>{x.texto}</option>)}</select></label>
      {rango && <><label><span>Desde</span><input type="date" name="desde" defaultValue={desde} max={hoy} required /></label><label><span>Hasta</span><input type="date" name="hasta" defaultValue={hasta} max={hoy} required /></label></>}
      {clave !== 'turno' && <label><span>Comparar con</span><select name="comparar" defaultValue={comparar}>{COMPARACIONES.map((x) => <option key={x.id} value={x.id}>{x.texto}</option>)}</select></label>}
      <button className="boton secundario">Ver</button>
    </form>
  );
}
