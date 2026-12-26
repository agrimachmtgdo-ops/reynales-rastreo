import { Suspense } from 'react';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { conFiltros } from '@/lib/carteras';
import { CONTENIDOS, MAX_PREGUNTA, TEMAS, mensajeWhatsApp, responder } from '@/lib/panel/asistente';
import type { Seccion } from '@/lib/panel/modelo';
import { accesoPanel, conteoACiegas, leerPanel, type Acceso } from '@/lib/panel/panelServidor';
import { leerPeriodo, parametros, textoTramo, type Periodo } from '@/lib/panel/periodo';
import { APOYOS, MAX_DECISIONES, PARTES, VISTAS, decisionesDe, esVista, leerVista, nombreVista, secciones, tarjetas } from '@/lib/panel/vistas';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { crearClienteServidor } from '@/lib/supabase/server';
import { HORIZONTE_PENDIENTES, SIN_LIMITE } from '@/lib/trabajo';
import Trabajo from '../pendientes/Trabajo';
import FiltroPeriodo from './FiltroPeriodo';
import Historial from './Historial';
import Vistas from './Vistas';
import { Decisiones, EstadoInformacion, SeccionPanel, TarjetaPrincipal } from './Piezas';
import './inicio.css';

export const dynamic = 'force-dynamic';

type Parametros = Record<string, string | string[] | undefined>;
const uno = (v: string | string[] | undefined) => (Array.isArray(v) ? v[0] : v) || undefined;

/** Hasta dónde mira los vencimientos la bandeja: por defecto, lo mismo que Pendientes. Lo vencido entra siempre. */
const HORIZONTES = [HORIZONTE_PENDIENTES, 30, 90, SIN_LIMITE];

/** Inicio gerencial: ocho vistas dentro de una sola pantalla. Solo lee; todo se resuelve en la pantalla de cada módulo. */
export default async function PaginaInicio({ searchParams }: { searchParams: Promise<Parametros> }) {
  const sp = await searchParams, supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: empresa }] = await Promise.all([consultarPermisosYModulos(supabase), supabase.from('empresa').select('ciudad').maybeSingle()]);
  // Apagado, sin permiso de Gerencia o fuera del piloto: la pantalla de entrada de siempre.
  const acceso = await accesoPanel(supabase, permisos);
  if (!acceso) redirect('/');
  const hoy = hoyBolivia(), vista = leerVista(uno(sp.vista)), p = leerPeriodo({ periodo: uno(sp.periodo), desde: uno(sp.desde), hasta: uno(sp.hasta), comparar: uno(sp.comparar) }, hoy);
  const planta = (empresa as { ciudad: string | null } | null)?.ciudad?.split(',')[0]?.trim() || 'Planta', fijos = parametros(p), conPeriodo = vista !== 'pendientes';
  const ir = (v: string) => conFiltros('/inicio', { vista: v === 'resumen' ? undefined : v, ...fijos });
  return (
    <div className="pg">
      <header className="pg-cabeza">
        <div><h1>{vista === 'resumen' ? 'Centro de control gerencial' : nombreVista(vista)}</h1><p>Planta {planta}{conPeriodo ? ` · ${textoTramo(p)}` : ''}</p></div>
        {conPeriodo && <FiltroPeriodo key={`${p.clave}${p.comparar}${p.desde}${p.hasta}`} accion="/inicio" vista={vista} periodo={p.clave} comparar={p.comparar} desde={p.desde} hasta={p.hasta} hoy={hoy} />}
        <div className="pg-accesos">{APOYOS.map((a) => <Link key={a.id} className="boton secundario" href={ir(a.id)} aria-current={vista === a.id ? 'page' : undefined}>{a.texto}</Link>)}</div>
      </header>
      <Vistas actual={vista} opciones={VISTAS.map((x) => ({ id: x.id, texto: x.corto, href: ir(x.id) }))} />
      {/* La cabecera y las vistas salen enseguida; las cifras llegan cuando la base responde. */}
      <Suspense key={JSON.stringify(sp)} fallback={<p className="pg-vacio" role="status">Leyendo los datos de la planta…</p>}>
        <Contenido sp={sp} supabase={supabase} acceso={acceso} vista={vista} p={p} hoy={hoy} planta={planta} />
      </Suspense>
    </div>
  );
}

async function Contenido({ sp, supabase, acceso, vista, p, hoy, planta }: { sp: Parametros; supabase: Awaited<ReturnType<typeof crearClienteServidor>>; acceso: Acceso; vista: ReturnType<typeof leerVista>; p: Periodo; hoy: string; planta: string }) {
  const { permisos } = acceso, fijos = parametros(p), deVista = esVista(vista);
  if (vista === 'pendientes') {
    const pedidos = Number(uno(sp.dias)), dias = HORIZONTES.includes(pedidos) ? pedidos : HORIZONTE_PENDIENTES, ciegas = await conteoACiegas(supabase, permisos);
    const historial = uno(sp.h) === '1', ir = (h?: string) => conFiltros('/inicio', { vista: 'pendientes', ...fijos, h });
    const pestanas = <nav className="segmento-estado" aria-label="Qué pendientes"><Link href={ir()} className={historial ? undefined : 'activo'} aria-current={historial ? undefined : 'page'}>Abiertos</Link><Link href={ir('1')} className={historial ? 'activo' : undefined} aria-current={historial ? 'page' : undefined}>Historial</Link></nav>;
    if (historial) return <><AvisoLectura />{pestanas}<Historial supabase={supabase} sinDetalle={ciegas} fijos={{ vista: 'pendientes', ...fijos, h: '1' }} q={uno(sp.q)} pagina={Number(uno(sp.pag))} /></>;
    return <><AvisoLectura />{pestanas}<Trabajo supabase={supabase} permisos={permisos} sinDetalle={ciegas} base="/inicio" horizonte={{ dias, opciones: HORIZONTES }} fijos={{ vista: 'pendientes', ...fijos }} filtros={{ f: uno(sp.f), m: uno(sp.m), p: uno(sp.p), q: uno(sp.q), r: uno(sp.r), g: uno(sp.g), t: uno(sp.t) }} /></>;
  }
  const d = await leerPanel(supabase, acceso, p, hoy, deVista ? PARTES[vista] : PARTES.resumen);
  const decisiones = decisionesDe(d), ss = deVista ? secciones(vista, d) : [], lista = d.pendientes?.lista ?? [];
  const pendientes = (g?: string) => conFiltros('/inicio', { vista: 'pendientes', ...fijos, g });
  // Lo que cambia cómo se lee el panel queda a la vista; las explicaciones van en «Estado de la información».
  const avisos = [...d.fuentes.filter((f) => f.estado === 'error').map((f) => `${f.nombre}: ${f.dato.toLowerCase()}.`), ...(d.fuentes.some((f) => f.estado === 'conteo') ? ['Hay un conteo físico abierto: los saldos están ocultos.'] : [])];
  return (
    <>
      <AvisoLectura />
      {avisos.length > 0 && <p className="aviso-alerta" role="alert">{avisos.join(' ')}</p>}
      {vista === 'resumen' && (
        <>
          <section aria-label="Indicadores gerenciales" className="pg-kpis">{ss[0]!.indicadores!.map((i) => <TarjetaPrincipal key={i.id} i={i} p={p} />)}</section>
          <EstadoInformacion indicadores={ss[0]!.indicadores!} fuentes={d.fuentes} p={p} />
          <Decisiones lista={decisiones.slice(0, MAX_DECISIONES)} total={lista.length} conError={!d.pendientes || d.pendientes.sinLeer.length > 0} bandeja={pendientes()}
            reparto={[{ destino: 'usted', n: lista.filter((x) => x.mio).length, href: pendientes('mio') }, { destino: 'gerencia', n: lista.filter((x) => !x.mio && (x.paraGerencia || x.porDesignar)).length }, { destino: 'area', n: lista.filter((x) => !x.mio && !x.paraGerencia && !x.porDesignar).length }]} />
        </>
      )}
      {(vista === 'resumen' ? ss.slice(1) : ss).map((s, i) => <SeccionPanel key={s.titulo} s={s} oculto={vista === 'riesgos' && i === 0} />)}
      {deVista && vista !== 'resumen' && ss.some((s) => s.indicadores?.length) && <EstadoInformacion indicadores={ss.flatMap((s) => s.indicadores ?? [])} fuentes={d.fuentes} p={p} />}
      {vista === 'asistente' && <Asistente pregunta={uno(sp.pregunta)} fijos={fijos} contenido={secciones('resumen', d)} decisiones={decisiones} completos={!!d.pendientes && !d.pendientes.sinLeer.length} />}
      {vista === 'informes' && <Informes sp={sp} fijos={fijos} planta={planta} periodo={textoTramo(p)} indicadores={tarjetas(d)} decisiones={decisiones} />}
    </>
  );
}

function Asistente({ pregunta, fijos, contenido, decisiones, completos }: { completos: boolean; pregunta?: string; fijos: Record<string, string>; contenido: Seccion[]; decisiones: ReturnType<typeof decisionesDe> }) {
  const r = pregunta ? responder(pregunta, contenido, decisiones, completos) : null;
  return (
    <section className="pg-seccion">
      <p className="pg-nota"><strong>Basado en reglas.</strong> Busca palabras en su pregunta y responde con los datos de este panel. No usa inteligencia artificial y nada sale del ERP.</p>
      <form className="pg-pregunta" action="/inicio" role="search">
        {Object.entries({ vista: 'asistente', ...fijos }).map(([k, v]) => <input key={k} type="hidden" name={k} value={v} />)}
        <input name="pregunta" defaultValue={pregunta ?? ''} maxLength={MAX_PREGUNTA} aria-label="Pregunta" placeholder="Escriba su pregunta" required /><button className="boton">Preguntar</button>
      </form>
      <ul className="pg-temas" aria-label="Preguntas que puede hacer">{TEMAS.map((t) => <li key={t.id}><Link className="boton secundario" href={conFiltros('/inicio', { vista: 'asistente', ...fijos, pregunta: t.pregunta })}>{t.pregunta}</Link></li>)}</ul>
      {pregunta && (
        <article className="pg-bloque" aria-live="polite">
          <h2>{r?.titulo ?? 'No tengo una regla para esa pregunta'}</h2>
          {r ? r.frases.map((f) => <p key={f} className="pg-respuesta">{f}</p>) : <p>Elija una de las preguntas de arriba o use palabras como ventas, caja, producción, disponible o margen.</p>}
          {r?.supuestos.map((x) => <p key={x} className="pg-nota">{x}</p>)}
          {!!r?.fuentes.length && <ul className="pg-fuentes" aria-label="Fuentes">{r.fuentes.map((f, i) => <li key={i}>{f.enlace ? <Link href={f.enlace}>{f.t}</Link> : <strong>{f.t}</strong>} · {f.corte}</li>)}</ul>}
        </article>
      )}
    </section>
  );
}

function Informes({ sp, fijos, planta, periodo, indicadores, decisiones }: { sp: Parametros; fijos: Record<string, string>; planta: string; periodo: string; indicadores: ReturnType<typeof tarjetas>; decisiones: ReturnType<typeof decisionesDe> }) {
  const grupo = uno(sp.a) === 'grupo', elegidos = [sp.c ?? ['operacion', 'decisiones']].flat(), frecuencia = uno(sp.frecuencia) ?? 'diaria', hora = /^\d{2}:\d{2}$/.test(uno(sp.hora) ?? '') ? uno(sp.hora)! : '07:30';
  return (
    <>
      <section className="pg-seccion">
        <h2>Informe del período</h2>
        <p className="pg-nota">El PDF y el Excel llevan las mismas cifras de la pantalla, con el mismo período y sus permisos.</p>
        <div className="tabla-desplazable"><table className="pg-tabla">
          <thead><tr><th>Informe</th><th>Descargar</th></tr></thead>
          <tbody>{[{ id: 'todo', texto: 'Informe completo' }, ...VISTAS].map((v) => (
            <tr key={v.id}><td>{v.texto}</td><td><div className="pg-accesos">{(['pdf', 'excel'] as const).map((x) => <a key={x} className="boton secundario" href={conFiltros(`/inicio/${x}`, { vista: v.id, ...fijos })} aria-label={`${v.texto} en ${x === 'pdf' ? 'PDF' : 'Excel'}`}>{x === 'pdf' ? 'PDF' : 'Excel'}</a>)}</div></td></tr>
          ))}</tbody>
        </table></div>
      </section>
      <section className="pg-seccion">
        <h2>WhatsApp, vista previa</h2>
        <p className="aviso-alerta" role="status">Envío automático desactivado. Esta pantalla no envía ni guarda nada: se activa solo con autorización de Gerencia.</p>
        <form className="pg-rango" action="/inicio">
          {Object.entries({ vista: 'informes', ...fijos }).map(([k, v]) => <input key={k} type="hidden" name={k} value={v} />)}
          <label>Destinatario<select name="a" defaultValue={grupo ? 'grupo' : 'gerencia'}><option value="gerencia">Gerencia, chat individual</option><option value="grupo">Grupo de planta</option></select></label>
          <label>Frecuencia<select name="frecuencia" defaultValue={frecuencia}><option value="diaria">Diaria</option><option value="semanal">Semanal, los lunes</option><option value="mensual">Mensual, el día 1</option></select></label>
          <label>Hora<input type="time" name="hora" defaultValue={hora} /></label>
          <fieldset className="pg-casillas"><legend className="solo-lector">Contenido</legend>{CONTENIDOS.map((c) => <label key={c.id}><input type="checkbox" name="c" value={c.id} defaultChecked={elegidos.includes(c.id)} />{c.texto}</label>)}</fieldset>
          <button className="boton secundario">Ver mensaje</button>
        </form>
        {grupo && <p className="pg-nota">A un grupo no van montos, existencias ni nombres de clientes o personas, aunque se elija Finanzas.</p>}
        <pre className="pg-mensaje">{mensajeWhatsApp({ planta, periodo, grupo, contenidos: elegidos, indicadores, decisiones })}</pre>
      </section>
    </>
  );
}
