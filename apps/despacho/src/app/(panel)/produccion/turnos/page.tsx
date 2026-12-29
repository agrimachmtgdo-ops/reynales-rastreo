import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import { agruparPorLinea, nombreConLinea } from '@/lib/turnosLinea';
import { ESTADOS_LISTA, fechaLarga, horaBolivia, horaConDia, kgTexto, pctSigno, unidadesTexto, type EstadoLista } from '@/lib/turnos';
import { POR_PAGINA, cargarTurnos, leerFiltros, materiaPrimaKg, minutosTexto, toneladas, totalesTurnos, urlTurnos, type FilaTurno, type FiltrosTurnos } from '@/lib/turnosLista';
import { horarioReal, horometroImposible, periodoTurno, producidoTurno, rendimientoPorLinea, usaDuracionUnica } from '@/lib/revisionTurno';
import './revision.css';
import '@/app/planta/cancelarTurno.css';
import LineasAhora from '@/app/planta/LineasAhora';
import { textoSituaciones } from '@/lib/hisExtPendientes';
import { estadoSilo, type ConteoSemana } from '@/lib/conteoSilos';
import { quienEnvaso, terminoSinCerrar, type QuienRegistro, type TurnoCancelado } from '@/lib/turnoCancelar';
import { cierraPorDia, cierreAtrasado, pct, type CierreDia, type LineaCierre } from '@/lib/cierreDia';

export const dynamic = 'force-dynamic';

type Permisos = Awaited<ReturnType<typeof consultarPermisos>>['data'];

/**
 * Producción → Turnos v4 (diseño Subframe «Turnos v4.1 - lista (formato profesional)», aprobado 13-dic-2026):
 * indicadores del filtro arriba, líneas en píldoras, tres pestañas (Por atender, Aprobados, Todos), filtros que
 * se aplican solos, filas agrupadas por día y línea (el Cierre del día primero), columna «Materia prima», toda la
 * fila abre la ficha y el botón aparece solo si hay algo que hacer. Las demás acciones (corregir, historial,
 * imprimir) están en la ficha. Solo presentación: sin cambios en la base de datos.
 */
export default async function PaginaTurnos({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const f = leerFiltros(sp);
  const hoy = hoyBolivia();
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, lista, { data: conteoData }, { data: lineasAbrir }, { data: porDeclararData }, { data: canceladosData }] = await Promise.all([
    consultarPermisos(supabase),
    cargarTurnos(f),
    // T3a: conteo semanal de silos. Mientras falten conteos de la semana, el Balance oficial queda frenado.
    supabase.rpc('conteo_silos', {}),
    supabase.from('turnos_planta').select('linea_id').eq('estado', 'abierto'),
    // Harina: con HIS-EXT por declarar la materia prima está incompleta y el rendimiento no se muestra.
    supabase.rpc('his_ext_por_declarar'),
    // Turnos abiertos por error: no cuentan en la lista; se consultan aparte. Sin la migración, no hay pestaña.
    supabase.rpc('turnos_cancelados', { p_desde: f.desde, p_hasta: f.hasta }),
  ]);
  const cancelados = Array.isArray(canceladosData) ? (canceladosData as TurnoCancelado[]).filter((x) => !f.linea || x.linea_id === f.linea) : null;
  const porDeclarar = new Set((Array.isArray(porDeclararData) ? porDeclararData as { turno_id: string }[] : []).map((x) => x.turno_id));
  const conteo = conteoData as ConteoSemana | null;
  const silosSinContar = conteo ? conteo.silos.filter((s) => ['sin_contar', 'recontar'].includes(estadoSilo(s))) : [];
  const balanceFrenado = silosSinContar.length > 0;
  const conAbierto = new Set(((lineasAbrir ?? []) as { linea_id: string }[]).map((x) => x.linea_id));
  const paraAbrir = lista.opciones.lineas.filter((l) => !conAbierto.has(l.id));
  const tol = lista.limites.toleranciaPct.toLocaleString('es-BO');
  const excel = urlTurnos(f, { pagina: 1, ...(f.estado === 'cancelado' ? { estado: 'todos' as const } : {}) }, '/produccion/turnos/exportar');
  const corto = (d: string) => `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)}`;
  const periodo = f.desde === f.hasta ? fechaLarga(f.desde) : `${corto(f.desde)} al ${corto(f.hasta)}`;

  const cabecera = (
    <div className="rp-cabecera rp-cabecera-fila t4-cabecera">
      <div>
        <p className="rp-migas"><Link href="/produccion">Producción</Link> › <span>Turnos</span></p>
        <h1>Turnos de planta</h1>
        <p className="rp-bajada">{periodo} · {lista.opciones.lineas.map((l) => l.nombre).join(' y ') || 'Sin líneas'}</p>
      </div>
      <div className="rp-acciones t3-acciones">
        {(permisos.veBalance || permisos.apruebaTurnos) && <Link className="boton secundario" href="/produccion/por-aprobar">Por aprobar</Link>}
        {permisos.veBalance && <Link className="boton secundario" href={`/produccion/parte?fecha=${hoy}`}>Parte diario</Link>}
        {permisos.veBalance && (balanceFrenado
          ? <span className="boton secundario t3-apagado" aria-disabled="true" title={`Faltan ${silosSinContar.length} conteos de silos de esta semana: regístrelos para ver el Balance oficial.`}>Balance oficial</span>
          : <Link className="boton secundario" href={`/produccion/balance?fecha=${hoy}`}>Balance oficial</Link>)}
        <details className="t3-menu">
          <summary className="boton secundario t4-mas-acciones" aria-label="Más acciones">⋯</summary>
          <div className="t3-menu-caja" role="menu">
            <a role="menuitem" href={excel}>Descargar Excel<small className="t3-menu-ayuda">Con los filtros de la lista</small></a>
            <Link role="menuitem" href="/produccion/turnos/jornadas">Balance por jornada<small className="t3-menu-ayuda">Soya para leche: producto, subproductos y descartes</small></Link>
            {(permisos.esAdmin || permisos.perfiles.includes('gerencia')) && <Link role="menuitem" href="/produccion/turnos/excepciones">Aprobación excepcional<small className="t3-menu-ayuda">Turnos históricos sin horas</small></Link>}
            {permisos.operaPlanta && permisos.corrigeTurnosEnPlazo && (<>
              <small className="t3-menu-sep">Registrar turno atrasado (ya terminó)</small>
              {lista.opciones.lineas.map((l) => <Link key={`a${l.id}`} role="menuitem" href={`/produccion/turnos?linea=${l.id}&atrasado=1#abrir`}>{l.nombre}</Link>)}
            </>)}
          </div>
        </details>
        {permisos.operaPlanta && (
          <details className="t3-menu t3-abrir">
            <summary className="boton">+ Abrir turno</summary>
            <div className="t3-menu-caja" role="menu">
              <small>Línea</small>
              {paraAbrir.map((l) => <Link key={l.id} role="menuitem" href={`/produccion/turnos?linea=${l.id}#abrir`}>{l.nombre}</Link>)}
              {paraAbrir.length === 0 && <span className="t3-menu-nota">Todas las líneas tienen un turno abierto.</span>}
            </div>
          </details>
        )}
      </div>
    </div>
  );

  const avisoSilos = balanceFrenado ? (
    <p className="t3-aviso-silos" title={silosSinContar.map((s) => s.codigo).join(', ')}>
      <strong>{silosSinContar.length === 1 ? '1 silo sin medir' : `${silosSinContar.length} silos sin medir`} esta semana</strong>
      <span>· frena el Balance oficial</span>
      <Link href="/produccion/silos">Medir ›</Link>
    </p>
  ) : null;

  if (lista.error) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error">No se pudieron cargar los turnos: {lista.error}</div></section></>;
  }

  const totalTodos = ESTADOS_LISTA.reduce((s, e) => s + lista.porEstado[e.id], 0);
  const porAtender = totalTodos - lista.porEstado.aprobado;
  // Abierto, por declarar y por aprobar nunca se suman en una sola cifra: el que falta declarar todavía no se puede aprobar.
  const declarar = lista.filas.filter((x) => x.estado === 'por_aprobar' && porDeclarar.has(x.t.id)).length;
  const situaciones = textoSituaciones({ abierto: lista.porEstado.abierto + lista.porEstado.vencido, por_declarar: declarar, por_aprobar: Math.max(0, lista.porEstado.por_aprobar - declarar) });
  const tot = totalesTurnos(lista.filas);
  const paginas = Math.max(1, Math.ceil(lista.total / POR_PAGINA));
  const desde = lista.total ? (f.pagina - 1) * POR_PAGINA + 1 : 0;
  const hasta = Math.min(lista.total, f.pagina * POR_PAGINA);
  const lineaDe = (id: string) => lista.opciones.lineas.find((l) => l.id === id);
  const ordenLinea = (id: string) => lista.opciones.lineas.findIndex((l) => l.id === id);
  // Agrupados por día (fecha del turno); dentro del día, por línea y en orden de apertura.
  const dias: { fecha: string; filas: FilaTurno[] }[] = [];
  for (const x of lista.pagina) {
    const d = dias.find((g) => g.fecha === x.t.fecha);
    if (d) d.filas.push(x); else dias.push({ fecha: x.t.fecha, filas: [x] });
  }
  for (const d of dias) d.filas.sort((a, b) => ordenLinea(a.t.linea_id) - ordenLinea(b.t.linea_id) || a.t.abierto_en.localeCompare(b.t.abierto_en));
  // Turnos · E1: cierres del día de las líneas «por día» que aparecen en esta página.
  const lineasPorDia = lista.opciones.lineas.filter((l) => l.registro_consumo === 'dia');
  const { data: cierresData } = lineasPorDia.length && dias.length
    ? await supabase.from('cierres_dia_planta').select('id, linea_id, fecha, estado, envasado_kg, descarte_kg, his_ext_kg, salida_kg, silo:silos(codigo)')
      .in('linea_id', lineasPorDia.map((l) => l.id)).in('fecha', dias.map((d) => d.fecha)).neq('estado', 'anulado')
    : { data: [] };
  const cierres = (cierresData ?? []) as unknown as CierreFila[];
  // Quién cargó los envasados de cada turno de la página.
  const { data: quienData } = lista.pagina.length ? await supabase.rpc('turno_quien_registro', { p_turnos: lista.pagina.map((x) => x.t.id) }) : { data: null };
  const quienes = (quienData ?? []) as QuienRegistro[];
  // Encargo B (obs. 27, 31): horómetro mayor que el turno = dato imposible, en rojo en la fila (no se aprueba).
  const cerradosPagina = lista.pagina.filter((x) => x.t.cerrado_en).map((x) => x.t.id);
  const { data: lectData } = cerradosPagina.length
    ? await supabase.from('lecturas_horometro_turno').select('turno_id, apertura, cierre, equipo:equipos_planta(nombre)').in('turno_id', cerradosPagina)
    : { data: [] };
  const lecturas = (lectData ?? []) as unknown as { turno_id: string; apertura: number | null; cierre: number | null; equipo: { nombre: string } | null }[];
  const horometroRojo = new Set(lista.pagina.filter((x) => x.t.cerrado_en && usaDuracionUnica(x.t as typeof x.t & { duracion_unica?: boolean | null }) && horometroImposible(
    lecturas.filter((l) => l.turno_id === x.t.id).map((l) => ({ nombre: l.equipo?.nombre ?? '', apertura: l.apertura, cierre: l.cierre })),
    periodoTurno(x.t as typeof x.t & { marcha_desde?: string | null }).minutos).length > 0).map((x) => x.t.id));
  const rojasPorRevisar = lista.pagina.filter((x) => horometroRojo.has(x.t.id) && x.estado === 'por_aprobar').length;

  // Indicadores del filtro (todas las páginas). El rendimiento solo cuenta turnos con materia prima anotada.
  const conMp = lista.filas.filter((x) => materiaPrimaKg(x.r) > 0);
  const mpKg = conMp.reduce((s, x) => s + materiaPrimaKg(x.r), 0);
  // Encargo B (obs. 30): lo producido (al silo en harina, envasado en soya) y el rendimiento de cada línea sobre lo suyo.
  const esEstimada = (lid: string) => lineaDe(lid)?.registro_produccion === 'estimado';
  const producidoKg = lista.filas.reduce((s, x) => s + producidoTurno(x.r, esEstimada(x.t.linea_id)).kg, 0);
  const rendLineas = rendimientoPorLinea(lista.filas.filter((x) => !porDeclarar.has(x.t.id)).map((x) => ({ lineaId: x.t.linea_id, nombre: lineaDe(x.t.linea_id)?.nombre ?? x.t.linea?.nombre ?? '',
    estimado: esEstimada(x.t.linea_id), entraKg: materiaPrimaKg(x.r), producidoKg: producidoTurno(x.r, esEstimada(x.t.linea_id)).kg })));
  const provisionales = lista.filas.filter((x) => porDeclarar.has(x.t.id)).length;
  const mpPorLinea = lista.opciones.lineas.map((l) => ({ l, kg: conMp.filter((x) => x.t.linea_id === l.id).reduce((s, x) => s + materiaPrimaKg(x.r), 0) })).filter((x) => x.kg > 0);
  const pct1 = (n: number | null) => (n == null ? '—' : `${n.toLocaleString('es-BO')} %`);

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina t4-pagina rv-lista">
      {cabecera}

      <div className="t4-indicadores" aria-label="Resumen del filtro">
        <div className="t4-indicador">
          <small>Materia prima usada</small><strong>{mpKg > 0 ? toneladas(mpKg) : '—'}</strong>
          <span>{mpPorLinea.length ? mpPorLinea.map((x) => `${x.l.nombre} ${x.l.registro_produccion === 'estimado' ? '≈ ' : ''}${toneladas(x.kg)}`).join(' · ') : 'Sin consumos anotados'}</span>
        </div>
        <div className="t4-indicador">
          <small>Producido</small><strong>{toneladas(producidoKg)}</strong>
          <span title="Rendimiento de cada línea sobre lo que produce: al silo en harina, envasado en soya">{rendLineas.length
            ? rendLineas.map((x) => `${x.nombre} ${pct1(x.pct)} ${x.estimado ? 'al silo' : 'envasado'}`).join(' · ')
            : [unidadesTexto(tot), `${lista.total} turno${lista.total === 1 ? '' : 's'}`].filter(Boolean).join(' · ')}{provisionales ? ` · sin ${provisionales === 1 ? '1 turno provisional' : `${provisionales} turnos provisionales`}` : ''}</span>
        </div>
        <div className="t4-indicador">
          <small>Merma</small><strong>{pct1(tot.mermaPct)}</strong>
          <span>Pérdida {kgTexto(tot.mermaKg)} de la materia prima</span>
        </div>
        <div className="t4-indicador rv-neutro">
          <small>HIS-EXT aprovechable</small><strong>{pct1(tot.hisExtPct)}</strong>
          <span>{kgTexto(tot.hisExtKg)} al silo HIS · no es pérdida</span>
        </div>
        <Link href={urlTurnos(f, { estado: 'atender' })} className={`t4-indicador t4-atender${porAtender ? ' hay' : ''}`}>
          <small>Por atender</small><strong>{porAtender}</strong>
          <span className={rojasPorRevisar ? 'rojo' : undefined}>{rojasPorRevisar ? `${rojasPorRevisar} con alerta en rojo` : porAtender ? `${situaciones}${lista.porEstado.en_correccion ? `; ${lista.porEstado.en_correccion} en corrección` : ''}` : 'Todo aprobado'}</span>
        </Link>
      </div>

      <LineasAhora linea={sp.linea} cerrado={sp.cerrado} base="/produccion/turnos" compacta opera={permisos.operaPlanta} aviso={avisoSilos}
        atrasado={sp.atrasado === '1' && permisos.corrigeTurnosEnPlazo} />

      <div className="t3-panel t4-panel">
        <div className="t4-barra">
          <nav className="t4-pestanas" aria-label="Estado del turno">
            <Link href={urlTurnos(f, { estado: 'atender' })} aria-current={f.estado === 'atender' ? 'page' : undefined}>Por atender <span>{porAtender}</span></Link>
            <Link href={urlTurnos(f, { estado: 'aprobado' })} aria-current={f.estado === 'aprobado' ? 'page' : undefined}>Aprobados <span>{lista.porEstado.aprobado}</span></Link>
            <Link href={urlTurnos(f, { estado: 'todos' })} aria-current={f.estado === 'todos' ? 'page' : undefined}>Todos <span>{totalTodos}</span></Link>
            {cancelados && (cancelados.length > 0 || f.estado === 'cancelado') && <Link href={urlTurnos(f, { estado: 'cancelado' })} aria-current={f.estado === 'cancelado' ? 'page' : undefined}>Cancelados <span>{cancelados.length}</span></Link>}
          </nav>
          <Filtros f={f} opciones={lista.opciones} hoy={hoy} tol={tol} fueraTotal={lista.fueraTotal} />
        </div>

        {f.estado === 'cancelado' ? <Cancelados filas={cancelados ?? []} hecho={sp.hecho === '1'} volver={urlTurnos(f, { estado: 'todos' })} /> : (<>
        <div className="t4-tabla" role="table" aria-label="Turnos">
          <div className="t4-fila t4-encabezado" role="row">
            <span role="columnheader">Turno</span><span role="columnheader" className="num">Materia prima</span>
            <span role="columnheader" className="num">Producido</span><span role="columnheader" className="num">Merma</span>
            <span role="columnheader" className="num">HIS-EXT</span><span role="columnheader" className="num">Paradas</span>
            <span role="columnheader">Control</span><span role="columnheader">Estado</span>
          </div>
          {lista.total === 0 && (
            <p className="vacio-catalogo">No hay turnos con estos filtros. {f.estado !== 'todos' || f.fuera || f.linea || f.producto || f.plantilla || f.jefe || f.q
              ? <Link href={urlTurnos({ ...f, estado: 'todos', fuera: false, linea: '', producto: '', plantilla: '', jefe: '', q: '' })}>Quitar filtros</Link>
              : 'Las líneas los abren arriba, en «Líneas ahora».'}</p>
          )}
          {dias.map((d) => {
            const prodKg = d.filas.reduce((s, x) => s + producidoTurno(x.r, esEstimada(x.t.linea_id)).kg, 0);
            const lineasDia = [...new Set(d.filas.map((x) => x.t.linea_id))];
            return (
              <div key={d.fecha} role="rowgroup">
                <div className="t4-dia" role="row">
                  <strong role="cell">{d.fecha === hoy ? 'Hoy · ' : ''}{fechaLarga(d.fecha)}</strong>
                  <span role="cell">{d.filas.length} turno{d.filas.length === 1 ? '' : 's'} · {kgTexto(prodKg)} producidos</span>
                </div>
                {lineasDia.map((lid) => {
                  const ln = lineaDe(lid);
                  const porDia = cierraPorDia(ln, d.fecha);
                  const cierre = porDia ? cierres.find((c) => c.linea_id === lid && c.fecha === d.fecha) ?? null : null;
                  const filasLinea = d.filas.filter((x) => x.t.linea_id === lid);
                  const color = COLORES_LINEA[Math.max(0, ordenLinea(lid)) % COLORES_LINEA.length];
                  return (
                    <div key={lid} role="presentation" className="t4-grupo" style={{ ['--t4-linea' as string]: color }}>
                      {porDia && ln && <FilaCierreDia linea={ln} fecha={d.fecha} permisos={permisos} cierre={cierre}
                        abiertos={filasLinea.some((x) => x.estado === 'abierto' || x.estado === 'vencido')} />}
                      {filasLinea.map((x) => <Fila key={x.t.id} x={x} permisos={permisos} tol={tol} linea={ln} horometroRojo={horometroRojo.has(x.t.id)} porDeclarar={porDeclarar.has(x.t.id)} quien={quienEnvaso(quienes.filter((q) => q.turno_id === x.t.id), x.t.fecha)}
                        cierreDia={porDia ? (cierre?.estado ?? 'falta') : null} />)}
                    </div>
                  );
                })}
              </div>
            );
          })}
        </div>

        <div className="t4-pie">
          <span>{lista.total ? `Mostrando ${desde}–${hasta} de ${lista.total} turno${lista.total === 1 ? '' : 's'}` : 'Sin turnos'}</span>
          <span className="t3-paginas">
            {f.pagina > 1 ? <Link href={urlTurnos(f, { pagina: f.pagina - 1 })} aria-label="Página anterior">‹</Link> : <span aria-hidden="true">‹</span>}
            {f.pagina < paginas ? <Link href={urlTurnos(f, { pagina: f.pagina + 1 })} aria-label="Página siguiente">›</Link> : <span aria-hidden="true">›</span>}
          </span>
          <details className="t4-ayuda">
            <summary>¿Qué significa cada columna?</summary>
            <ul>
              <li><strong>Materia prima</strong>: lo que entró a la línea (soya, subproducto y aditivos). En Soya para leche es la salida del Cierre del día, repartida a los turnos según lo envasado. En líneas con producción estimada (≈) se calcula por receta al cerrar el turno.</li>
              <li><strong>Producido</strong>: en harina, lo que entró al silo de producto (el envasado va después, en su pantalla); en soya, lo envasado. El rendimiento de cada línea es sobre lo producido.</li>
              <li><strong>Merma</strong> = pérdida (solo Descarte) y <strong>HIS-EXT</strong> = aprovechado al silo HIS, ambos en % de la materia prima. El reproceso no suma.</li>
              <li><strong>Control</strong>: cómo se controla el turno. «±%» = materia prima − (envasado + mermas), tolerancia de cada línea (Catálogos → Planta → Líneas). «Repartido del día» y «Medida de silo»: el día siempre cuadra y el control real es la medida del silo. «Estimado por horas»: horas de extrusora × capacidad.</li>
              <li>Paradas en ámbar desde {lista.limites.paradaAmbarMin} min; merma a revisar sobre {lista.limites.mermaAlertaPct.toLocaleString('es-BO')} %. El balance oficial es el del día.</li>
            </ul>
          </details>
        </div>
        </>)}
      </div>
    </section>
    </>
  );
}

/** Turnos abiertos por error y cancelados: quién los abrió, quién los canceló y por qué. No suman en ningún total. */
function Cancelados({ filas, hecho, volver }: { filas: TurnoCancelado[]; hecho: boolean; volver: string }) {
  return (
    <div aria-label="Turnos cancelados">
      {hecho && <div role="status" className="mensaje-ok">Turno cancelado. La línea y el horario quedaron libres.</div>}
      {filas.length === 0 ? <p className="vacio-catalogo">No hay turnos cancelados en estas fechas. <Link href={volver}>Ver todos los turnos</Link></p> : (
        <ul className="ct-lista">
          {filas.map((x) => (
            <li key={x.id}>
              <div><strong>{x.linea} · {x.turno?.split(' - ')[0] ?? 'Turno'}</strong><small>{fechaLarga(x.fecha)}</small></div>
              <div><span>«{x.motivo}»</span>
                <small>{x.abierto_por ? `Lo abrió ${x.abierto_por}` : 'Se abrió'}, {horaConDia(x.abierto_en, x.fecha)} · {x.cancelado_por ? `lo canceló ${x.cancelado_por}` : 'se canceló'}, {horaConDia(x.cancelado_en, x.fecha)}</small></div>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

/** Turnos v4: color de cada línea (barra a la izquierda de la fila), por orden de la línea en Catálogos. */
const COLORES_LINEA = ['var(--ry-linea-1, #00963F)', 'var(--ry-linea-2, #E2A900)', 'var(--ry-linea-3, #5A371B)', '#4F7A8C'];

type CierreFila = Pick<CierreDia, 'id' | 'linea_id' | 'fecha' | 'estado' | 'envasado_kg' | 'descarte_kg' | 'his_ext_kg' | 'salida_kg'> & { silo?: { codigo: string } | null };

/** Barra de filtros (GET), se aplica sola: buscador, rango de fechas, línea y «Más filtros» (producto, turno, jefe, fechas, fuera de tolerancia). */
function Filtros({ f, opciones, hoy, tol, fueraTotal }: { f: FiltrosTurnos; opciones: { lineas: { id: string; nombre: string }[]; productos: { id: string; nombre: string }[]; plantillas: { id: string; nombre: string; linea_id?: string | null }[]; jefes: { id: string; nombre: string }[] }; hoy: string; tol: string; fueraTotal: number }) {
  const corto = (d: string) => `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)}`;
  const rangoTexto = f.rango === 'hoy' ? 'Hoy' : f.rango === '30' ? '30 días' : f.rango === 'personalizado' ? 'Fechas' : '7 días';
  const masActivos = [f.producto, f.plantilla, f.jefe, f.fuera].filter(Boolean).length;
  return (
    <FiltrosAutomaticos className="t3-filtros t4-filtros">
      {f.estado !== 'todos' && <input type="hidden" name="estado" value={f.estado} />}
      <label className="t3-buscar t4-buscar"><span className="solo-lector">Buscar</span><input type="search" name="q" defaultValue={f.q} placeholder="Buscar lote o jefe de turno" /></label>
      <details className="t3-menu t3-rango">
        <summary className="t3-campo">{rangoTexto} · {f.desde === f.hasta ? corto(f.desde) : `${corto(f.desde)} al ${corto(f.hasta)}`} ▾</summary>
        <div className="t3-menu-caja" role="menu">
          <Link role="menuitem" href={urlTurnos(f, { rango: 'hoy' })}>Hoy</Link>
          <Link role="menuitem" href={urlTurnos(f, { rango: '7' })}>Últimos 7 días</Link>
          <Link role="menuitem" href={urlTurnos(f, { rango: '30' })}>Últimos 30 días</Link>
          <span className="t3-menu-nota">Otras fechas: «Más filtros».</span>
        </div>
      </details>
      <label className="t3-campo"><span className="solo-lector">Línea</span>
        <select data-auto name="lin" defaultValue={f.linea}><option value="">Todas las líneas</option>{opciones.lineas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</select></label>
      <details className="t3-mas" open={masActivos > 0 && f.fuera}>
        <summary>Más filtros{masActivos ? ` · ${masActivos}` : ''} ▾</summary>
        <div>
          <label>Producto<select data-auto name="producto" defaultValue={f.producto}><option value="">Todos</option>{opciones.productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
          <label>Turno<select data-auto name="turno" defaultValue={f.plantilla}><option value="">Todos</option>
            {/* Turnos por línea: agrupados por línea; «Línea · Turno» porque varias líneas pueden tener su «Noche». */}
            {agruparPorLinea(opciones.plantillas.map((p) => ({ ...p, hora_inicio: '', hora_fin: '' })), opciones.lineas).map((g) => (
              <optgroup key={g.lineaId ?? 'generales'} label={g.titulo}>
                {g.turnos.map((p) => <option key={p.id} value={p.id}>{nombreConLinea(p, (id) => opciones.lineas.find((l) => l.id === id)?.nombre)}</option>)}
              </optgroup>
            ))}</select></label>
          <label>Jefe de turno<select data-auto name="jefe" defaultValue={f.jefe}><option value="">Todos</option>{opciones.jefes.map((j) => <option key={j.id} value={j.id}>{j.nombre}</option>)}</select></label>
          <label>Desde<input type="date" name="desde" defaultValue={f.desde} max={hoy} /></label>
          <label>Hasta<input type="date" name="hasta" defaultValue={f.hasta} max={hoy} /></label>
          <label className="t4-check"><input type="checkbox" data-auto name="fuera" value="1" defaultChecked={f.fuera} /> Solo fuera de tolerancia{fueraTotal ? ` · ${fueraTotal}` : ''}</label>
        </div>
      </details>
      <button className="solo-lector">Buscar</button>
    </FiltrosAutomaticos>
  );
}

type Estado = { texto: string; clase: 'verde' | 'oro' | 'rojo' | 'gris' };
const Pildora = ({ e }: { e: Estado }) => <span className={`t4-estado-pildora ${e.clase}`}><i aria-hidden="true" />{e.texto}</span>;

/** Una fila de la lista (diseño «Turnos v4.1 - lista»): toda la fila abre la ficha; el botón aparece solo si hay algo que hacer. */
function Fila({ x, permisos, tol, cierreDia, linea, horometroRojo = false, porDeclarar = false, quien: cargo = null }: { quien?: ReturnType<typeof quienEnvaso>; x: FilaTurno; permisos: Permisos; tol: string; cierreDia: CierreDia['estado'] | 'falta' | null; linea: LineaCierre | undefined; horometroRojo?: boolean; porDeclarar?: boolean }) {
  const t = x.t;
  const abierto = x.estado === 'abierto' || x.estado === 'vencido';
  // Terminó y nadie lo cerró, pero todavía admite registros.
  const termino = terminoSinCerrar(t, x.estado);
  const destino = (x.estado === 'abierto' || termino) && permisos.operaPlanta ? `/planta/${t.id}` : `/produccion/turnos/${t.id}`;
  const conMotivo = x.estado === 'aprobado' && !!t.motivo_aprobacion;
  const estimado = linea?.registro_produccion === 'estimado';
  const mp = materiaPrimaKg(x.r);
  // Encargo B (obs. 28): horario real de apertura y cierre, no el de la plantilla.
  const horario = horarioReal(t as typeof t & { marcha_desde?: string | null });
  const producido = producidoTurno(x.r, estimado);
  const quien = [linea?.nombre ?? t.linea?.nombre, t.jefe_apertura?.nombre,
    termino ? `terminó ${termino}` : x.estado === 'vencido' ? 'sin cerrar' : x.estado === 'por_aprobar' && t.cerrado_en ? `cerró ${horaBolivia(t.cerrado_en)}` : null].filter(Boolean).join(' · ');
  const porDiaPendiente = !!cierreDia && x.estado === 'por_aprobar';
  const estado: Estado | null = (() => {
    switch (x.estado as EstadoLista) {
      case 'abierto': return { texto: 'Abierto', clase: 'verde' };
      case 'vencido': return termino ? { texto: 'Falta cerrar', clase: 'oro' } : { texto: 'Sin cerrar', clase: 'rojo' };
      case 'por_aprobar': return porDiaPendiente ? null : { texto: 'Por aprobar', clase: 'oro' };
      case 'en_correccion': return { texto: `En corrección hasta ${horaBolivia(t.correccion_hasta)}`, clase: 'oro' };
      case 'aprobado': return { texto: conMotivo ? 'Aprobado · con motivo' : 'Aprobado', clase: 'verde' };
    }
  })();
  const cero = (kg: number) => kg === 0 && (estimado || abierto);
  // Falta declarar: todavía no se puede aprobar.
  const pastilla: Estado | null = estado && porDeclarar && x.estado === 'por_aprobar' ? { texto: 'Falta declarar', clase: 'rojo' } : estado;
  return (
    <div className={`t4-fila t4-turno${x.estado === 'por_aprobar' && !porDiaPendiente ? ' por-aprobar' : ''}${x.estado === 'vencido' && !termino ? ' vencido' : ''}`} role="row">
      <span role="cell" data-etiqueta="Turno" className="t4-nombre">
        <Link href={destino} className="t4-enlace-fila"><strong>{t.turno?.nombre?.split(' - ')[0]} · {horario}</strong></Link>
        <small className={x.estado === 'vencido' && !termino ? 'rojo' : undefined}>{quien}</small>
        {cargo && <small>{cargo.texto}{cargo.fuera && <> · <span className="ct-fuera">fuera del horario</span></>}</small>}
      </span>
      <span role="cell" data-etiqueta="Materia prima" className="num">
        {cierreDia === 'falta' ? <><span className="t4-nada">—</span><small>al cierre del día</small></>
          : mp > 0 ? <><span>{estimado ? '≈ ' : ''}{kgTexto(mp)}</span>{cierreDia ? <small className="oro">repartido</small> : porDeclarar ? <small className="oro">falta HIS-EXT</small> : estimado ? <small>por receta</small> : null}</>
            : <><span className="t4-nada">—</span>{abierto && <small>al cerrar</small>}</>}
      </span>
      <span role="cell" data-etiqueta="Producido" className="num">
        {cero(producido.kg) ? <span className="t4-nada">—</span> : <strong className={horometroRojo ? 'rojo' : undefined}>{kgTexto(producido.kg)}</strong>}
        <small>{producido.alSilo ? (x.r.envasadoKg ? `al silo · envasado ${kgTexto(x.r.envasadoKg)}` : 'al silo') : unidadesTexto(x.r) || 'envasado'}</small></span>
      <span role="cell" data-etiqueta="Merma" className="num">
        {cero(x.r.descarteKg) ? <span className="t4-nada">—</span> : <><span className={x.mermaAlta ? 'rojo' : undefined}>{kgTexto(x.r.descarteKg)}</span>
          {x.mermaAlta && <small className="rojo">{x.mermaPct?.toLocaleString('es-BO')} % · revisar</small>}</>}
      </span>
      <span role="cell" data-etiqueta="HIS-EXT" className="num">{cero(x.r.hisExtKg) ? <span className="t4-nada">—</span> : <span>{kgTexto(x.r.hisExtKg)}</span>}</span>
      <span role="cell" data-etiqueta="Paradas" className={`num${x.paradaAlta ? ' oro' : ''}`}>{minutosTexto(x.r.paradaMin)}</span>
      <span role="cell" data-etiqueta="Control">
        {cierreDia ? (cierreDia === 'falta' ? <span className="t4-control">Al cierre del día</span> : <span className="t4-control oro" title="Salida y mermas del Cierre del día, repartidas según lo envasado">Repartido del día</span>)
          : porDeclarar && !abierto ? <span className="t4-control oro" title="Hay consumos por declarar: el balance no es definitivo">Balance provisional</span>
            : estimado ? <span className="t4-control" title="Horas de extrusora × capacidad; materia prima por receta">Estimado por horas</span>
            : abierto ? <span className="t4-control">Al cerrar</span>
              : <span className={`t4-control ${x.fuera ? 'rojo' : 'verde'}`} title={x.fuera ? `Fuera de la tolerancia de ±${x.tolPct.toLocaleString('es-BO')} %` : `Dentro de la tolerancia de ±${x.tolPct.toLocaleString('es-BO')} %`}>{x.sinDatos ? 'Sin datos' : `${pctSigno(x.diferenciaPct)} diferencia`}</span>}
      </span>
      <span role="cell" data-etiqueta="Estado" className="t4-estado">
        {horometroRojo && x.estado !== 'aprobado' && <Pildora e={{ texto: 'Horómetro mayor al turno', clase: 'rojo' }} />}
        {pastilla ? <Pildora e={pastilla} /> : <small>Se aprueba con el día</small>}
        <span className="t4-accion">
          {porDiaPendiente ? null : <Principal x={x} permisos={permisos} />}
          <Link href={destino} className="t4-ir" aria-hidden="true" tabIndex={-1}>›</Link>
        </span>
      </span>
    </div>
  );
}

/** Turnos · E1: fila «Cierre del día» al inicio del grupo de una línea «por día» (diseño «Turnos v4.1 - lista»). */
function FilaCierreDia({ linea, fecha, cierre, abiertos, permisos }: {
  linea: LineaCierre; fecha: string; abiertos: boolean; permisos: Permisos; cierre: CierreFila | null;
}) {
  const href = `/produccion/turnos/cierre?linea=${linea.id}&fecha=${fecha}`;
  const estado: Estado = cierre
    ? cierre.estado === 'aprobado' ? { texto: 'Aprobado', clase: 'verde' } : { texto: 'Por aprobar', clase: 'oro' }
    : abiertos ? { texto: 'Esperando turnos', clase: 'gris' }
      : cierreAtrasado(fecha) ? { texto: 'Falta registrar', clase: 'rojo' } : { texto: 'Falta registrar', clase: 'oro' };
  const salida = Number(cierre?.salida_kg ?? 0);
  const p = (n: number) => pct(n, salida)?.toLocaleString('es-BO');
  return (
    <div className="t4-fila t4-cierre" role="row">
      <span role="cell" data-etiqueta="Turno" className="t4-nombre">
        <Link href={href} className="t4-enlace-fila"><strong>Cierre del día</strong></Link>
        <small>{linea.nombre} · salida y mermas</small>
      </span>
      <span role="cell" data-etiqueta="Materia prima" className="num">
        {cierre ? <><strong>{kgTexto(salida)}</strong><small>{cierre.silo?.codigo ? `silo ${cierre.silo.codigo}` : 'salida del día'}</small></> : <><span className="t4-nada">—</span><small>se registra en la mañana</small></>}
      </span>
      <span role="cell" data-etiqueta="Envasado" className="num">
        {cierre ? <><strong>{kgTexto(Number(cierre.envasado_kg))}</strong><small className="verde">{p(Number(cierre.envasado_kg))} % de la salida</small></> : <span className="t4-nada">—</span>}
      </span>
      <span role="cell" data-etiqueta="Merma" className="num">{cierre ? <><strong className="rojo">{kgTexto(Number(cierre.descarte_kg))}</strong><small>{p(Number(cierre.descarte_kg))} %</small></> : <span className="t4-nada">—</span>}</span>
      <span role="cell" data-etiqueta="HIS-EXT" className="num">{cierre ? <><strong className="oro">{kgTexto(Number(cierre.his_ext_kg))}</strong><small>{p(Number(cierre.his_ext_kg))} %</small></> : <span className="t4-nada">—</span>}</span>
      <span role="cell" data-etiqueta="Paradas" className="num"><span className="t4-nada">—</span></span>
      <span role="cell" data-etiqueta="Control"><span className="t4-control" title="La salida se calcula: el día siempre cuadra. El control real es la medida del silo.">Medida de silo</span></span>
      <span role="cell" data-etiqueta="Estado" className="t4-estado">
        <Pildora e={estado} />
        <span className="t4-accion">
          {!cierre && !abiertos && permisos.operaPlanta ? <Link href={href} className="boton boton-chico">Registrar</Link>
            : cierre?.estado === 'registrado' && permisos.apruebaTurnos ? <Link href={href} className="boton boton-chico">Revisar</Link> : null}
          <Link href={href} className="t4-ir" aria-hidden="true" tabIndex={-1}>›</Link>
        </span>
      </span>
    </div>
  );
}

/**
 * Botón de la fila solo cuando hay algo que hacer. Encargo B (obs. 29): por aprobar, siempre «Revisar»; se aprueba
 * dentro de la revisión, después de ver alertas y balance.
 */
function Principal({ x, permisos }: { x: FilaTurno; permisos: Permisos }) {
  const ficha = `/produccion/turnos/${x.t.id}`;
  if (x.estado === 'por_aprobar' && permisos.apruebaTurnos) return <Link href={ficha} className="boton secundario boton-chico t3-revisar">Revisar ›</Link>;
  if (x.estado === 'vencido' && permisos.operaPlanta && terminoSinCerrar(x.t, x.estado)) return (<>
    <Link href={`/planta/${x.t.id}`} className="boton secundario boton-chico">Registrar</Link>
    <Link href={`/planta/${x.t.id}/cerrar`} className="boton boton-chico">Cerrar turno</Link>
  </>);
  if (x.estado === 'vencido' && permisos.operaPlanta) return <Link href={`/planta/${x.t.id}/cerrar`} className="boton peligro boton-chico">Cerrar turno</Link>;
  if (x.estado === 'abierto' && permisos.operaPlanta) return <Link href={`/planta/${x.t.id}`} className="boton secundario boton-chico">Registrar</Link>;
  if (x.estado === 'en_correccion' && permisos.operaPlanta) return <Link href={`/planta/${x.t.id}`} className="boton secundario boton-chico">Corregir</Link>;
  return null;
}
