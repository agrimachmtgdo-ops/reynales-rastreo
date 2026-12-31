'use client';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { useEmpresa } from '@/componentes/EmpresaContexto';
import './v22.css';

const PLENA = 'v22-plena';
const ACCESOS = [
  { href: '/almacen/existencias', texto: 'Existencias', d: 'M3 7L12 2 21 7 12 12Z M3 7V17L12 22 21 17V7M12 12V22' },
  { href: '/almacen/movimientos', texto: 'Operaciones internas', d: 'M3 7H21L16 2M21 17H3L8 22' },
  { href: '/almacen', texto: 'Preparación y carga', d: 'M2 5H15V17H2ZM15 9H19L22 13V17H15M9 19A2 2 0 1 1 5 19A2 2 0 1 1 9 19M21 19A2 2 0 1 1 17 19A2 2 0 1 1 21 19' },
  { href: '/almacen/inventario', texto: 'Inventario físico', d: 'M8 5H4V22H20V5H16M8 2H16V7H8ZM8 14L11 17 17 11' },
  { href: '/lotes/movimientos', texto: 'Kardex', d: 'M4 2H20V22H4ZM8 7H16M8 12H16M8 17H13' },
];

export interface Pregunta { titulo: string; cuerpo?: ReactNode; boton?: string; /** Devuelve un texto si algo falta: el diálogo sigue abierto. */ alAceptar?: (f: FormData) => Promise<string | null | void> | string | null | void }
interface Marco { avisar: (t: string) => void; preguntar: (p: Pregunta) => void }
const Contexto = createContext<Marco>({ avisar: () => {}, preguntar: () => {} });
export const useMarco = () => useContext(Contexto);
/** Identidad de un envío: repetirlo por doble toque o falta de señal no duplica el registro. */
export const nuevoUid = () => crypto.randomUUID();

/** Raíz de las pantallas de Almacenes V2.2: título, pantalla completa, aviso y diálogo. */
export default function MarcoV22({ children }: { children: ReactNode }) {
  const [aviso, setAviso] = useState(''), [p, setP] = useState<Pregunta | null>(null), [plena, setPlena] = useState(false), [menu, setMenu] = useState(false), ruta = usePathname(), marca = useEmpresa().nombre_corto.trim().split(/\s+/).at(-1)!.toUpperCase();
  useEffect(() => {
    const cambio = () => { const s = !!document.fullscreenElement; document.documentElement.classList.toggle(PLENA, s); setPlena(s); };
    const tecla = (e: KeyboardEvent) => { if (e.key === 'Escape' && !document.fullscreenElement && !document.querySelector('dialog[open]')) { document.documentElement.classList.remove(PLENA); setPlena(false); } };
    // eslint-disable-next-line react-hooks/set-state-in-effect -- al pasar de un submódulo a otro se conserva la pantalla completa
    setPlena(document.documentElement.classList.contains(PLENA));
    document.addEventListener('fullscreenchange', cambio); document.addEventListener('keydown', tecla);
    return () => {
      document.removeEventListener('fullscreenchange', cambio); document.removeEventListener('keydown', tecla);
      // Fuera de Almacenes no queda el marco oculto.
      setTimeout(() => { if (!/^\/(almacen(\/(existencias|movimientos|inventario).*)?|lotes\/movimientos)$/.test(location.pathname)) document.documentElement.classList.remove(PLENA); }, 300);
    };
  }, []);
  const pantalla = useCallback(async () => {
    const h = document.documentElement;
    if (document.fullscreenElement) return void document.exitFullscreen();
    if (h.classList.contains(PLENA)) { h.classList.remove(PLENA); return setPlena(false); }
    // Si el navegador no la permite, se ve igual dentro de la ventana.
    h.classList.add(PLENA); setPlena(true);
    try { await h.requestFullscreen(); } catch { /* queda ampliada */ }
  }, []);
  const v = useMemo<Marco>(() => ({ avisar: setAviso, preguntar: setP }), []);
  return (<Contexto.Provider value={v}><Plena.Provider value={{ plena, pantalla }}>
    <div className="v22">
      {plena && (<>
        <header><b>{marca}</b><span className="site">Yacuiba / Almacenes · V2.2</span><div className="grow" /><button type="button" id="v22-fs" aria-label="Salir de pantalla completa" onClick={pantalla}>Salir de pantalla completa</button></header>
        <div className="phoneMenu"><b>Yacuiba · Almacenes</b><button type="button" id="v22-toggleNav" aria-expanded={menu} onClick={() => setMenu(!menu)}>☰ Menú</button></div>
        <nav aria-label="Almacenes" className={menu ? 'expanded' : undefined}>{ACCESOS.map((a) => { const aqui = ruta === a.href || (a.href !== '/almacen' && ruta.startsWith(`${a.href}/`)); return (
          <Link key={a.href} href={a.href} className={`bt${aqui ? ' active' : ''}`} aria-current={aqui ? 'page' : undefined} onClick={() => setMenu(false)}><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><path d={a.d} /></svg>{a.texto}</Link>); })}</nav>
      </>)}
      <div className="cuerpo"><div id="v22-vista">{children}</div><div id="v22-aviso" role="status">{aviso}</div></div>
      <Dialogo p={p} cerrar={() => setP(null)} />
    </div>
  </Plena.Provider></Contexto.Provider>);
}
const Plena = createContext<{ plena: boolean; pantalla: () => void }>({ plena: false, pantalla: () => {} });

/** Fila del título: la acción propia de la pantalla y «Pantalla completa». */
export function Titulo({ texto, children }: { texto: string; children?: ReactNode }) {
  const { plena, pantalla } = useContext(Plena);
  return <div className="row"><h1 className="grow">{texto}</h1>{children}{!plena && <button type="button" className="plena" onClick={pantalla}>⛶ Pantalla completa</button>}</div>;
}

function Dialogo({ p, cerrar }: { p: Pregunta | null; cerrar: () => void }) {
  const d = useRef<HTMLDialogElement>(null), origen = useRef<HTMLElement | null>(null), [error, setError] = useState(''), [va, setVa] = useState(false);
  useEffect(() => {
    if (p && !d.current?.open) { origen.current = document.activeElement as HTMLElement | null; d.current?.showModal(); }
    if (!p && d.current?.open) { d.current.close(); if (origen.current?.isConnected) origen.current.focus(); }
  }, [p]);
  const fin = () => { setError(''); setVa(false); cerrar(); };
  return (<dialog ref={d} className="dialog22" aria-labelledby="v22-dt" onCancel={(e) => { e.preventDefault(); if (!va) fin(); }}>
    {p && <form onSubmit={async (e) => {
      e.preventDefault(); if (va) return;
      if (!p.alAceptar) return fin();
      setVa(true); setError('');
      try { const r = await p.alAceptar(new FormData(e.currentTarget)); if (typeof r === 'string' && r) { setError(r); setVa(false); } else fin(); } catch { setError('No hay conexión. Revise la señal y pulse de nuevo: no se duplica.'); setVa(false); }
    }}>
      <h2 id="v22-dt">{p.titulo}</h2>{p.cuerpo}
      {error && <div className="fallo" role="alert">{error}</div>}
      <div className="row"><button type="button" onClick={fin} disabled={va}>Volver</button>{p.alAceptar && <button type="submit" className="main" disabled={va}>{va ? 'Guardando…' : p.boton ?? 'Confirmar'}</button>}</div>
    </form>}
  </dialog>);
}
