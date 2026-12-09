'use client';
import { useMemo, useRef, useState } from 'react';
import Link from 'next/link';

type Opcion = { id: string; nombre: string; detalle?: string };

/**
 * Barra de filtros común de los reportes de recepciones (diseño Subframe «Recepciones - v1 Resumen»):
 * fechas desde–hasta con atajos, proveedores (uno o varios, con buscador y chips), productos (uno o varios)
 * y «Más filtros» (decisión, silo, zona, placa, guía). Todo va en la URL y se aplica al cambiar.
 */
export default function FiltrosRecepcionesReporte({ ruta, desde, hasta, hoy, proveedores, productos, silos, zonas, elegidos, atajos, agrupar, guias = [] }: {
  ruta: string; desde: string; hasta: string; hoy: string;
  proveedores: Opcion[]; productos: Opcion[]; silos: Opcion[]; zonas: string[];
  elegidos: { proveedores: string[]; productos: string[]; decision: string | null; silo: string | null; zona: string | null; placa: string | null; guia: string | null };
  atajos: { id: string; texto: string; href: string; activo: boolean }[];
  agrupar?: string;
  guias?: { guia: string; detalle: string }[];
}) {
  const form = useRef<HTMLFormElement>(null);
  const enviar = () => form.current?.requestSubmit();
  const masActivo = !!(elegidos.decision || elegidos.silo || elegidos.zona || elegidos.placa || elegidos.guia);

  return (
    <form ref={form} className="rr-filtros no-imprimir" method="get" action={ruta} role="search"
      onChange={(e) => { const c = e.target as unknown as HTMLInputElement; if (c.type !== 'search' && c.name !== 'placa' && !c.hasAttribute('data-lista')) enviar(); }}>
      {agrupar && <input type="hidden" name="agrupar" value={agrupar} />}
      <div className="rr-filtros-fila">
        <div className="rr-campo rr-fechas" role="group" aria-labelledby="rr-fechas">
          <span className="rr-rotulo" id="rr-fechas">Fechas</span>
          <div className="rr-fechas-caja">
            <label><span className="solo-lector">Desde</span><input type="date" name="desde" defaultValue={desde} max={hoy} required /></label>
            <span aria-hidden="true">→</span>
            <label><span className="solo-lector">Hasta</span><input type="date" name="hasta" defaultValue={hasta} max={hoy} required /></label>
          </div>
        </div>
        <Varios etiqueta="Proveedores" nombre="prov" opciones={proveedores} elegidos={elegidos.proveedores} buscar="Buscar por nombre o código…" enviar={enviar} ancho />
        <Varios etiqueta="Productos" nombre="prod" opciones={productos} elegidos={elegidos.productos} buscar="Buscar producto…" enviar={enviar} />
        <details className="rr-mas" open={masActivo || undefined}>
          <summary>
            <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true"><path d="M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M20 18h0" /><circle cx="16" cy="6" r="2" /><circle cx="10" cy="12" r="2" /><circle cx="18" cy="18" r="2" /></svg>
            Más filtros{masActivo ? ' ·' : ''}
          </summary>
          <div className="rr-mas-campos">
            <label>Decisión
              <select name="decision" defaultValue={elegidos.decision ?? ''}>
                <option value="">Todas</option><option value="aceptada">Aceptado</option><option value="condicion">Con condición</option><option value="rechazada">Rechazado</option>
              </select>
            </label>
            <label>Silo
              <select name="silo" defaultValue={elegidos.silo ?? ''}>
                <option value="">Todos</option>{silos.map((s) => <option key={s.id} value={s.id}>{s.nombre}</option>)}
              </select>
            </label>
            <label>Zona del proveedor
              <select name="zona" defaultValue={elegidos.zona ?? ''}>
                <option value="">Todas</option>{zonas.map((z) => <option key={z} value={z}>{z}</option>)}
              </select>
            </label>
            <label>Placa
              <input name="placa" defaultValue={elegidos.placa ?? ''} placeholder="Ej. 2345ABC" maxLength={15} autoCapitalize="characters"
                onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); enviar(); } }} onBlur={(e) => { if (e.currentTarget.value !== (elegidos.placa ?? '')) enviar(); }} />
            </label>
            <label>N.º de guía
              <select name="guia" defaultValue={elegidos.guia ?? ''}>
                <option value="">{guias.length ? `Todas (${guias.length} en el período)` : 'Sin guías en el período'}</option>
                {elegidos.guia && !guias.some((g) => g.guia === elegidos.guia) && <option value={elegidos.guia}>{elegidos.guia}</option>}
                {guias.map((g) => <option key={g.guia} value={g.guia}>{g.detalle ? `${g.guia} · ${g.detalle}` : g.guia}</option>)}
              </select>
            </label>
          </div>
        </details>
      </div>
      <div className="rr-atajos">
        <span>Atajos:</span>
        {atajos.map((a) => <Link key={a.id} href={a.href} className={a.activo ? 'activo' : undefined} aria-current={a.activo ? 'true' : undefined}>{a.texto}</Link>)}
        <Link href={ruta} className="rr-limpiar">Limpiar filtros</Link>
      </div>
    </form>
  );
}

/** Selector de uno o varios (proveedores o productos): chips con «×» y lista con buscador y casillas. */
export function Varios({ etiqueta, nombre, opciones, elegidos, buscar, enviar, ancho = false }: {
  etiqueta: string; nombre: string; opciones: Opcion[]; elegidos: string[]; buscar: string; enviar: () => void; ancho?: boolean;
}) {
  const [q, setQ] = useState('');
  const [marcados, setMarcados] = useState<string[]>(elegidos);
  const visibles = useMemo(() => {
    const t = q.trim().toLowerCase();
    return t ? opciones.filter((o) => `${o.nombre} ${o.detalle ?? ''}`.toLowerCase().includes(t)) : opciones;
  }, [q, opciones]);
  const nombreDe = (id: string) => opciones.find((o) => o.id === id)?.nombre ?? '—';
  const quitar = (id: string) => { setMarcados((m) => m.filter((x) => x !== id)); setTimeout(enviar, 0); };

  return (
    <div className={`rr-campo rr-varios${ancho ? ' ancho' : ''}`}>
      <span className="rr-rotulo" id={`rr-${nombre}`}>{etiqueta}</span>
      {marcados.map((id) => <input key={id} type="hidden" name={nombre} value={id} />)}
      <details className="rr-varios-caja" onToggle={(e) => {
        // Se aplica al cerrar la lista (no con cada casilla).
        if (!e.currentTarget.open && marcados.join() !== elegidos.join()) enviar();
      }}>
        <summary aria-labelledby={`rr-${nombre}`}>
          {marcados.length === 0 && <span className="rr-todos">Todos</span>}
          {marcados.slice(0, 3).map((id) => (
            <span key={id} className="rr-chip">{nombreDe(id)}
              <button type="button" aria-label={`Quitar ${nombreDe(id)}`} onClick={(e) => { e.preventDefault(); quitar(id); }}>×</button>
            </span>
          ))}
          {marcados.length > 3 && <span className="rr-chip">+{marcados.length - 3}</span>}
          <svg className="rr-flecha" viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true"><path d="m6 9 6 6 6-6" /></svg>
        </summary>
        <div className="rr-lista">
          {opciones.length > 6 && (
            <input type="search" placeholder={buscar} value={q} onChange={(e) => setQ(e.target.value)} aria-label={buscar} autoFocus />
          )}
          <ul aria-label={etiqueta}>
            {visibles.map((o) => (
              <li key={o.id}>
                <label>
                  <input type="checkbox" data-lista checked={marcados.includes(o.id)}
                    onChange={(e) => { const si = e.currentTarget.checked; setMarcados((m) => (si ? [...m, o.id] : m.filter((x) => x !== o.id))); }} />
                  <span>{o.nombre}{o.detalle && <small>{o.detalle}</small>}</span>
                </label>
              </li>
            ))}
            {!visibles.length && <li className="rr-nada">Sin resultados</li>}
          </ul>
          <button type="button" className="boton rr-aplicar" onClick={(e) => { (e.currentTarget.closest('details') as HTMLDetailsElement).open = false; }}>Aplicar</button>
        </div>
      </details>
    </div>
  );
}
