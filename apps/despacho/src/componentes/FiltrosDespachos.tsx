'use client';
import { useRef } from 'react';
import Link from 'next/link';
import { Varios } from './FiltrosRecepcionesReporte';

type Opcion = { id: string; nombre: string; detalle?: string };

/**
 * Filtros de «Despachos de planta» (diseño Subframe «Despachos de planta - v1»): salida de planta desde–hasta,
 * productos, clientes y destinos (varios a la vez, en chips) y «Más filtros» (país, transportista, presentación,
 * estado del viaje). Todo va en la URL; un rango elegido a mano no marca ningún atajo.
 */
export default function FiltrosDespachos({ ruta, desde, hasta, hoy, productos, clientes, destinos, transportistas, paises, elegidos, atajos, agrupar, estados }: {
  ruta: string; desde: string; hasta: string; hoy: string;
  productos: Opcion[]; clientes: Opcion[]; destinos: Opcion[]; transportistas: Opcion[]; paises: { id: string; nombre: string }[];
  elegidos: { productos: string[]; clientes: string[]; destinos: string[]; pais: string | null; transportista: string | null; presentacion: string | null; estado: string | null };
  atajos: { id: string; texto: string; href: string; activo: boolean }[];
  agrupar: string | null;
  estados: { id: string; texto: string }[];
}) {
  const form = useRef<HTMLFormElement>(null);
  const enviar = () => form.current?.requestSubmit();
  const mas = [elegidos.pais, elegidos.transportista, elegidos.presentacion, elegidos.estado].filter(Boolean).length;
  const aMano = !atajos.some((a) => a.activo);

  return (
    <form ref={form} className="rr-filtros no-imprimir" method="get" action={ruta} role="search"
      onChange={(e) => { const c = e.target as unknown as HTMLInputElement; if (c.type !== 'search' && !c.hasAttribute('data-lista')) enviar(); }}>
      {agrupar && <input type="hidden" name="agrupar" value={agrupar} />}
      <div className="rr-filtros-fila">
        <div className="rr-campo rr-fechas" role="group" aria-labelledby="dp-fechas">
          <span className="rr-rotulo" id="dp-fechas">Salida de planta</span>
          <div className="rr-fechas-caja">
            <label><span className="solo-lector">Desde</span><input type="date" name="desde" defaultValue={desde} max={hoy} required /></label>
            <span aria-hidden="true">→</span>
            <label><span className="solo-lector">Hasta</span><input type="date" name="hasta" defaultValue={hasta} max={hoy} required /></label>
          </div>
        </div>
        <Varios etiqueta="Productos" nombre="prod" opciones={productos} elegidos={elegidos.productos} buscar="Buscar producto…" enviar={enviar} />
        <Varios etiqueta="Clientes" nombre="cli" opciones={clientes} elegidos={elegidos.clientes} buscar="Buscar por nombre…" enviar={enviar} />
        <Varios etiqueta="Destinos" nombre="dest" opciones={destinos} elegidos={elegidos.destinos} buscar="Buscar destino…" enviar={enviar} />
        <details className="rr-mas" open={mas > 0 || undefined}>
          <summary>
            <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true"><path d="M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M20 18h0" /><circle cx="16" cy="6" r="2" /><circle cx="10" cy="12" r="2" /><circle cx="18" cy="18" r="2" /></svg>
            Más filtros{mas ? ` (${mas})` : ''}
          </summary>
          <div className="rr-mas-campos">
            <label>País
              <select name="pais" defaultValue={elegidos.pais ?? ''}>
                <option value="">Todos</option>{paises.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
              </select>
            </label>
            <label>Transportista
              <select name="transp" defaultValue={elegidos.transportista ?? ''}>
                <option value="">Todos</option>{transportistas.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
              </select>
            </label>
            <label>Presentación
              <select name="presentacion" defaultValue={elegidos.presentacion ?? ''}>
                <option value="">Sacos y granel</option><option value="sacos">Sacos</option><option value="granel">Granel</option>
              </select>
            </label>
            <label>Estado del viaje
              <select name="estado" defaultValue={elegidos.estado ?? ''}>
                <option value="">Todos</option>{estados.map((e) => <option key={e.id} value={e.id}>{e.texto}</option>)}
              </select>
            </label>
          </div>
        </details>
      </div>
      <div className="rr-atajos">
        <span>{aMano ? 'Rango elegido a mano · Atajos:' : 'Atajos:'}</span>
        {atajos.map((a) => <Link key={a.id} href={a.href} className={a.activo ? 'activo' : undefined} aria-current={a.activo ? 'true' : undefined}>{a.texto}</Link>)}
        <Link href={ruta} className="rr-limpiar">Limpiar filtros</Link>
      </div>
    </form>
  );
}
