'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { useEmpresa } from '@/componentes/EmpresaContexto';
import { coincide, momento, VISTAS_ANALISIS } from '@/lib/analisis';
import { actividad, llamar, type Actividad, type FuncionAnalisis } from './accion';
import './analisis.css';

const PLENA = 'an-plena';
export interface Pregunta { titulo: string; cuerpo?: ReactNode; boton?: string; /** Un texto = algo falta: el diálogo sigue abierto. */ alAceptar?: () => Promise<string | null | void> | string | null | void }
interface Marco { avisar: (t: string) => void; preguntar: (p: Pregunta) => void; /** Hay algo escrito sin guardar: no se cambia de módulo. */ ocupar: (si: boolean) => void; verActividad: (lote?: { id: string; codigo: string }) => void; plena: boolean; pantalla: () => void }
const Contexto = createContext<Marco>({ avisar: () => {}, preguntar: () => {}, ocupar: () => {}, verActividad: () => {}, plena: false, pantalla: () => {} });
/** Nombre de la empresa para la cabecera y los documentos. */
export const useMarca = () => useEmpresa().nombre_corto.trim().split(/\s+/).at(-1)!.toUpperCase();
export const useMarco = () => useContext(Contexto);

/** Escritura única: devuelve el error o null. Al guardar, avisa y refresca lo que se ve. */
export function useGuardar() {
  const { avisar } = useMarco(); const router = useRouter();
  return useCallback(async (fn: FuncionAnalisis, args: Record<string, unknown>, hecho: string): Promise<string | null> => {
    try {
      const r = await llamar(fn, args);
      if (!r.ok) return r.mensaje;
      avisar(hecho); router.refresh(); return null;
    } catch { return 'No hay conexión. Revise la señal y pulse de nuevo: no se duplica.'; }
  }, [avisar, router]);
}

/** Raíz de las seis vistas de Análisis: módulos, pestañas, aviso, diálogos y pantalla completa. */
export default function MarcoAnalisis({ vista, pestanas, valor, poner, children }: {
  vista: 1 | 2 | 3 | 4 | 5 | 6; pestanas?: { id: string; nombre: ReactNode }[]; valor?: string; poner?: (id: string) => void; children: ReactNode;
}) {
  const [aviso, setAviso] = useState(''), [p, setP] = useState<Pregunta | null>(null), [plena, setPlena] = useState(false), [sucio, setSucio] = useState(false), [act, setAct] = useState<{ id: string; codigo: string } | true | null>(null);
  const marca = useMarca();
  const reloj = useRef<ReturnType<typeof setTimeout>>(undefined);
  const avisar = useCallback((t: string) => { setAviso(t); clearTimeout(reloj.current); reloj.current = setTimeout(() => setAviso(''), 6000); }, []);

  useEffect(() => {
    const h = document.documentElement;
    const cambio = () => { const s = !!document.fullscreenElement; h.classList.toggle(PLENA, s); setPlena(s); };
    const tecla = (e: KeyboardEvent) => { if (e.key === 'Escape' && !document.fullscreenElement && !document.querySelector('dialog[open]')) { h.classList.remove(PLENA); setPlena(false); } };
    // eslint-disable-next-line react-hooks/set-state-in-effect -- al pasar de un submódulo a otro se conserva la pantalla completa
    setPlena(h.classList.contains(PLENA));
    document.addEventListener('fullscreenchange', cambio); document.addEventListener('keydown', tecla);
    return () => {
      document.removeEventListener('fullscreenchange', cambio); document.removeEventListener('keydown', tecla);
      // Fuera de Análisis no queda el marco oculto.
      setTimeout(() => { if (!/^\/calidad(\/|$)/.test(location.pathname)) h.classList.remove(PLENA); }, 300);
    };
  }, []);
  const pantalla = useCallback(async () => {
    const h = document.documentElement;
    if (document.fullscreenElement) return void document.exitFullscreen();
    if (h.classList.contains(PLENA)) { h.classList.remove(PLENA); return setPlena(false); }
    h.classList.add(PLENA); setPlena(true);
    try { await h.requestFullscreen(); } catch { /* el navegador no la permite: queda ampliada en la ventana */ }
  }, []);

  // Con algo escrito sin guardar no se cambia de pantalla por accidente.
  useEffect(() => {
    if (!sucio) return;
    const cerrar = (e: BeforeUnloadEvent) => e.preventDefault();
    const pulsar = (e: MouseEvent) => {
      const a = (e.target as Element | null)?.closest?.('a[href]') as HTMLAnchorElement | null;
      if (!a || e.button !== 0 || e.ctrlKey || e.metaKey || e.shiftKey || a.target === '_blank' || a.hasAttribute('download')) return;
      e.preventDefault(); e.stopPropagation(); avisar('Guarde o cancele el formulario abierto antes de cambiar de módulo.');
    };
    window.addEventListener('beforeunload', cerrar); document.addEventListener('click', pulsar, true);
    return () => { window.removeEventListener('beforeunload', cerrar); document.removeEventListener('click', pulsar, true); };
  }, [sucio, avisar]);

  const v = useMemo<Marco>(() => ({ avisar, preguntar: setP, ocupar: setSucio, verActividad: (l) => setAct(l ?? true), plena, pantalla }), [avisar, plena, pantalla]);
  const capas = [2, 3, 4, 5, 6].filter((n) => n <= vista).map((n) => `d${n}`).join(' ');
  return (<Contexto.Provider value={v}>
    <div className={`an ${capas}`} data-vista={vista}>
      {plena && <header><b>{marca}</b><span className="grow">Yacuiba / Análisis</span><button type="button" onClick={pantalla}>⛶ Salir de pantalla completa</button></header>}
      <nav className="modulos" aria-label="Análisis">{VISTAS_ANALISIS.map((x) => <Link key={x.n} href={x.href} aria-current={x.n === vista ? 'page' : undefined}><small>{x.clave}</small>{x.texto}</Link>)}</nav>
      {pestanas && <nav aria-label="Secciones">{pestanas.map((t) => <button type="button" key={t.id} aria-pressed={t.id === valor} className={t.id === valor ? 'active' : undefined} onClick={() => poner?.(t.id)}>{t.nombre}</button>)}</nav>}
      <div className="cuerpo"><div id="an-view">{children}</div><div id="an-msg" role="status">{aviso}</div></div>
      {act && <DialogoActividad lote={act === true ? null : act} cerrar={() => setAct(null)} />}
      {p && <Confirmacion p={p} cerrar={() => setP(null)} />}
    </div>
  </Contexto.Provider>);
}

/** Fila del título. En pantalla normal lleva «Actividad» y «Pantalla completa», que en el prototipo iban en su propia cabecera. */
export function Titulo({ texto, bajada, paso, actividad: conActividad = true, children }: { texto: string; bajada?: ReactNode; paso?: string; actividad?: boolean; children?: ReactNode }) {
  const { plena, pantalla, verActividad } = useMarco();
  return <div className="row bar"><div className="grow">{paso && <div className="step">{paso}</div>}<h1>{texto}</h1>{bajada && <p>{bajada}</p>}</div>{children}
    <div className="row herr">{conActividad && <button type="button" onClick={() => verActividad()}>Actividad</button>}{!plena && <button type="button" onClick={pantalla}>⛶ Pantalla completa</button>}</div></div>;
}

/** Diálogo modal. Con datos escritos, Escape no los pierde: se cierra con «Volver». */
export function Dialogo({ titulo, cerrar, children, encabezado = true, bloqueado = false }: { titulo: string; cerrar: () => void; children: ReactNode; encabezado?: boolean; bloqueado?: boolean }) {
  const d = useRef<HTMLDialogElement>(null), [tocado, setTocado] = useState(false), [aviso, setAviso] = useState(false);
  useEffect(() => {
    const antes = document.activeElement as HTMLElement | null; const x = d.current;
    if (x && !x.open) x.showModal();
    return () => { x?.close(); if (antes?.isConnected) antes.focus(); };
  }, []);
  return <dialog ref={d} id="an-modal" aria-label={titulo} onInput={() => setTocado(true)} onCancel={(e) => { if (e.target !== d.current) return; e.preventDefault(); if (bloqueado) return; if (tocado) setAviso(true); else cerrar(); }}>
    {encabezado && <h2>{titulo}</h2>}
    {aviso && <div className="hint warn" role="alert">Tiene datos sin guardar. Pulse «Volver» para cerrar sin guardarlos.</div>}
    {children}
  </dialog>;
}

function Confirmacion({ p, cerrar }: { p: Pregunta; cerrar: () => void }) {
  const [error, setError] = useState(''), [va, setVa] = useState(false);
  const aceptar = async () => {
    if (va) return; if (!p.alAceptar) return cerrar();
    setVa(true); setError('');
    const r = await p.alAceptar();
    if (typeof r === 'string' && r) { setError(r); setVa(false); } else cerrar();
  };
  return <Dialogo titulo={p.titulo} cerrar={cerrar} bloqueado={va}>
    {p.cuerpo && <div className="hint">{p.cuerpo}</div>}{error && <div className="fallo" role="alert">{error}</div>}
    <div className="row actions"><button type="button" onClick={cerrar} disabled={va}>Volver</button>{p.alAceptar && <button type="button" className="main" onClick={aceptar} disabled={va}>{va ? 'Guardando…' : p.boton ?? 'Confirmar'}</button>}</div>
  </Dialogo>;
}

function DialogoActividad({ lote, cerrar }: { lote: { id: string; codigo: string } | null; cerrar: () => void }) {
  const [l, setL] = useState<Actividad[] | null>(null), [q, setQ] = useState(''), [error, setError] = useState('');
  useEffect(() => { let vivo = true; actividad(lote?.id ?? null).then((r) => { if (vivo) { if (r.ok) setL(r.datos); else setError(r.mensaje); } }, () => vivo && setError('No hay conexión.')); return () => { vivo = false; }; }, [lote]);
  const v = (l ?? []).filter((x) => coincide(q, x.que, x.detalle, x.referencia, x.usuario));
  return <Dialogo titulo={lote ? `Actividad · ${lote.codigo}` : 'Actividad de Análisis'} cerrar={cerrar}>
    <p className="muted">Registros reales, del más reciente al más antiguo. Hora de Bolivia.</p>
    <input type="search" value={q} onChange={(e) => { e.stopPropagation(); setQ(e.target.value); }} onInput={(e) => e.stopPropagation()} aria-label="Buscar en la actividad" placeholder="Lote, muestra, informe o persona" />
    <div className="registro">{error ? <p className="fallo">{error}</p> : !l ? <p className="hint">Cargando…</p> : v.length === 0 ? <p className="hint">Sin coincidencias.</p> : v.map((x, i) => <div className="item1" key={i}><b>{x.que}{x.referencia ? ` · ${x.referencia}` : ''}</b>{x.detalle}<small>{momento(x.en)} · {x.usuario ?? 'Automático'}</small></div>)}</div>
    <div className="row actions"><button type="button" onClick={cerrar}>Volver</button></div>
  </Dialogo>;
}

/** Documento para imprimir o guardar como PDF: solo se imprime esto. */
export function Hoja({ vista, children, fin }: { vista: number; children: ReactNode; fin: () => void }) {
  useEffect(() => {
    const t = setTimeout(() => window.print(), 150); window.addEventListener('afterprint', fin);
    return () => { clearTimeout(t); window.removeEventListener('afterprint', fin); };
  }, [fin]);
  return createPortal(<div className={`an an-hoja ${[2, 3, 4, 5, 6].filter((n) => n <= vista).map((n) => `d${n}`).join(' ')}`}>{children}</div>, document.body);
}
