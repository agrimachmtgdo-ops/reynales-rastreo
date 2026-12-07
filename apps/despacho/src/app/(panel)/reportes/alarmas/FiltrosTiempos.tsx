'use client';
import Link from 'next/link';
import { useRef } from 'react';

/** Filtros de Tiempo de respuesta: fechas desde–hasta, área y atajos. Se aplican al cambiar. */
export default function FiltrosTiempos({ desde, hasta, area, areas, hoy, atajos }: {
  desde: string; hasta: string; area: string | null; areas: string[]; hoy: string;
  atajos: { id: string; texto: string; href: string; activo: boolean }[];
}) {
  const form = useRef<HTMLFormElement>(null);
  return (
    <form ref={form} className="rr-filtros no-imprimir" method="get" action="/reportes/alarmas" role="search" onChange={() => form.current?.requestSubmit()}>
      <div className="rr-filtros-fila">
        <div className="rr-campo rr-fechas" role="group" aria-labelledby="alt-fechas">
          <span className="rr-rotulo" id="alt-fechas">Fechas</span>
          <div className="rr-fechas-caja">
            <label><span className="solo-lector">Desde</span><input type="date" name="desde" defaultValue={desde} max={hoy} required /></label>
            <span aria-hidden="true">→</span>
            <label><span className="solo-lector">Hasta</span><input type="date" name="hasta" defaultValue={hasta} max={hoy} required /></label>
          </div>
        </div>
        <label className="rr-campo alt-area">
          <span className="rr-rotulo">Áreas</span>
          <select name="area" defaultValue={area ?? ''}>
            <option value="">Todas las áreas</option>
            {areas.map((a) => <option key={a} value={a}>{a}</option>)}
          </select>
        </label>
      </div>
      <div className="rr-atajos">
        {atajos.map((a) => <Link key={a.id} href={a.href} className={a.activo ? 'activo' : undefined} aria-current={a.activo ? 'true' : undefined}>{a.texto}</Link>)}
        <Link href="/reportes/alarmas" className="rr-limpiar">Limpiar filtros</Link>
      </div>
    </form>
  );
}
