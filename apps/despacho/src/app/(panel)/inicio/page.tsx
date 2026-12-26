import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { conFiltros } from '@/lib/carteras';
import { CONTENIDOS, MAX_PREGUNTA, TEMAS, mensajeWhatsApp, responder } from '@/lib/panel/asistente';
import type { Seccion } from '@/lib/panel/modelo';
import { conteoACiegas, leerPanel, vePanel } from '@/lib/panel/panelServidor';
import { leerPeriodo, parametros, textoTramo } from '@/lib/panel/periodo';
import { APOYOS, MAX_DECISIONES, PARTES, VISTAS, decisionesDe, esVista, leerVista, nombreVista, secciones, tarjetas } from '@/lib/panel/vistas';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { crearClienteServidor } from '@/lib/supabase/server';
import Trabajo from '../pendientes/Trabajo';
import FiltroPeriodo from './FiltroPeriodo';
import { Decisiones, EstadoInformacion, SeccionPanel, TarjetaPrincipal } from './Piezas';
import './inicio.css';

export const dynamic = 'force-dynamic';

type Parametros = Record<string, string | string[] | undefined>;
const uno = (v: string | string[] | undefined) => (Array.isArray(v) ? v[0] : v) || undefined;

/** Inicio gerencial: ocho vistas dentro de una sola pantalla. Solo lee; todo se resuelve en la pantalla de cada módulo. */
export default async function PaginaInicio({ searchParams }: { searchParams: Promise<Parametros> }) {
  const sp = await searchParams, supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  // Apagado, o sin permiso de Gerencia: la pantalla de entrada de siempre.
  if (!vePanel(permisos)) redirect('/');
  const hoy = hoyBolivia(), vista = leerVista(uno(sp.vista)), p = leerPeriodo({ periodo: uno(sp.periodo), desde: uno(sp.desde), hasta: uno(sp.hasta), comparar: uno(sp.comparar) }, hoy);
  const deVista = esVista(vista), partes = deVista ? PARTES[vista] : PARTES.resumen;
  const [d, ciegas, { data: empresa }] = await Promise.all([vista === 'pendientes' ? null : leerPanel(supabase, permisos, p, hoy, partes), vista === 'pendientes' ? conteoACiegas(supabase, permisos) : false, supabase.from('empresa').select('ciudad').maybeSingle()]);
  const planta = (empresa as { ciudad: string | null } | null)?.ciudad?.split(',')[0]?.trim() || 'Planta';
  const fijos = parametros(p), ir = (x: Record<string, string | undefined>) => conFiltros('/inicio', { vista: vista === 'resumen' ? undefined : vista, ...fijos, ...x });
  const conPeriodo = vista !== 'pendientes';
  const decisiones = d ? decisionesDe(d) : [], ss = d && deVista ? secciones(vista, d) : [], lista = d?.pendientes?.lista ?? [];
  const pendientes = (g?: string) => conFiltros('/inicio', { vista: 'pendientes', ...fijos, g });
  // Lo que cambia cómo se lee el panel queda a la vista; las explicaciones van en «Estado de la información».
  const avisos = d ? [...d.fuentes.filter((f) => f.estado === 'error').map((f) => `${f.nombre}: ${f.dato.toLowerCase()}.`), ...(d.fuentes.some((f) => f.estado === 'conteo') ? ['Hay un conteo físico abierto: los saldos están ocultos.'] : [])] : [];

  return (
    <div className="pg">
      <AvisoLectura />
      <header className="pg-cabeza">
        <div><h1>{vista === 'resumen' ? 'Centro de control gerencial' : nombreVista(vista)}</h1><p>Planta {planta}{conPeriodo ? ` · ${textoTramo(p)}` : ''}</p></div>
        {conPeriodo && <FiltroPeriodo key={`${p.clave}${p.comparar}${p.desde}${p.hasta}`} accion="/inicio" vista={vista} periodo={p.clave} comparar={p.comparar} desde={p.desde} hasta={p.hasta} hoy={hoy} />}
        <div className="pg-accesos">{APOYOS.map((a) => <Link key={a.id} className="boton secundario" href={ir({ vista: a.id })} aria-current={vista === a.id ? 'page' : undefined}>{a.texto}</Link>)}</div>
      </header>
      <nav className="pg-vistas" aria-label="Vistas del Inicio">
        {VISTAS.map((x) => <Link key={x.id} href={conFiltros('/inicio', { vista: x.id === 'resumen' ? undefined : x.id, ...fijos })} aria-current={vista === x.id ? 'page' : undefined}>{x.corto}</Link>)}
      </nav>
      {avisos.length > 0 && <p className="aviso-alerta" role="alert">{avisos.join(' ')}</p>}
      {vista === 'pendientes' && <Trabajo supabase={supabase} permisos={permisos} sinDetalle={ciegas} base="/inicio" fijos={{ vista: 'pendientes', ...fijos }} filtros={{ f: uno(sp.f), m: uno(sp.m), p: uno(sp.p), q: uno(sp.q), r: uno(sp.r), g: uno(sp.g), t: uno(sp.t) }} />}
      {d && vista === 'resumen' && (
        <>
          <section aria-label="Indicadores gerenciales" className="pg-kpis">{ss[0]!.indicadores!.map((i) => <TarjetaPrincipal key={i.id} i={i} p={p} />)}</section>
          <EstadoInformacion indicadores={ss[0]!.indicadores!} fuentes={d.fuentes} p={p} />
          <Decisiones lista={decisiones.slice(0, MAX_DECISIONES)} total={lista.length} conError={!d.pendientes || d.pendientes.sinLeer.length > 0} bandeja={pendientes()}
            reparto={[{ destino: 'usted', n: lista.filter((x) => x.mio).length, href: pendientes('mio') }, { destino: 'gerencia', n: lista.filter((x) => !x.mio && (x.paraGerencia || x.porDesignar)).length }, { destino: 'area', n: lista.filter((x) => !x.mio && !x.paraGerencia && !x.porDesignar).length }]} />
        </>
      )}
      {(vista === 'resumen' ? ss.slice(1) : ss).map((s, i) => <SeccionPanel key={s.titulo} s={s} oculto={vista === 'riesgos' && i === 0} />)}
      {d && deVista && vista !== 'resumen' && ss.some((s) => s.indicadores?.length) && <EstadoInformacion indicadores={ss.flatMap((s) => s.indicadores ?? [])} fuentes={d.fuentes} p={p} />}
      {d && vista === 'asistente' && <Asistente pregunta={uno(sp.pregunta)} fijos={fijos} contenido={secciones('resumen', d)} decisiones={decisiones} completos={!!d.pendientes && !d.pendientes.sinLeer.length} />}
      {d && vista === 'informes' && <Informes sp={sp} fijos={fijos} planta={planta} periodo={textoTramo(p)} indicadores={tarjetas(d)} decisiones={decisiones} />}
    </div>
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
