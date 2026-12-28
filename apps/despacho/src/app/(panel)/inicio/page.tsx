import { Suspense } from 'react';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { conFiltros } from '@/lib/carteras';
import { CONTENIDOS, MAX_PREGUNTA, TEMAS, mensajeWhatsApp, responder } from '@/lib/panel/asistente';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { ACCESOS, LINEAS, PARTES_ACCESO, capacidadCentro, casos, casosPanel, leerAcceso, leerLinea, recortar, respaldo, seccionesCentro, supuestosHoy, tarjetasLinea, type AccesoCentro, type CodigoLinea } from '@/lib/panel/centro';
import { saldos, tablaSaldos, ubicaciones, type Sector } from '@/lib/panel/almacen';
import { ACCESOS_INV, PARTES_INV, asuntosInv, capacidadInv, cursoInv, indicadoresInv, leerAccesoInv, leerDetalle, marchaInv, resumenInv, seccionesInv, terminadosPT, materialesMP, type AccesoInv, type Busqueda } from '@/lib/panel/inventarios';
import { buscarCadena } from '@/lib/panel/inventariosServidor';
import { NOMBRE_LINEA } from '@/lib/panel/resumenInv';
import { leerMaterial, leerVerMat } from '@/lib/panel/materialesInv';
import { leerTramo } from '@/lib/panel/tablasPT';
import { leerProducto, leerVerPT } from '@/lib/panel/terminadosInv';
import { nombrePresentacion } from '@/lib/lotes';
import { lineasHoy } from '@/lib/panel/hoy';
import { indicadorAutonomia, saldosOcultos } from '@/lib/panel/inventario';
import { textoValor, type Seccion } from '@/lib/panel/modelo';
import { accesoPanel, conteoACiegas, leerPanel, type Acceso } from '@/lib/panel/panelServidor';
import { PERIODOS, PERIODOS_PRODUCCION, leerPeriodo, parametros, textoTramo, type Periodo } from '@/lib/panel/periodo';
import { APOYOS, MAX_DECISIONES, PARTES, PARTES_MONITOR, VISTAS, capacidadDe, decisionesDe, esVista, leerVista, nombreVista, secciones, tarjetas } from '@/lib/panel/vistas';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { diaPlanta } from '@/lib/planProduccion';
import { hoyBolivia } from '@/lib/reportes';
import { crearClienteServidor } from '@/lib/supabase/server';
import { HORIZONTE_PENDIENTES, SIN_LIMITE } from '@/lib/trabajo';
import Trabajo from '../pendientes/Trabajo';
import CapacidadHarina from './Capacidad';
import FiltroPeriodo from './FiltroPeriodo';
import Historial from './Historial';
import Vistas from './Vistas';
import { Buscador, Mapa } from './Inventarios';
import ResumenInv from './ResumenInv';
import MaterialesInv from './MaterialesInv';
import TerminadosInv from './TerminadosInv';
import { Frescura, PantallaCompleta } from './Pantalla';
import { EstadoInformacion, SeccionPanel } from './Piezas';
import Planta from './Planta';
import PracticaConteo from './Practica';
import { Accesos, Alertas, Respaldo, TarjetasLinea } from './Produccion';
import { DecisionesHoy, DecisionesMonitor, Disciplina, Fuentes, Lineas, Tarjeta8 } from './Resumen';
import { Actualizacion, Casos, ProyeccionCierre } from './Simulacion';
import './inicio.css';
import './resumen.css';
import './produccion.css';
import './inventarios.css';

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
  // Producción trabaja con el día de planta: hasta las 03:00 sigue siendo el de ayer. Sin período elegido abre en el día; los demás conservan el mes.
  const vista = leerVista(uno(sp.vista)), produccion = vista === 'produccion', inventario = vista === 'inventario', ai = leerAccesoInv(uno(sp.acceso)), hoy = produccion ? diaPlanta() : hoyBolivia(), p = leerPeriodo({ periodo: uno(sp.periodo) ?? (produccion ? 'dia' : undefined), desde: uno(sp.desde), hasta: uno(sp.hasta), comparar: uno(sp.comparar) }, hoy, produccion ? PERIODOS_PRODUCCION : PERIODOS);
  const linea = produccion ? leerLinea(uno(sp.linea)) : null, a = leerAcceso(uno(sp.acceso));
  const planta = (empresa as { ciudad: string | null } | null)?.ciudad?.split(',')[0]?.trim() || 'Planta', fijos = parametros(p.clave === 'turno' ? { ...p, clave: 'dia', comparar: 'anterior' } : p), resumen = vista === 'resumen', conPeriodo = vista !== 'pendientes' && !resumen && !inventario, monitor = (resumen || produccion) && uno(sp.monitor) === '1', ahora = fechaHoraBo(new Date().toISOString());
  const ir = (v: string) => conFiltros('/inicio', { vista: v === 'resumen' ? undefined : v, ...fijos }), propios = produccion ? { vista, acceso: a === 'resumen' ? undefined : a, linea: linea ?? undefined, ...parametros(p) } : inventario ? { vista, acceso: ai === 'resumen' ? undefined : ai, ...fijos } : fijos;
  return (
    <div className="pg">
      <header className="pg-cabeza">
        {resumen ? <div className="rg-cabeza"><div><h1>{monitor ? 'Planta hoy' : nombreVista(vista)}</h1><p className="rg-corte">{ahora}, hora de Bolivia</p></div><Planta planta={planta} /></div> : <div><h1>{monitor ? 'Líneas ahora' : nombreVista(vista)}</h1><p>{produccion ? <>Planta {planta} · {p.clave === 'turno' ? 'Último turno del día de planta' : textoTramo(p)}</> : <>Planta {planta}{conPeriodo ? ` · ${textoTramo(p)}` : inventario ? ` · Ahora, ${ahora}` : ''}</>}</p></div>}
        {conPeriodo && !monitor && <FiltroPeriodo key={`${p.clave}${p.comparar}${p.desde}${p.hasta}${linea}`} accion="/inicio" vista={vista} periodo={p.clave} comparar={p.comparar} desde={p.desde} hasta={p.hasta} hoy={hoy} {...(produccion ? { opciones: PERIODOS_PRODUCCION, fijos: { ...(a === 'resumen' ? {} : { acceso: a }), ...(linea && unaLinea(a) ? { linea } : {}) }, linea: unaLinea(a) ? undefined : { valor: linea ?? '', opciones: LINEAS } } : {})} />}
        <div className="pg-accesos">{!monitor && APOYOS.map((a) => <Link key={a.id} className="boton secundario" href={ir(a.id)} aria-current={vista === a.id ? 'page' : undefined}>{a.texto}</Link>)}
          {(resumen || produccion) && <><Link className={`boton secundario rg-monitor${monitor ? '' : ' rg-grande-solo'}`} href={conFiltros('/inicio', { ...propios, monitor: monitor ? undefined : '1' })}>{monitor ? 'Volver a la vista privada' : produccion ? 'Vista de planta' : 'Vista para monitor'}</Link><PantallaCompleta /></>}{inventario && <PantallaCompleta />}</div>
      </header>
      {!monitor && <Vistas actual={vista} opciones={VISTAS.map((x) => ({ id: x.id, texto: x.corto, href: ir(x.id) }))} />}
      {/* La cabecera y las vistas salen enseguida; las cifras llegan cuando la base responde. */}
      <Suspense key={JSON.stringify(sp)} fallback={<p className="pg-vacio" role="status">Leyendo los datos de la planta…</p>}>
        <Contenido sp={sp} supabase={supabase} acceso={acceso} vista={vista} p={p} hoy={hoy} planta={planta} monitor={monitor} a={a} linea={linea} />
      </Suspense>
    </div>
  );
}

async function Contenido({ sp, supabase, acceso, vista, p, hoy, planta, monitor, a, linea }: { a: AccesoCentro; linea: CodigoLinea | null; monitor: boolean; sp: Parametros; supabase: Awaited<ReturnType<typeof crearClienteServidor>>; acceso: Acceso; vista: ReturnType<typeof leerVista>; p: Periodo; hoy: string; planta: string }) {
  const { permisos } = acceso, fijos = parametros(p), deVista = esVista(vista);
  if (vista === 'pendientes') {
    const pedidos = Number(uno(sp.dias)), dias = HORIZONTES.includes(pedidos) ? pedidos : HORIZONTE_PENDIENTES, ciegas = await conteoACiegas(supabase, permisos);
    const historial = uno(sp.h) === '1', ir = (h?: string) => conFiltros('/inicio', { vista: 'pendientes', ...fijos, h });
    const pestanas = <nav className="segmento-estado" aria-label="Qué pendientes"><Link href={ir()} className={historial ? undefined : 'activo'} aria-current={historial ? undefined : 'page'}>Abiertos</Link><Link href={ir('1')} className={historial ? 'activo' : undefined} aria-current={historial ? 'page' : undefined}>Historial</Link></nav>;
    if (historial) return <><AvisoLectura />{pestanas}<Historial supabase={supabase} sinDetalle={ciegas} fijos={{ vista: 'pendientes', ...fijos, h: '1' }} q={uno(sp.q)} pagina={Number(uno(sp.pag))} /></>;
    return <><AvisoLectura />{pestanas}<Trabajo supabase={supabase} permisos={permisos} sinDetalle={ciegas} base="/inicio" horizonte={{ dias, opciones: HORIZONTES }} fijos={{ vista: 'pendientes', ...fijos }} filtros={{ f: uno(sp.f), m: uno(sp.m), p: uno(sp.p), q: uno(sp.q), r: uno(sp.r), g: uno(sp.g), t: uno(sp.t) }} /></>;
  }
  if (monitor) {
    const m = await leerPanel(supabase, acceso, p, hoy, PARTES_MONITOR);
    return <><AvisoLectura /><p className="pg-nota">Vista para un monitor compartido: sin montos, saldos, nombres ni evaluaciones. La sesión sigue siendo la suya: no deje el teclado al alcance de otros.</p><Lineas xs={m.planta ? lineasHoy(m.produccion?.lineas ?? [], m.planta) : []} monitor /><DecisionesMonitor lista={decisionesDe(m).filter((x) => vista !== 'produccion' || (x.clase !== 'comercial' && x.clase !== 'economica')).slice(0, MAX_DECISIONES)} /><div className="rg-fuentes"><Frescura leido={m.leido} /></div></>;
  }
  if (vista === 'produccion') return <Centro d={await leerPanel(supabase, acceso, p, hoy, partesCentro(a, p.clave === 'turno'))} a={a} linea={linea} p={p} hoy={hoy} />;
  if (vista === 'inventario') {
    const ai = leerAccesoInv(uno(sp.acceso)), d = await leerPanel(supabase, acceso, p, hoy, PARTES_INV[ai]), lote = uno(sp.lote);
    // La cadena de un lote lleva kilos: con un conteo a ciegas no se consulta.
    const b = ai === 'trazabilidad' && lote && d.inventario && !saldosOcultos(d.inventario) ? await buscarCadena(supabase, lote) : null;
    return <Inventarios d={{ ...d, busqueda: b }} a={ai} b={b} sp={sp} p={p} fijos={fijos} planta={planta} />;
  }
  const d = await leerPanel(supabase, acceso, p, hoy, deVista ? PARTES[vista] : PARTES.resumen);
  const decisiones = decisionesDe(d), ss = deVista ? secciones(vista, d) : [];
  // Lo que cambia cómo se lee el panel queda a la vista; las explicaciones van en «Estado de la información».
  const avisos = [...d.fuentes.filter((f) => f.estado === 'error').map((f) => `${f.nombre}: ${f.dato.toLowerCase()}.`), ...(d.fuentes.some((f) => f.estado === 'conteo') ? ['Hay un conteo físico abierto: los saldos están ocultos.'] : [])];
  return (
    <>
      <AvisoLectura />
      {avisos.length > 0 && <p className="aviso-alerta" role="alert">{avisos.join(' ')}</p>}
      {vista === 'resumen' ? <Resumido d={d} p={p} hoy={hoy} fijos={fijos} ss={ss} decisiones={decisiones} /> : ss.map((s, i) => <SeccionPanel key={s.titulo} s={s} oculto={vista === 'riesgos' && i === 0} />)}
      {deVista && vista !== 'resumen' && ss.some((s) => s.indicadores?.length) && <EstadoInformacion indicadores={ss.flatMap((s) => s.indicadores ?? [])} fuentes={d.fuentes} p={p} />}
      {vista === 'asistente' && <Asistente pregunta={uno(sp.pregunta)} fijos={fijos} contenido={secciones('resumen', d)} decisiones={decisiones} completos={!!d.pendientes && !d.pendientes.sinLeer.length} />}
      {vista === 'informes' && <Informes sp={sp} fijos={fijos} planta={planta} periodo={textoTramo(p)} indicadores={tarjetas(d)} decisiones={decisiones} />}
    </>
  );
}

/** Un turno se separa del día con el detalle por turno: solo entonces se lee en los accesos que no lo usan. */
/** Accesos que ya son de una línea o de la planta: ahí no se elige línea, pero la elegida se conserva al volver. */
const unaLinea = (a: AccesoCentro) => a === 'harina' || a === 'leche' || a === 'materiales';
const partesCentro = (a: AccesoCentro, turno: boolean) => (turno ? [...new Set([...PARTES_ACCESO[a], 'hoy' as const, 'balance' as const])] : PARTES_ACCESO[a]);

/** Centro de control de producción (01.02): nueve accesos con el mismo período, la misma línea y un solo corte. */
function Centro({ d: todo, a, linea, p, hoy }: { d: Awaited<ReturnType<typeof leerPanel>>; a: AccesoCentro; linea: CodigoLinea | null; p: Periodo; hoy: string }) {
  const d = recortar(todo, a === 'materiales' ? null : a === 'harina' || a === 'leche' ? a : linea, p.clave === 'turno'), ir = (x: AccesoCentro, l: CodigoLinea | null = linea) => conFiltros('/inicio', { vista: 'produccion', acceso: x === 'resumen' ? undefined : x, linea: l ?? undefined, ...parametros(p) });
  const ss = a === 'resumen' ? [] : seccionesCentro(a, d), avisos = [...d.fuentes.filter((f) => f.estado === 'error').map((f) => `${f.nombre}: ${f.dato.toLowerCase()}.`), ...(d.fuentes.some((f) => f.estado === 'conteo') ? ['Hay un conteo físico abierto: los saldos, los consumos y las conciliaciones están ocultos.'] : [])];
  const propios = casosPanel(d, ir), lista = a === 'resumen' ? casos(d, decisionesDe(d), ir) : [], sup = a === 'resumen' || a === 'plan' || a === 'harina' ? supuestosHoy(d) : null, cap = a === 'materiales' ? capacidadCentro(d) : null, sinTurno = p.clave === 'turno' && d.produccion && !d.produccion.turnos.length;
  return (
    <>
      <AvisoLectura />
      <Accesos actual={a} opciones={ACCESOS.map((x) => ({ id: x.id, texto: x.texto, href: ir(x.id) }))} />
      {avisos.length > 0 && <p className="aviso-alerta" role="alert">{avisos.join(' ')}</p>}
      {sinTurno && <p className="pg-vacio" role="status">Hoy no hay ningún turno registrado en esta selección. Elija Día o un período más largo.</p>}
      <Actualizacion leido={d.leido} corte={fechaHoraBo(d.leido).slice(11)} />
      {a === 'resumen' ? (
        <>
          <Alertas xs={propios} />
          <TarjetasLinea xs={tarjetasLinea(d)} periodo={p.clave === 'turno' ? 'Último turno' : p.desde === p.hasta ? `Día ${fechaBo(p.hasta)}` : textoTramo(p)} sup={sup} ver={{ harina: ir('harina'), leche: ir('leche') }} />
          <div className="rg-dos"><Casos lista={lista.slice(0, 5)} total={lista.length} hoy={hoy} conError={!d.pendientes || d.pendientes.sinLeer.length > 0} bandeja={conFiltros('/inicio', { vista: 'pendientes' })} /><Respaldo filas={respaldo(d)} href={ir('confiabilidad')} alcance={`Del período elegido, ${textoTramo(p)}. Harina y soya para leche no se suman.`} /></div>
        </>
      ) : (
        <>
          {(a === 'plan' || a === 'harina') && sup && <details className="pg-estado pc-proyectar"><summary><strong>Proyectar el cierre de harina</strong><span>Horas, ritmo, espacio y envasado; no guarda nada</span></summary><ProyeccionCierre s={sup.s} nominal={sup.nominal} /></details>}
          {cap && <CapacidadHarina c={cap} ingrediente="Ver Inventario y Calidad" />}
          {ss.map((s) => <SeccionPanel key={s.titulo} s={s} />)}
        </>
      )}
      <EstadoInformacion indicadores={(a === 'resumen' ? seccionesCentro('resumen', d) : ss).flatMap((s) => s.indicadores ?? [])} fuentes={d.fuentes} p={p} />
    </>
  );
}

const TODOS: Sector[] = ['harina', 'materia', 'ingredientes', 'naves', 'otros'];
/** Centro de control de Inventarios y Calidad (01.03): diez accesos con un solo corte. Los saldos son los de ahora, no los del período. */
function Inventarios({ d, a, b, sp, p, fijos, planta }: { d: Awaited<ReturnType<typeof leerPanel>>; a: AccesoInv; b: Busqueda | null; sp: Parametros; p: Periodo; fijos: Record<string, string>; planta: string }) {
  const ir = (x: AccesoInv, mas: Record<string, string | undefined> = {}) => conFiltros('/inicio', { vista: 'inventario', acceso: x === 'resumen' ? undefined : x, ...fijos, ...mas }), inv = d.inventario, visible = !!inv && !saldosOcultos(inv);
  const pt = visible && a === 'terminados' ? terminadosPT(d) : null, mp = visible && a === 'materiales' ? materialesMP(d) : null, ss = pt || mp ? [] : seccionesInv(a, d, { ir }), cap = visible && a === 'silos' ? capacidadInv(d) : null, us = visible && d.almacen?.lotes && a === 'silos' ? ubicaciones(d.almacen, inv) : null, resumido = visible && a === 'resumen' ? resumenInv(d) : null, sinBase = cap ? marchaInv(d).sinBase : null;
  const errores = d.fuentes.filter((f) => f.estado === 'error').map((f) => `${f.nombre}: ${f.dato.toLowerCase()}.`);
  return (
    <>
      <AvisoLectura />
      <Accesos de="Inventario y Calidad" actual={a} opciones={ACCESOS_INV.map((x) => ({ id: x.id, texto: x.texto, href: ir(x.id) }))} />
      {errores.length > 0 && <p className="aviso-alerta" role="alert">{errores.join(' ')}</p>}
      {!resumido && <Actualizacion leido={d.leido} corte={fechaHoraBo(d.leido).slice(11)} />}
      {resumido ? (
        <ResumenInv v={resumido} asuntos={asuntosInv(d, ir, resumido)} inicial={leerDetalle(uno(sp.detalle))} planta={planta} enlaces={{ silos: ir('silos'), calidad: ir('calidad'), compromisos: ir('compromisos'), conteo: ir('conteo'), trazabilidad: ir('trazabilidad'), pendientes: conFiltros('/inicio', { vista: 'pendientes' }) }}>
          <SeccionPanel s={{ titulo: 'Los saldos, por separado', tablas: [tablaSaldos(saldos(d.almacen!, inv!, cursoInv(d)), cursoInv(d))] }} />
        </ResumenInv>
      ) : (
        <>
          {a === 'trazabilidad' && visible && <Buscador b={b} fijos={fijos} ir={(lote) => ir('trazabilidad', { lote })} />}
          {pt && <TerminadosInv key={JSON.stringify(sp)} v={pt} planta={planta} compromisos={ir('compromisos')} inicial={{ producto: leerProducto(uno(sp.producto), pt, NOMBRE_LINEA), ver: sp.lugar || sp.presentacion ? 'rotacion' : leerVerPT(uno(sp.ver)), enT: uno(sp.unidad) === 't', tramo: leerTramo((k) => uno(sp[k]), pt.hoy), filtro: { lugar: uno(sp.lugar)?.slice(0, 40) ?? '', presentacion: uno(sp.presentacion) === 'granel' ? nombrePresentacion('granel') : '' } }} />}
          {mp && <MaterialesInv key={JSON.stringify(sp)} v={mp} planta={planta} inicial={{ producto: leerMaterial(uno(sp.producto), mp), ver: leerVerMat(uno(sp.ver)), lugar: uno(sp.lugar)?.slice(0, 40) }} />}
          {cap && <CapacidadHarina c={cap} ingrediente="Ver los terminados" destino={ir('terminados', { producto: 'harina', presentacion: 'granel' })} sinBase={sinBase?.motivo} />}
          {us && <Mapa us={us} sectores={TODOS} verLotes={(u) => (u.sector === 'harina' || u.sector === 'naves' ? ir('terminados', { lugar: u.codigo }) : null)} />}
          {ss.map((s) => <SeccionPanel key={s.titulo} s={s} oculto={a === 'trazabilidad' && !b?.cadena && visible} />)}
          {a === 'conteo' && <PracticaConteo />}
        </>
      )}
      <EstadoInformacion indicadores={resumido ? indicadoresInv(d, resumido) : ss.flatMap((s) => s.indicadores ?? [])} fuentes={d.fuentes} p={p} />
    </>
  );
}

/** El Resumen ejecutivo. Arriba, lo que se decide; después los ocho indicadores; lo demás queda plegado y completo. */
function Resumido({ d, p, hoy, fijos, ss, decisiones }: { d: Awaited<ReturnType<typeof leerPanel>>; p: Periodo; hoy: string; fijos: Record<string, string>; ss: Seccion[]; decisiones: ReturnType<typeof decisionesDe> }) {
  const lista = d.pendientes?.lista ?? [], ocho = ss[0]!.indicadores!, cap = capacidadDe(d), autonomia = d.inventario ? indicadorAutonomia(d.inventario) : null, nombre = PERIODOS.find((x) => x.id === p.clave)!.texto, flojas = ocho.filter((i) => i.valor === null || i.falta).length;
  const pendientes = (g?: string) => conFiltros('/inicio', { vista: 'pendientes', ...fijos, g }), conPeriodo = (h: string) => (h.startsWith('/inicio?') ? `${h}&${new URLSearchParams(fijos)}` : h);
  const de = (t: string) => ss.find((s) => s.titulo === t)?.indicadores ?? [], plegadas = ss.filter((s) => !['Operación y compromisos', 'Líneas hoy'].includes(s.titulo)).map((s) => (s.titulo === 'Desempeño operativo' ? { ...s, indicadores: s.indicadores?.filter((i) => i.id === 'plan') } : s));
  return (
    <>
      <Fuentes fuentes={d.fuentes} hoy={fechaBo(hoy)}><Frescura leido={d.leido} /><a className="rg-datos" href="#confianza">{flojas ? `${flojas} de ${ocho.length} cifras provisionales` : 'Datos completos'}<span aria-hidden="true"> ↓</span></a></Fuentes>
      <Lineas xs={d.planta ? lineasHoy(d.produccion?.lineas ?? [], d.planta) : []} />
      <div className="rg-dos">
        <DecisionesHoy lista={decisiones.slice(0, MAX_DECISIONES)} total={lista.length} asuntos={decisiones.length} conError={!d.pendientes || d.pendientes.sinLeer.length > 0} bandeja={pendientes()}
          reparto={[{ destino: 'usted', n: lista.filter((x) => x.mio).length, href: pendientes('mio') }, { destino: 'gerencia', n: lista.filter((x) => !x.mio && (x.paraGerencia || x.porDesignar)).length }, { destino: 'area', n: lista.filter((x) => !x.mio && !x.paraGerencia && !x.porDesignar).length }]} />
        {cap ? <CapacidadHarina c={cap} ingrediente={autonomia?.valor != null ? `Autonomía: ${textoValor(autonomia)}, el ingrediente que se acaba primero` : 'Ver autonomía por ingrediente'} />
          : <section className="rg-oscuro"><header><h2>Capacidad de harina</h2></header><p>{ss.find((s) => s.titulo === 'Capacidad de harina')?.nota}</p></section>}
      </div>
      <section className="rg-operacion" aria-labelledby="rg-operacion">
        <header><div><h2 id="rg-operacion">Operación y compromisos</h2><p className="pg-nota">El período cambia lo que dice «{nombre}»: {textoTramo(p)}. Lo que dice «Ahora» y las líneas de hoy no cambian.</p></div>
          <FiltroPeriodo key={`${p.clave}${p.comparar}${p.desde}${p.hasta}`} accion="/inicio" vista="resumen" periodo={p.clave} comparar={p.comparar} desde={p.desde} hasta={p.hasta} hoy={hoy} /></header>
        <div className="rg-ocho">{ocho.map((i) => <Tarjeta8 key={i.id} i={i} p={p} periodo={nombre} href={conPeriodo(i.enlace ?? '/inicio?vista=riesgos')} />)}</div>
      </section>
      <Disciplina xs={[...de('Desempeño operativo').filter((i) => i.id !== 'plan'), ...de('Confiabilidad de los datos').filter((i) => i.id === 'por-aprobar')]} href={conPeriodo('/inicio?vista=desempeno')} />
      <details className="pg-estado rg-detalle"><summary><strong>Más detalle del período</strong><span>Ventas y producción, inventarios, liquidez y confianza por área</span></summary><div className="pg">{plegadas.map((s) => <SeccionPanel key={s.titulo} s={s} />)}</div></details>
      <EstadoInformacion indicadores={ocho} fuentes={d.fuentes} p={p} />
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
