import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import FormularioAccion from '@/componentes/FormularioAccion';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import { agruparPorLinea, nombreConLinea } from '@/lib/turnosLinea';
import { ESTADOS_LISTA, fechaLarga, finTurno, plazoTurnoH, horaBolivia, horaConDia, kgTexto, pctSigno, unidadesTexto, type EstadoLista } from '@/lib/turnos';
import { POR_PAGINA, cargarTurnos, leerFiltros, minutosTexto, toneladas, totalesTurnos, urlTurnos, type FilaTurno, type FiltrosTurnos } from '@/lib/turnosLista';
import { aprobarTurno, terminarCorreccion } from '@/app/planta/acciones';
import LineasAhora from '@/app/planta/LineasAhora';
import { estadoSilo, type ConteoSemana } from '@/lib/conteoSilos';
import { cierraPorDia, cierreAtrasado, pct, type CierreDia, type LineaCierre } from '@/lib/cierreDia';

export const dynamic = 'force-dynamic';

type Permisos = Awaited<ReturnType<typeof consultarPermisos>>['data'];

/**
 * Producción → Turnos v3 (diseño Subframe «Turnos - v3 lista con filtros (escritorio)» y documento de reglas,
 * sección Producción – Turnos): todos los turnos (abiertos y cerrados) con pestañas por estado, filtros,
 * diferencia contra la tolerancia de configuración, y un menú ⋮ que depende del estado.
 */
export default async function PaginaTurnos({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const f = leerFiltros(sp);
  const hoy = hoyBolivia();
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, lista, { data: conteoData }, { data: lineasAbrir }] = await Promise.all([
    consultarPermisos(supabase),
    cargarTurnos(f),
    // T3a: conteo semanal de silos. Mientras falten conteos de la semana, el Balance oficial queda frenado.
    supabase.rpc('conteo_silos', {}),
    supabase.from('turnos_planta').select('linea_id').eq('estado', 'abierto'),
  ]);
  const conteo = conteoData as ConteoSemana | null;
  const silosSinContar = conteo ? conteo.silos.filter((s) => ['sin_contar', 'recontar'].includes(estadoSilo(s))) : [];
  const balanceFrenado = silosSinContar.length > 0;
  const conAbierto = new Set(((lineasAbrir ?? []) as { linea_id: string }[]).map((x) => x.linea_id));
  const paraAbrir = lista.opciones.lineas.filter((l) => !conAbierto.has(l.id));
  const tol = lista.limites.toleranciaPct.toLocaleString('es-BO');
  const excel = urlTurnos(f, { pagina: 1 }, '/produccion/turnos/exportar');

  const cabecera = (
    <div className="rp-cabecera rp-cabecera-fila">
      <div>
        <p className="rp-migas"><Link href="/produccion">Producción</Link> › <span>Turnos</span></p>
        <h1>Turnos</h1>
        <p className="rp-bajada">Registro de cada turno por línea. Producción revisa y aprueba al cierre.</p>
      </div>
      <div className="rp-acciones t3-acciones">
        {permisos.veBalance && <Link className="boton secundario" href={`/produccion/parte?fecha=${hoy}`}>Parte diario</Link>}
        {permisos.veBalance && (balanceFrenado
          ? <span className="boton secundario t3-apagado" aria-disabled="true" title={`Faltan ${silosSinContar.length} conteos de silos de esta semana: regístrelos para ver el Balance oficial.`}>Balance oficial</span>
          : <Link className="boton secundario" href={`/produccion/balance?fecha=${hoy}`}>Balance oficial</Link>)}
        <a className="boton secundario" href={excel}>Excel</a>
        {permisos.operaPlanta && (
          <details className="t3-menu t3-abrir">
            <summary className="boton">+ Abrir turno</summary>
            <div className="t3-menu-caja" role="menu">
              <small>Línea</small>
              {paraAbrir.map((l) => <Link key={l.id} role="menuitem" href={`/produccion/turnos?linea=${l.id}#abrir`}>{l.nombre}</Link>)}
              {paraAbrir.length === 0 && <span className="t3-menu-nota">Todas las líneas tienen un turno abierto.</span>}
              {permisos.corrigeTurnosEnPlazo && (<>
                <small className="t3-menu-sep">Turno atrasado (ya terminó)</small>
                {lista.opciones.lineas.map((l) => <Link key={`a${l.id}`} role="menuitem" href={`/produccion/turnos?linea=${l.id}&atrasado=1#abrir`}>{l.nombre}</Link>)}
              </>)}
            </div>
          </details>
        )}
      </div>
    </div>
  );

  const avisoSilos = balanceFrenado ? (
    <p className="t3-aviso-silos">
      <span aria-hidden="true">⚠</span>
      <span>Silos: {silosSinContar.length === 1 ? 'falta 1 conteo' : `faltan ${silosSinContar.length} conteos`} de la semana ({silosSinContar.map((s) => s.codigo).join(', ')}) · frena el Balance oficial</span>
      <Link href="/produccion/silos">Registrar</Link>
    </p>
  ) : null;

  if (lista.error) {
    return <section className="rp-pagina">{cabecera}<div className="mensaje-error">No se pudieron cargar los turnos: {lista.error}</div></section>;
  }

  const totalTodos = ESTADOS_LISTA.reduce((s, e) => s + lista.porEstado[e.id], 0);
  const tot = totalesTurnos(lista.filas);
  const paginas = Math.max(1, Math.ceil(lista.total / POR_PAGINA));
  const desde = lista.total ? (f.pagina - 1) * POR_PAGINA + 1 : 0;
  const hasta = Math.min(lista.total, f.pagina * POR_PAGINA);
  // Agrupados por día (fecha del turno).
  const dias: { fecha: string; filas: FilaTurno[] }[] = [];
  for (const x of lista.pagina) {
    const d = dias.find((g) => g.fecha === x.t.fecha);
    if (d) d.filas.push(x); else dias.push({ fecha: x.t.fecha, filas: [x] });
  }
  // Turnos · E1: cierres del día de las líneas «por día» que aparecen en esta página.
  const lineasPorDia = lista.opciones.lineas.filter((l) => l.registro_consumo === 'dia');
  const { data: cierresData } = lineasPorDia.length && dias.length
    ? await supabase.from('cierres_dia_planta').select('id, linea_id, fecha, estado, envasado_kg, descarte_kg, his_ext_kg, salida_kg')
      .in('linea_id', lineasPorDia.map((l) => l.id)).in('fecha', dias.map((d) => d.fecha)).neq('estado', 'anulado')
    : { data: [] };
  const cierres = (cierresData ?? []) as Pick<CierreDia, 'id' | 'linea_id' | 'fecha' | 'estado' | 'envasado_kg' | 'descarte_kg' | 'his_ext_kg' | 'salida_kg'>[];
  const lineaDe = (id: string) => lista.opciones.lineas.find((l) => l.id === id);

  return (
    <section className="rp-pagina">
      {cabecera}
      <LineasAhora linea={sp.linea} cerrado={sp.cerrado} base="/produccion/turnos" compacta opera={permisos.operaPlanta} aviso={avisoSilos}
        atrasado={sp.atrasado === '1' && permisos.corrigeTurnosEnPlazo} />

      <div className="t3-panel">
        <div className="t3-pestanas">
          <nav aria-label="Estado del turno">
            <Link href={urlTurnos(f, { estado: 'todos' })} aria-current={f.estado === 'todos' ? 'page' : undefined}>Todos <span>{totalTodos}</span></Link>
            {ESTADOS_LISTA.map((e) => (
              <Link key={e.id} href={urlTurnos(f, { estado: e.id })} aria-current={f.estado === e.id ? 'page' : undefined} className={`t3-p-${e.id}`}>
                {e.texto} <span>{lista.porEstado[e.id]}</span>
              </Link>
            ))}
          </nav>
          <div className="t3-solo">
            <small>Solo ver:</small>
            <Link href={urlTurnos(f, { fuera: !f.fuera })} className={`t3-chip-fuera${f.fuera ? ' activo' : ''}`} aria-pressed={f.fuera}>
              Fuera de tolerancia (±{tol} %) · {lista.fueraTotal}{f.fuera ? ' ✕' : ''}
            </Link>
          </div>
        </div>

        <Filtros f={f} opciones={lista.opciones} hoy={hoy} />

        <div className="t3-tabla" role="table" aria-label="Turnos">
          <div className="t3-fila t3-encabezado" role="row">
            <span role="columnheader">Línea y turno</span><span role="columnheader">Jefe</span><span role="columnheader">Presentación · lote</span>
            <span role="columnheader" className="num">Envasado</span><span role="columnheader" className="num">Merma (pérdida)</span><span role="columnheader" className="num">HIS-EXT</span>
            <span role="columnheader" className="num">Paradas</span><span role="columnheader">Diferencia</span><span role="columnheader">Estado</span>
            <span role="columnheader"><span className="solo-lector">Acciones</span></span>
          </div>
          {lista.total === 0 && (
            <p className="vacio-catalogo">No hay turnos con estos filtros. {f.estado !== 'todos' || f.fuera || f.linea || f.producto || f.plantilla || f.jefe || f.q
              ? <Link href={urlTurnos({ ...f, estado: 'todos', fuera: false, linea: '', producto: '', plantilla: '', jefe: '', q: '' })}>Quitar filtros</Link>
              : 'Las líneas los abren arriba, en «Líneas ahora».'}</p>
          )}
          {dias.map((d) => {
            const envKg = d.filas.reduce((s, x) => s + x.r.envasadoKg, 0);
            return (
              <div key={d.fecha} role="rowgroup">
                <div className="t3-dia" role="row">
                  <strong role="cell">{d.fecha === hoy ? 'Hoy · ' : ''}{fechaLarga(d.fecha)}</strong>
                  <span role="cell">{d.filas.length} turno{d.filas.length === 1 ? '' : 's'} · {toneladas(envKg)} envasadas</span>
                </div>
                {d.filas.map((x) => {
                  const ln = lineaDe(x.t.linea_id);
                  const porDia = cierraPorDia(ln, x.t.fecha);
                  return <Fila key={x.t.id} x={x} permisos={permisos} tol={tol}
                    cierreDia={porDia ? (cierres.find((c) => c.linea_id === x.t.linea_id && c.fecha === x.t.fecha)?.estado ?? 'falta') : null} />;
                })}
                {[...new Set(d.filas.map((x) => x.t.linea_id))].map((lid) => lineaDe(lid)).filter((l): l is LineaCierre => cierraPorDia(l, d.fecha)).map((l) => (
                  <FilaCierreDia key={`cierre-${l.id}`} linea={l} fecha={d.fecha} permisos={permisos}
                    cierre={cierres.find((c) => c.linea_id === l.id && c.fecha === d.fecha) ?? null}
                    abiertos={d.filas.some((x) => x.t.linea_id === l.id && (x.estado === 'abierto' || x.estado === 'vencido'))} />
                ))}
              </div>
            );
          })}
        </div>

        <div className="t3-pie">
          <strong>Totales del filtro ({lista.total} turno{lista.total === 1 ? '' : 's'})</strong>
          <span>Envasado {toneladas(tot.envasadoKg)}{unidadesTexto(tot) ? ` · ${unidadesTexto(tot)}` : ''}</span>
          <span>Merma (pérdida) {toneladas(tot.mermaKg)}{tot.mermaPct != null ? ` (${tot.mermaPct.toLocaleString('es-BO')} %)` : ''}</span>
          <span>HIS-EXT {toneladas(tot.hisExtKg)}{tot.hisExtPct != null ? ` (${tot.hisExtPct.toLocaleString('es-BO')} %)` : ''}</span>
          <span>Paradas {minutosTexto(tot.paradaMin)}</span>
          <span className="t3-paginas">
            {desde}–{hasta} de {lista.total}
            {f.pagina > 1 ? <Link href={urlTurnos(f, { pagina: f.pagina - 1 })} aria-label="Página anterior">‹</Link> : <span aria-hidden="true">‹</span>}
            {f.pagina < paginas ? <Link href={urlTurnos(f, { pagina: f.pagina + 1 })} aria-label="Página siguiente">›</Link> : <span aria-hidden="true">›</span>}
          </span>
        </div>
      </div>
      <p className="ayuda">Diferencia = materia prima que entró − (envasado + mermas), en % de la materia prima. Merma (pérdida) = solo Descarte y HIS-EXT = aprovechado al silo HIS, ambos en % de la materia prima que entró; el reproceso no suma. Tolerancia ±{tol} %, paradas en ámbar desde {lista.limites.paradaAmbarMin} min y merma a revisar sobre {lista.limites.mermaAlertaPct.toLocaleString('es-BO')} % (Configuración). El balance oficial es el del día.</p>
    </section>
  );
}

/** Barra de filtros (GET): buscador, rango de fechas, línea, producto, turno y «Más filtros» (jefe, fechas a mano). */
function Filtros({ f, opciones, hoy }: { f: FiltrosTurnos; opciones: { lineas: { id: string; nombre: string }[]; productos: { id: string; nombre: string }[]; plantillas: { id: string; nombre: string; linea_id?: string | null }[]; jefes: { id: string; nombre: string }[] }; hoy: string }) {
  const corto = (d: string) => `${Number(d.slice(8, 10))}/${Number(d.slice(5, 7))}`;
  const rangoTexto = f.rango === 'hoy' ? 'Hoy' : f.rango === '30' ? 'Últimos 30 días' : f.rango === 'personalizado' ? 'Fechas' : 'Últimos 7 días';
  return (
    <FiltrosAutomaticos className="t3-filtros">
      {f.estado !== 'todos' && <input type="hidden" name="estado" value={f.estado} />}
      {f.fuera && <input type="hidden" name="fuera" value="1" />}
      <label className="t3-buscar"><span className="solo-lector">Buscar</span><input type="search" name="q" defaultValue={f.q} placeholder="Buscar lote o jefe" /></label>
      <details className="t3-menu t3-rango">
        <summary className="t3-campo activo">{rangoTexto} · {corto(f.desde)} al {corto(f.hasta)}</summary>
        <div className="t3-menu-caja" role="menu">
          <Link role="menuitem" href={urlTurnos(f, { rango: 'hoy' })}>Hoy</Link>
          <Link role="menuitem" href={urlTurnos(f, { rango: '7' })}>Últimos 7 días</Link>
          <Link role="menuitem" href={urlTurnos(f, { rango: '30' })}>Últimos 30 días</Link>
          <span className="t3-menu-nota">Otras fechas: «Más filtros».</span>
        </div>
      </details>
      <label className="t3-campo"><span>Línea:</span>
        <select data-auto name="lin" defaultValue={f.linea}><option value="">Todas</option>{opciones.lineas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</select></label>
      <label className="t3-campo"><span>Producto:</span>
        <select data-auto name="producto" defaultValue={f.producto}><option value="">Todos</option>{opciones.productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
      <label className="t3-campo"><span>Turno:</span>
        <select data-auto name="turno" defaultValue={f.plantilla}><option value="">Todos</option>
          {/* Turnos por línea: agrupados por línea; «Línea · Turno» porque varias líneas pueden tener su «Noche». */}
          {agruparPorLinea(opciones.plantillas.map((p) => ({ ...p, hora_inicio: '', hora_fin: '' })), opciones.lineas).map((g) => (
            <optgroup key={g.lineaId ?? 'generales'} label={g.titulo}>
              {g.turnos.map((p) => <option key={p.id} value={p.id}>{nombreConLinea(p, (id) => opciones.lineas.find((l) => l.id === id)?.nombre)}</option>)}
            </optgroup>
          ))}</select></label>
      <details className="t3-mas" open={!!f.jefe}>
        <summary>Más filtros</summary>
        <div>
          <label>Jefe de turno<select data-auto name="jefe" defaultValue={f.jefe}><option value="">Todos</option>{opciones.jefes.map((j) => <option key={j.id} value={j.id}>{j.nombre}</option>)}</select></label>
          <label>Desde<input type="date" name="desde" defaultValue={f.desde} max={hoy} /></label>
          <label>Hasta<input type="date" name="hasta" defaultValue={f.hasta} max={hoy} /></label>
        </div>
      </details>
      <button className="boton secundario boton-chico">Filtrar</button>
    </FiltrosAutomaticos>
  );
}

/** Una fila de la lista: cifras, diferencia, estado, acción principal y menú ⋮ según el estado. */
function Fila({ x, permisos, tol, cierreDia }: { x: FilaTurno; permisos: Permisos; tol: string; cierreDia: CierreDia['estado'] | 'falta' | null }) {
  const t = x.t;
  const ficha = `/produccion/turnos/${t.id}`;
  const conMotivo = x.estado === 'aprobado' && !!t.motivo_aprobacion;
  const abierto = x.estado === 'abierto' || x.estado === 'vencido';
  const horario = abierto
    ? `${horaBolivia(t.abierto_en)} · abierto`
    : `${horaBolivia(t.abierto_en)} a ${horaConDia(t.cerrado_en, t.fecha)}`;
  const estado = ((): { texto: string; clase: string } => {
    switch (x.estado as EstadoLista) {
      case 'abierto': return { texto: 'Abierto', clase: 'verde' };
      case 'vencido': return { texto: 'Vencido sin cerrar', clase: 'rojo' };
      case 'por_aprobar': return { texto: 'Por aprobar', clase: 'oro' };
      case 'en_correccion': return { texto: `En corrección hasta ${horaBolivia(t.correccion_hasta)}`, clase: 'oro' };
      case 'aprobado': return conMotivo ? { texto: 'Aprobado con motivo', clase: 'rojo t3-borde' } : { texto: 'Aprobado', clase: 'gris' };
    }
  })();
  return (
    <div className={`t3-fila${x.estado === 'por_aprobar' ? ' por-aprobar' : ''}${x.estado === 'vencido' ? ' vencido' : ''}`} role="row">
      <span role="cell" data-etiqueta="Línea y turno"><Link href={ficha}><strong>{t.linea?.nombre} · {t.turno?.nombre?.split(' - ')[0]}</strong></Link><small>{horario}</small></span>
      <span role="cell" data-etiqueta="Jefe">{t.jefe_apertura?.nombre}{t.jefe_cierre && t.jefe_cierre.nombre !== t.jefe_apertura?.nombre ? <small>Cerró {t.jefe_cierre.nombre}</small> : null}</span>
      <span role="cell" data-etiqueta="Presentación · lote" className="t3-pres">
        {x.presentaciones.length === 0 ? <small>Sin envasado</small> : x.presentaciones.map((p) => <span key={p} className="t3-etiqueta">{p}</span>)}
        {x.lotes.length > 0 && <small>{x.lotes.length === 1 ? 'Lote' : 'Lotes'} {x.lotes.join(' · ')}</small>}
      </span>
      <span role="cell" data-etiqueta="Envasado" className="num"><strong>{toneladas(x.r.envasadoKg)}</strong>{unidadesTexto(x.r) ? <small>{unidadesTexto(x.r)}</small> : null}</span>
      <span role="cell" data-etiqueta="Merma (pérdida)" className="num"><strong className={x.mermaAlta ? 'rojo' : undefined}>{kgTexto(x.r.descarteKg)}</strong>
        {x.mermaPct != null && <small className={x.mermaAlta ? 'rojo' : undefined}>{x.mermaPct.toLocaleString('es-BO')} %{x.mermaAlta ? ' · revisar' : ''}</small>}</span>
      <span role="cell" data-etiqueta="HIS-EXT" className="num"><strong>{kgTexto(x.r.hisExtKg)}</strong>
        {x.hisExtPct != null && <small>{x.hisExtPct.toLocaleString('es-BO')} %</small>}</span>
      <span role="cell" data-etiqueta="Paradas" className={`num${x.paradaAlta ? ' oro' : ''}`}>{minutosTexto(x.r.paradaMin)}</span>
      <span role="cell" data-etiqueta="Diferencia">
        {abierto ? <small>Al cerrar</small>
          : cierreDia ? (cierreDia === 'falta'
            ? <small title="La salida de soya y las mermas se registran en el Cierre del día">Al cierre del día</small>
            : <span className="rp-pildora gris" title="Salida y mermas del Cierre del día, repartidas según lo envasado">Repartido</span>)
          : <span className={`rp-pildora ${x.fuera ? 'rojo' : 'gris'}`} title={x.fuera ? `Fuera de la tolerancia de ±${tol} %` : `Dentro de la tolerancia de ±${tol} %`}>{x.sinDatos ? 'Sin datos' : pctSigno(x.diferenciaPct)}</span>}
      </span>
      <span role="cell" data-etiqueta="Estado" className="t3-estado"><span className={`rp-pildora ${estado.clase}`}>{estado.texto}</span>
        {conMotivo && <small>{t.aprobador?.nombre ?? 'Producción'} · <Link href={`${ficha}#aprobacion`} title={t.motivo_aprobacion ?? undefined}>Ver motivo</Link></small>}</span>
      <span role="cell" className="t3-accion">
        {cierreDia && x.estado === 'por_aprobar'
          ? <Link href={`/produccion/turnos/cierre?linea=${t.linea_id}&fecha=${t.fecha}`} className="boton secundario boton-chico" title="Se aprueba con el Cierre del día">Ver día</Link>
          : <Principal x={x} permisos={permisos} ficha={ficha} />}
        <Menu x={x} permisos={permisos} ficha={ficha} />
      </span>
    </div>
  );
}

/** Turnos · E1: fila «Cierre del día» al final de cada día de una línea «por día» (diseño «Cierre diario D1 - lista»). */
function FilaCierreDia({ linea, fecha, cierre, abiertos, permisos }: {
  linea: LineaCierre; fecha: string; abiertos: boolean; permisos: Permisos;
  cierre: Pick<CierreDia, 'id' | 'estado' | 'envasado_kg' | 'descarte_kg' | 'his_ext_kg' | 'salida_kg'> | null;
}) {
  const href = `/produccion/turnos/cierre?linea=${linea.id}&fecha=${fecha}`;
  const estado = cierre
    ? cierre.estado === 'aprobado' ? { texto: 'Aprobado', clase: 'gris' } : { texto: 'Por aprobar', clase: 'oro' }
    : abiertos ? { texto: 'Esperando turnos', clase: 'gris' }
      : cierreAtrasado(fecha) ? { texto: 'Falta registrar', clase: 'rojo' } : { texto: 'Falta registrar', clase: 'oro' };
  const p = (n: number) => (cierre ? pct(n, cierre.salida_kg) : null);
  return (
    <div className={`t3-fila cd-fila-dia${cierre?.estado === 'registrado' || (!cierre && !abiertos) ? ' por-aprobar' : ''}`} role="row">
      <span role="cell" data-etiqueta="Línea y turno"><Link href={href}><strong>{linea.nombre} · Cierre del día</strong></Link>
        <small>{cierre ? `Salida de soya ${Number(cierre.salida_kg).toLocaleString('es-BO', { maximumFractionDigits: 0 })} kg` : 'Mermas y salida de soya del día'}</small></span>
      <span role="cell" data-etiqueta="Jefe"><small>Jefe de día</small></span>
      <span role="cell" data-etiqueta="Presentación · lote"><small>{cierre ? 'Repartido a los turnos según lo envasado' : 'Se registra en la mañana siguiente'}</small></span>
      <span role="cell" data-etiqueta="Envasado" className="num">{cierre ? <strong>{toneladas(Number(cierre.envasado_kg))}</strong> : '—'}</span>
      <span role="cell" data-etiqueta="Merma (pérdida)" className="num">{cierre ? <><strong>{kgTexto(Number(cierre.descarte_kg))}</strong><small>{p(Number(cierre.descarte_kg))?.toLocaleString('es-BO')} %</small></> : '—'}</span>
      <span role="cell" data-etiqueta="HIS-EXT" className="num">{cierre ? <><strong>{kgTexto(Number(cierre.his_ext_kg))}</strong><small>{p(Number(cierre.his_ext_kg))?.toLocaleString('es-BO')} %</small></> : '—'}</span>
      <span role="cell" data-etiqueta="Paradas" className="num">—</span>
      <span role="cell" data-etiqueta="Diferencia"><small title="La salida se calcula: el día siempre cuadra. El control real es la medida del silo.">Calculada</small></span>
      <span role="cell" data-etiqueta="Estado" className="t3-estado"><span className={`rp-pildora ${estado.clase}`}>{estado.texto}</span></span>
      <span role="cell" className="t3-accion">
        {!cierre && !abiertos && permisos.operaPlanta ? <Link href={href} className="boton boton-chico">Registrar</Link>
          : cierre?.estado === 'registrado' && permisos.apruebaTurnos ? <Link href={href} className="boton secundario boton-chico t3-revisar">Revisar</Link>
            : <Link href={href} className="boton secundario boton-chico">Ver</Link>}
      </span>
    </div>
  );
}

function Principal({ x, permisos, ficha }: { x: FilaTurno; permisos: Permisos; ficha: string }) {
  if (x.estado === 'por_aprobar' && permisos.apruebaTurnos) {
    // Dentro de la tolerancia se aprueba desde la lista; fuera, «Revisar» abre la ficha (allí se escribe el motivo).
    return x.fuera
      ? <Link href={`${ficha}#aprobar`} className="boton secundario boton-chico t3-revisar">Revisar</Link>
      : <FormularioAccion accion={aprobarTurno.bind(null, x.t.id)} boton="Aprobar" claseBoton="boton boton-chico">{null}</FormularioAccion>;
  }
  if (x.estado === 'vencido' && permisos.operaPlanta) return <Link href={`/planta/${x.t.id}/cerrar`} className="boton peligro boton-chico">Cerrar</Link>;
  return <Link href={ficha} className="boton secundario boton-chico">Ver</Link>;
}

/** Menú ⋮: solo lo que aplica al estado. La única forma de corregir un turno aprobado es «Corregir» (administrador, con motivo). */
/** ¿Sigue dentro del plazo de registros (desde la hora de fin del turno)? */
function dentroDelPlazo(t: FilaTurno['t']): boolean {
  const fin = finTurno(t);
  return fin != null && Date.now() <= fin + plazoTurnoH(t) * 3_600_000;
}

function Menu({ x, permisos, ficha }: { x: FilaTurno; permisos: Permisos; ficha: string }) {
  const titulo: Record<EstadoLista, string> = {
    abierto: 'Turno abierto', vencido: 'Turno vencido sin cerrar', por_aprobar: 'Turno por aprobar', en_correccion: 'Turno en corrección', aprobado: 'Turno aprobado',
  };
  return (
    <details className="t3-menu t3-puntos">
      <summary aria-label="Más acciones">⋮</summary>
      <div className="t3-menu-caja" role="menu">
        <small>{titulo[x.estado]}</small>
        <Link role="menuitem" href={ficha}>Ver ficha del turno</Link>
        {x.estado === 'abierto' && permisos.operaPlanta && <Link role="menuitem" href={`/planta/${x.t.id}`}>Registrar</Link>}
        {x.estado === 'vencido' && permisos.operaPlanta && <Link role="menuitem" href={`/planta/${x.t.id}/cerrar`}>Cerrar turno</Link>}
        {x.estado === 'en_correccion' && permisos.operaPlanta && <Link role="menuitem" href={`/planta/${x.t.id}`}>Registrar corrección<small className="t3-menu-ayuda">Agregar o anular registros</small></Link>}
        {x.estado === 'en_correccion' && (
          <FormularioAccion accion={terminarCorreccion.bind(null, x.t.id)} boton="Terminar corrección" claseBoton="t3-menu-boton" clase="t3-menu-form">
            <small className="t3-menu-ayuda">Vuelve a «Por aprobar»</small>
          </FormularioAccion>
        )}
        {(x.estado === 'aprobado' || x.estado === 'por_aprobar') && permisos.reabreTurnos && (
          <Link role="menuitem" href={`${ficha}?corregir=1#corregir`}>Corregir<small className="t3-menu-ayuda">Reabre · con motivo</small></Link>
        )}
        {x.estado === 'por_aprobar' && !permisos.reabreTurnos && permisos.corrigeTurnosEnPlazo && dentroDelPlazo(x.t) && (
          <Link role="menuitem" href={`${ficha}?corregir=1#corregir`}>Corregir<small className="t3-menu-ayuda">Reabre · con motivo · dentro de {plazoTurnoH(x.t)} h</small></Link>
        )}
        <Link role="menuitem" href={`${ficha}#historial`}>Historial de cambios</Link>
        {!(x.estado === 'abierto' || x.estado === 'vencido') && <Link role="menuitem" href={`${ficha}?imprimir=1`} className="t3-menu-sep">Imprimir parte del turno</Link>}
      </div>
    </details>
  );
}
