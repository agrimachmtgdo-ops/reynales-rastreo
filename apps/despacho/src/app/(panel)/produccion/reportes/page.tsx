import AvisoLectura from '@/componentes/AvisoLectura';
import AvisoSaldoProvisional from '@/componentes/AvisoSaldoProvisional';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import type { ResumenLinea } from '@/lib/resumenProduccion';
import { leerPestana, type ParadaProduccion, type PestanaReporte, type TurnoProduccion } from '@/lib/reportesProduccion';
import { PestanaParadas, PestanaProduccion, PestanaRendimiento } from './Pestanas';
import { PestanaConciliacion, PestanaSilos, type LineaSilos } from './PestanasP4';
import { cargarMetasProduccion } from '@/lib/metasProduccionServidor';
import { cuadres as calcularCuadres, filasConciliacion, type LoteEnSilos, type MotivoTurno } from '@/lib/conciliacionProduccion';
import type { SiloProducto } from '@/lib/estimado';
import { leerAgrupar, lunes, type Agrupar, type ManoObra } from '@/lib/manoObra';
import { PestanaManoObra, type AcuerdosSemana } from './PestanaManoObra';

export const dynamic = 'force-dynamic';

const PESTANAS: { id: PestanaReporte; texto: string }[] = [
  { id: 'produccion', texto: 'Producción' }, { id: 'paradas', texto: 'Disponibilidad y paradas' }, { id: 'rendimiento', texto: 'Rendimiento y mermas' },
  { id: 'silos', texto: 'Silos y factor' }, { id: 'conciliacion', texto: 'Conciliación' }, { id: 'manoobra', texto: 'Mano de obra' },
];
const PROXIMAS = ['Energía · al cargar potencias'];

const FECHA = /^\d{4}-\d{2}-\d{2}$/;
const DIA = 86_400_000;
const restar = (f: string, d: number) => new Date(Date.parse(`${f}T00:00:00Z`) - d * DIA).toISOString().slice(0, 10);

type Params = { pestana?: string; desde?: string; hasta?: string; linea?: string; ver?: string };

/** Producción → Reportes (plan v2 P3; diseños Subframe «Producción v2 - Reportes …», aprobados 13-dic-2026). */
export default async function PaginaReportes({ searchParams }: { searchParams: Promise<Params> }) {
  const sp = await searchParams;
  const pestana = leerPestana(sp.pestana);
  const hoy = hoyBolivia();
  const hasta = sp.hasta && FECHA.test(sp.hasta) ? sp.hasta : hoy;
  const desde = sp.desde && FECHA.test(sp.desde) && sp.desde <= hasta ? sp.desde : restar(hasta, 6);
  const lineaPedida = sp.linea && /^[0-9a-f-]{36}$/.test(sp.linea) ? sp.linea : null;
  const ver: Agrupar = leerAgrupar(sp.ver);

  const supabase = await crearClienteServidor();
  // Mano de obra se lee siempre por una línea (los indicadores no se suman entre líneas): sin línea elegida, la primera.
  const { data: lineasCat } = await supabase.from('lineas_planta').select('id, nombre, registro_produccion').eq('activo', true).order('orden');
  const linea = lineaPedida ?? (pestana === 'manoobra' ? (lineasCat ?? [])[0]?.id ?? null : null);
  const args = { p_desde: desde, p_hasta: hasta, p_linea: linea };
  const [{ data: permisos }, turnosR, paradasR, resumenR] = await Promise.all([
    consultarPermisos(supabase),
    pestana === 'manoobra' ? Promise.resolve({ data: [], error: null }) : supabase.rpc('turnos_produccion', args),
    pestana === 'paradas' ? supabase.rpc('paradas_produccion', args) : Promise.resolve({ data: null, error: null }),
    pestana === 'rendimiento' || pestana === 'silos' || pestana === 'conciliacion' ? supabase.rpc('resumen_produccion', args) : Promise.resolve({ data: null, error: null }),
  ]);
  if (!permisos.veBalance) redirect('/produccion/turnos');

  const error = turnosR.error ?? paradasR.error ?? resumenR.error;
  const turnos = (turnosR.data ?? []) as TurnoProduccion[];
  const paradas = (paradasR.data ?? []) as ParadaProduccion[];
  const resumenTodo = (resumenR.data ?? []) as ResumenLinea[];
  const resumen = resumenTodo.filter((r) => r.turnos > 0);

  // P4 · Silos y factor, y Conciliación.
  let silosHarina: LineaSilos[] = [];
  let p4Error: string | null = null;
  let metasPorLinea = {};
  let motivos: MotivoTurno[] = [];
  if (pestana === 'silos' || pestana === 'conciliacion') {
    const estimadas = resumenTodo.filter((r) => r.estimado && r.harina);
    const [metas, ...extra] = await Promise.all([
      cargarMetasProduccion(supabase),
      ...estimadas.flatMap((r) => [supabase.rpc('silos_producto_linea', { p_linea: r.linea_id }), supabase.rpc('lotes_en_silos', { p_linea: r.linea_id })]),
      supabase.rpc('conciliacion_turnos', { p_desde: desde, p_hasta: hasta }),
    ]);
    metasPorLinea = metas.porLinea;
    const conc = extra.pop()!;
    if (conc.error && pestana === 'conciliacion') p4Error = conc.error.code === 'PGRST202' ? 'esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(conc.error);
    motivos = (conc.data ?? []) as MotivoTurno[];
    silosHarina = estimadas.map((r, i) => {
      const lotesR = extra[i * 2 + 1]!;
      if (lotesR.error && !p4Error) p4Error = lotesR.error.code === 'PGRST202' ? 'esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(lotesR.error);
      return { r, silos: (extra[i * 2]!.data ?? []) as SiloProducto[], lotes: (lotesR.data ?? []) as LoteEnSilos[] };
    });
  }
  // J4 · Mano de obra: período actual, el anterior de igual largo, metas y acuerdos de la semana.
  let manoObra: ManoObra | null = null;
  let manoAnterior: ManoObra | null = null;
  let metaHhT: number | null = null;
  let acuerdos: AcuerdosSemana | null = null;
  let j4Error: string | null = null;
  if (pestana === 'manoobra' && linea) {
    const dias = Math.round((Date.parse(`${hasta}T00:00:00Z`) - Date.parse(`${desde}T00:00:00Z`)) / DIA) + 1;
    const [actualR, anteriorR, metas, acuerdosR] = await Promise.all([
      supabase.rpc('mano_obra_turnos', args),
      supabase.rpc('mano_obra_turnos', { p_desde: restar(desde, dias), p_hasta: restar(desde, 1), p_linea: linea }),
      cargarMetasProduccion(supabase),
      supabase.rpc('acuerdos_semana', { p_linea: linea, p_semana: lunes(hasta) }),
    ]);
    if (actualR.error) j4Error = actualR.error.code === 'PGRST202' ? 'esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(actualR.error);
    manoObra = (actualR.data ?? { ve_costo: false, turnos: [] }) as ManoObra;
    manoAnterior = anteriorR.error ? null : (anteriorR.data as ManoObra);
    metaHhT = metas.porLinea[linea]?.hhT ?? null;
    acuerdos = acuerdosR.error ? null : (acuerdosR.data as AcuerdosSemana);
  }

  const filasConc = pestana === 'conciliacion' ? filasConciliacion(turnos, motivos, resumenTodo.flatMap((r) => r.harina?.cortes ?? [])) : [];
  const silosKg = resumenTodo.reduce((s, r) => s + (r.harina?.silos ?? []).reduce((a, x) => a + Number(x.kg), 0), 0);

  const consulta = (extra: Record<string, string>) => {
    const q = new URLSearchParams({ ...(desde !== restar(hoy, 6) || hasta !== hoy ? { desde, hasta } : {}), ...(lineaPedida ? { linea: lineaPedida } : {}), ...extra });
    const s = q.toString();
    return s ? `?${s}` : '';
  };
  const nombreLinea = (lineasCat ?? []).find((l) => l.id === linea)?.nombre ?? 'Todas las líneas';

  return (
    <>
    <AvisoLectura /><AvisoSaldoProvisional />
    <section className="rp-pagina tb-pagina rpp-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/produccion/tablero">Producción</Link> › <span>Reportes</span></p>
          <h1>Reportes de producción</h1>
          <p className="rp-bajada">{desde.split('-').reverse().join('/')} al {hasta.split('-').reverse().join('/')} · {nombreLinea} · Gris = provisional (turno sin aprobar)</p>
        </div>
        <div className="rp-acciones rpp-no-imprimir">
          <a className="boton secundario" href={`/produccion/reportes/exportar${consulta(pestana === 'manoobra' ? { pestana, ...(linea ? { linea } : {}), ver } : { pestana })}`}>Excel</a>
          <BotonImprimir texto="Imprimir" />
        </div>
      </div>

      <div className="tarjeta rpp-barra rpp-no-imprimir">
        <nav className="t4-pestanas" aria-label="Reporte">
          {PESTANAS.map((p) => (
            <Link key={p.id} href={`/produccion/reportes${consulta(p.id === 'produccion' ? {} : { pestana: p.id })}`} aria-current={p.id === pestana ? 'page' : undefined}>{p.texto}</Link>
          ))}
          {PROXIMAS.map((t) => <span key={t} className="rpp-proxima" title="Se activa cuando las extrusoras tengan su potencia (kW) en Catálogos → Equipos">{t}</span>)}
        </nav>
        <form className="rpp-filtros" method="get">
          {pestana !== 'produccion' && <input type="hidden" name="pestana" value={pestana} />}
          {pestana === 'manoobra' && ver !== 'equipo' && <input type="hidden" name="ver" value={ver} />}
          <label>Desde <input type="date" name="desde" defaultValue={desde} max={hoy} /></label>
          <label>Hasta <input type="date" name="hasta" defaultValue={hasta} max={hoy} /></label>
          <label>Línea
            <select name="linea" defaultValue={linea ?? ''}>
              {pestana !== 'manoobra' && <option value="">Todas</option>}
              {(lineasCat ?? []).map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
            </select>
          </label>
          <button className="boton secundario" type="submit">Ver</button>
        </form>
      </div>

      {error ? (
        <div className="mensaje-error">No se pudo leer el reporte: {detalleError(error)}</div>
      ) : pestana === 'manoobra' ? (
        j4Error ? <div className="mensaje-error">No se pudo leer la pestaña: {j4Error}.</div>
          : !linea || !manoObra ? <p className="vacio-catalogo">No hay líneas de planta activas.</p>
          : <PestanaManoObra datos={manoObra} anterior={manoAnterior} meta={metaHhT} ver={ver} lineaId={linea} lineaNombre={nombreLinea}
              acuerdos={acuerdos} hasta={hasta} enlaceVer={(v) => `/produccion/reportes${consulta({ pestana, linea, ...(v === 'equipo' ? {} : { ver: v }) })}`} />
      ) : pestana === 'paradas' ? (
        <PestanaParadas paradas={paradas} turnos={turnos} />
      ) : p4Error ? (
        <div className="mensaje-error">No se pudo leer la pestaña: {p4Error}.</div>
      ) : pestana === 'silos' ? (
        <PestanaSilos harina={silosHarina} pesadas={resumen.filter((r) => !r.estimado)} turnos={turnos} porLinea={metasPorLinea} desde={desde} hasta={hasta} />
      ) : pestana === 'conciliacion' ? (
        <PestanaConciliacion cuadres={calcularCuadres(resumenTodo, turnos, filasConc, silosKg)} filas={filasConc} puede={!!permisos.veBalance} />
      ) : pestana === 'rendimiento' ? (
        <PestanaRendimiento resumen={resumen} turnos={turnos} />
      ) : (
        <PestanaProduccion turnos={turnos} />
      )}
    </section>
    </>
  );
}
