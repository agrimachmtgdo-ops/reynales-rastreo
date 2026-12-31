'use client';
import Link from 'next/link';
import { useEffect, useMemo, useRef, useState } from 'react';
import { SIN_LIBRO, kg, type Categoria } from '@/lib/almacenes';
import { CATEGORIAS_V22, disponibilidad, llano, porProducto, renglones, situacionTexto, type Panorama } from '@/lib/almacenesV22';
import { Titulo } from '../v22/Marco';

const MEMORIA = 'v22-existencias';
interface Estado { q: string; categoria: string; lugar: string; abiertos: string[]; y: number }
const VACIO: Estado = { q: '', categoria: '', lugar: '', abiertos: [], y: 0 };

export default function Existencias({ p, error }: { p: Panorama | null; error: string | null }) {
  const [e, setE] = useState<Estado>(VACIO), ultimo = useRef(e);
  const { dentro, afuera } = useMemo(() => (p ? renglones(p) : { dentro: [], afuera: [] }), [p]);
  // Al volver del Kardex se conserva lo que se estaba mirando.
  useEffect(() => {
    try { const g = JSON.parse(sessionStorage.getItem(MEMORIA) ?? 'null') as Estado | null; if (g) { setE({ ...VACIO, ...g }); requestAnimationFrame(() => window.scrollTo(0, g.y)); } } catch { /* sin memoria: empieza limpia */ }
    return () => { try { sessionStorage.setItem(MEMORIA, JSON.stringify({ ...ultimo.current, y: window.scrollY })); } catch { /* sin memoria */ } };
  }, []);
  useEffect(() => { ultimo.current = e; }, [e]);
  const guardar = () => { try { sessionStorage.setItem(MEMORIA, JSON.stringify({ ...ultimo.current, y: window.scrollY })); } catch { /* sin memoria */ } };
  const lugares = useMemo(() => [...new Map(dentro.map((x) => [x.lugarClave, x.lugar])).entries()].sort((a, b) => a[1].localeCompare(b[1], 'es', { numeric: true })), [dentro]);
  const productos = porProducto(dentro, e), fuera = e.lugar ? [] : afuera.filter((x) => (!e.categoria || x.categoria === e.categoria) && llano(`${x.producto} ${x.codigo}`).includes(llano(e.q.trim())));
  const sinLibro = SIN_LIBRO.includes(e.categoria as Categoria);
  return (<>
    <Titulo texto="Existencias"><Link className="bt" href="/almacen/existencias/harina" onClick={guardar}>Conciliar harina</Link></Titulo>
    <div id="v22-panel">
      <p>Abra un producto para ver disponibilidad y lotes.</p>
      {error && <div className="fallo" role="alert">{error}</div>}
      {p && (<>
        <article>
          <div className="grid">
            <label>Producto o lote<input id="v22-q" type="search" placeholder="Buscar por nombre o código" value={e.q} maxLength={60} autoComplete="off" onChange={(x) => setE({ ...e, q: x.target.value })} /></label>
            <label>Categoría<select value={e.categoria} onChange={(x) => setE({ ...e, categoria: x.target.value })}><option value="">Todas</option>{CATEGORIAS_V22.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}</select></label>
            <label>Ubicación<select value={e.lugar} onChange={(x) => setE({ ...e, lugar: x.target.value })}><option value="">Todas</option>{lugares.map(([id, n]) => <option key={id} value={id}>{n}</option>)}</select></label>
          </div><hr />
          <div id="v22-filas">
            {productos.length === 0 ? (sinLibro ? 'El ERP todavía no lleva existencias de esta categoría. No significa que no haya.' : 'Sin coincidencias.') : (<>
              <div className="stock head">Producto<span>Granel</span><span>Envasado</span><span>Saldo ERP</span></div>
              {productos.map((g) => { const d = disponibilidad(g.filas); return (
                <details key={g.id} open={e.abiertos.includes(g.id)}>
                  <summary className="stock" onClick={(x) => { x.preventDefault(); setE({ ...e, abiertos: e.abiertos.includes(g.id) ? e.abiertos.filter((y) => y !== g.id) : [...e.abiertos, g.id] }); }}>
                    <div><b>{g.nombre}</b><small>{CATEGORIAS_V22.find((c) => c.id === g.categoria)!.nombre} · {g.lotes} {g.lotes === 1 ? 'lote' : 'lotes'}</small></div>
                    <span><em className="mini">Granel</em>{kg(g.granel)}</span><span><em className="mini">Envasado</em>{kg(g.envasado)}</span><span><em className="mini">Saldo ERP</em><strong>{kg(g.total)}</strong></span><span className="arrow" aria-hidden="true">›</span>
                  </summary>
                  {d && <div className="av22"><b>Envases completos disponibles · {kg(d.libre)}</b><span>Apartado · {kg(d.apartado)}</span><span>Parciales · {kg(d.parciales)}</span><span>En revisión o bloqueado · {kg(d.revision)}</span></div>}
                  {g.filas.map((x) => (
                    <div className="line" key={x.clave}><div><strong>{x.codigo}</strong><br />{x.lugar}</div><div>{x.detalle}<br /><small>{x.metodo} · {situacionTexto(x)}</small></div><strong>{kg(x.kg)}</strong>
                      <Link className="bt" onClick={guardar} aria-label={`Kardex de ${x.codigo} en ${x.lugar}`} href={`/lotes/movimientos?${new URLSearchParams({ producto: x.grupo, lote: x.codigo, lugar: x.lugarClave, de: 'existencias' })}`}>Kardex</Link></div>))}
                </details>); })}
            </>)}
          </div>
        </article>
        <div id="v22-aparte">{fuera.length > 0 && <details><summary>En entrega o en patio · {kg(fuera.reduce((t, x) => t + x.kg, 0))} · fuera del saldo</summary>{fuera.map((x) => <div className="line" key={x.clave}>{x.texto} · {x.codigo} · {x.producto} <strong>{kg(x.kg)}</strong></div>)}</details>}</div>
        {p.ocultos > 0 && <p role="status">{p.ocultos === 1 ? 'Un lote se está contando y no se muestra' : `${p.ocultos} lotes se están contando y no se muestran`} hasta cerrar el conteo.</p>}
      </>)}
    </div>
  </>);
}
