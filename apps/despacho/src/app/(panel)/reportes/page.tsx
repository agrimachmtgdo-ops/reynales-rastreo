import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarReporte } from '@/lib/reportesServidor';
import { cargarCumplimiento } from '@/lib/cumplimientoServidor';
import { cargarMetas } from '@/lib/metasServidor';
import { formatoPct, formatoTn, hoyBolivia, resumir, variacion } from '@/lib/reportes';
import { resumirCumplimiento } from '@/lib/cumplimiento';
import { indicador } from '@/lib/indicadores';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import NavReportes from '@/componentes/NavReportes';
import Definicion from '@/componentes/Definicion';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

const MES = /^\d{4}-(0[1-9]|1[0-2])$/;
const ultimoDia = (a: number, m: number) => new Date(Date.UTC(a, m, 0)).getUTCDate();

/** Período de un mes (AAAA-MM). El mes en curso llega hasta hoy. */
function periodoMes(mes: string, hoy: string) {
  const [a, m] = mes.split('-').map(Number) as [number, number];
  const desde = `${mes}-01`;
  const fin = `${mes}-${String(ultimoDia(a, m)).padStart(2, '0')}`;
  const nombre = new Date(Date.UTC(a, m - 1, 1)).toLocaleDateString('es-BO', { month: 'long', year: 'numeric', timeZone: 'UTC' });
  return { desde, hasta: fin < hoy ? fin : hoy, nombre, enCurso: fin >= hoy };
}
const mesVecino = (mes: string, delta: number) => {
  const [a, m] = mes.split('-').map(Number) as [number, number];
  const d = new Date(Date.UTC(a, m - 1 + delta, 1));
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}`;
};

type Estado = 'cumple' | 'bajo' | 'sin-datos' | 'informativo';

/** Indicador clave: valor del mes, meta, sobre cuántos se calcula y el mes anterior. */
function Clave({ id, valor, base, unidadBase, meta, anterior, estado, nota }: {
  id: string; valor: string; base: number; unidadBase: string; meta?: string; anterior?: string | null; estado: Estado; nota?: string;
}) {
  const ind = indicador(id)!;
  return (
    <article className={`clave clave-${estado}`}>
      <div className="clave-cabeza">
        <h2>{ind.nombre}</h2>
        <Definicion texto={ind.definicion} />
      </div>
      <p className="clave-valor">{valor}</p>
      <p className="clave-estado">
        {estado === 'cumple' && <span className="etiqueta clave-ok">Cumple la meta</span>}
        {estado === 'bajo' && <span className="etiqueta clave-bajo">Bajo la meta</span>}
        {estado === 'sin-datos' && <span className="etiqueta">Sin datos</span>}
        {meta && <span className="clave-meta">Meta {meta}</span>}
      </p>
      <p className="clave-detalle">
        Sobre {base} {unidadBase}{anterior ? ` · mes anterior: ${anterior}` : ''}
        {nota && <><br />{nota}</>}
      </p>
      {base > 0 && base < MINIMO_REPRESENTATIVO && (
        <p className="clave-aviso">Pocos datos todavía: la cifra puede cambiar mucho con cada envío.</p>
      )}
    </article>
  );
}

const estadoDe = (valor: number | null, meta: number): Estado => (valor === null ? 'sin-datos' : valor >= meta ? 'cumple' : 'bajo');

/** Centro de reportes: los 4 indicadores clave del mes y el acceso a cada sección. */
export default async function PaginaCentroReportes({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const p = await searchParams;
  // Enlaces guardados del reporte anterior (con fechas): siguen funcionando en Operación.
  if (typeof p.desde === 'string' || typeof p.hasta === 'string') {
    const q = new URLSearchParams();
    for (const [k, v] of Object.entries(p)) if (typeof v === 'string') q.set(k, v);
    redirect(`/reportes/operacion?${q.toString()}`);
  }
  const hoy = hoyBolivia();
  const mesHoy = hoy.slice(0, 7);
  const mes = typeof p.mes === 'string' && MES.test(p.mes) && p.mes <= mesHoy ? p.mes : mesHoy;
  const actual = periodoMes(mes, hoy);
  const previo = periodoMes(mesVecino(mes, -1), hoy);

  const supabase = await crearClienteServidor();
  const [{ metas }, rep, repAnt, cum, cumAnt, { data: permisos }] = await Promise.all([
    cargarMetas(),
    cargarReporte({ desde: actual.desde, hasta: actual.hasta }),
    cargarReporte({ desde: previo.desde, hasta: previo.hasta }),
    cargarCumplimiento({ desde: actual.desde, hasta: actual.hasta, vista: 'envios' }),
    cargarCumplimiento({ desde: previo.desde, hasta: previo.hasta, vista: 'envios' }),
    consultarPermisos(supabase),
  ]);
  const esComercial = permisos.soloClientesPropios;

  const r = resumir(rep.filas);
  const ra = resumir(repAnt.filas);
  const c = cum.datos ? resumirCumplimiento(cum.datos.envios) : null;
  const ca = cumAnt.datos ? resumirCumplimiento(cumAnt.datos.envios) : null;
  const puntualidad = r.conCompromiso ? r.aTiempo / r.conCompromiso : null;
  const puntualidadAnt = ra.conCompromiso ? ra.aTiempo / ra.conCompromiso : null;
  const expedientes = r.entregas ? r.docsCompletos / r.entregas : null;
  const expedientesAnt = ra.entregas ? ra.docsCompletos / ra.entregas : null;
  const pct = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`;
  const cambioTn = variacion(r.toneladas, ra.toneladas);
  const error = rep.error ?? cum.error;

  const secciones = [
    { href: `/reportes/mes?mes=${mes}`, titulo: 'Reporte del mes', texto: 'El mes en una página lista para imprimir o guardar en PDF, con la comparación con el mes anterior y el Excel con una hoja por sección.' },
    { href: '/reportes/tendencia', titulo: 'Tendencia de 12 meses', texto: 'Cómo evolucionan el OTIF, la puntualidad, las toneladas, el tiempo de viaje y la espera en frontera.' },
    { href: '/reportes/cartera', titulo: 'Cartera de pedidos', texto: 'Cuánto falta despachar a cada cliente, pedidos atrasados o en riesgo y las cargas de las próximas 2 semanas.' },
    { href: `/reportes/operacion?desde=${actual.desde}&hasta=${actual.hasta}`, titulo: 'Operación', texto: 'Entregas, toneladas, tiempos por tramo, frontera, incidencias y detalle por misión.' },
    { href: `/cumplimiento?desde=${actual.desde}&hasta=${actual.hasta}`, titulo: 'Cumplimiento', texto: 'OTIF por envío del programa, por cliente y por semana, y las causas de cada falla.' },
    ...(esComercial ? [] : [{ href: `/reportes/transportistas?desde=${actual.desde}&hasta=${actual.hasta}`, titulo: 'Transportistas', texto: 'Puntaje de servicio por tramo, riesgo y acción sugerida, con la ficha de cada transportista para la reunión mensual.' }]),
    ...(esComercial ? [] : [
      { href: `/reportes/calidad?desde=${actual.desde}&hasta=${actual.hasta}`, titulo: 'Calidad de carga en fábrica', texto: 'Inspecciones y rechazos, salidas sin inspección, precinto o lotes, tiempos en fábrica y faltantes por lote.' },
      { href: `/reportes/tiempos?desde=${actual.desde}&hasta=${actual.hasta}`, titulo: 'Tiempos y esperas', texto: 'Espera en fábrica, carga, frontera, viaje y espera en destino, por transportista y por cliente.' },
    ]),
    ...(permisos.veCostos ? [{ href: `/reportes/costos?desde=${actual.desde}&hasta=${actual.hasta}`, titulo: 'Costo del flete', texto: 'Costo total y por tonelada, por ruta, transportista y cliente, la tendencia de 12 meses y los camiones sin tarifa.' },
      { href: '/reportes/viajes', titulo: 'Viajes y costos', texto: 'Todos los viajes de un día o un rango, por transportista, con su costo por viaje y por tonelada en Bs y $us. Sirve para revisar facturas.' }] : []),
    { href: `/reportes/documentos?desde=${actual.desde}&hasta=${actual.hasta}`, titulo: 'Documentos', texto: 'Expedientes completos al salir de fábrica, el documento que más falta y las entregadas con documentos pendientes.' },
    { href: '/reportes/indicadores', titulo: 'Indicadores y metas', texto: 'Qué significa cada cifra, cómo se calcula y cuál es su meta.' },
  ];
  const proximas: { titulo: string; texto: string }[] = [];

  return (
    <>
      <NavReportes activa="resumen" esComercial={esComercial} veCostos={permisos.veCostos} />
      <section className="tarjeta">
        <div className="titulo-reporte">
          <div>
            <h1 style={{ margin: 0 }}>Centro de reportes</h1>
            <p className="ayuda" style={{ margin: '4px 0 0' }}>
              Indicadores clave de <strong>{actual.nombre}</strong>{actual.enCurso ? ' (hasta hoy)' : ''}, comparados con {previo.nombre}.
            </p>
          </div>
          <nav className="acciones-reporte no-imprimir" aria-label="Cambiar de mes">
            <Link className="boton secundario" href={`/reportes?mes=${mesVecino(mes, -1)}`}>← {previo.nombre}</Link>
            {mes < mesHoy && <Link className="boton secundario" href={`/reportes?mes=${mesVecino(mes, 1)}`}>{periodoMes(mesVecino(mes, 1), hoy).nombre} →</Link>}
          </nav>
        </div>

        {error && <p className="mensaje-error">Algunas cifras no se pudieron calcular: {error}</p>}

        <div className="claves">
          <Clave id="otif" valor={formatoPct(c?.pctOtif)} base={c?.conOtif ?? 0} unidadBase="envíos con resultado"
            meta={pct(metas.otif_pct)} estado={estadoDe(c?.pctOtif ?? null, metas.otif_pct / 100)}
            anterior={ca && ca.pctOtif !== null ? formatoPct(ca.pctOtif) : null} />
          <Clave id="puntualidad" valor={formatoPct(puntualidad)} base={r.conCompromiso} unidadBase="entregas con fecha comprometida"
            meta={pct(metas.puntualidad_pct)} estado={estadoDe(puntualidad, metas.puntualidad_pct / 100)}
            anterior={puntualidadAnt !== null ? formatoPct(puntualidadAnt) : null} />
          <Clave id="expedientes" valor={formatoPct(expedientes)} base={r.entregas} unidadBase="misiones entregadas"
            meta={pct(metas.expedientes_pct)} estado={estadoDe(expedientes, metas.expedientes_pct / 100)}
            anterior={expedientesAnt !== null ? formatoPct(expedientesAnt) : null} />
          <Clave id="toneladas" valor={`${formatoTn(r.toneladas)} TN`} base={r.entregas} unidadBase="misiones entregadas"
            estado={r.entregas ? 'informativo' : 'sin-datos'} anterior={ra.entregas ? `${formatoTn(ra.toneladas)} TN` : null}
            nota={cambioTn ? `${cambioTn} frente al mes anterior${actual.enCurso ? ' (el mes en curso aún no termina)' : ''}` : undefined} />
        </div>
        <p className="ayuda" style={{ marginBottom: 0 }}>
          Toque «?» para ver qué mide cada cifra. Las metas las fija el administrador en <Link href="/reportes/indicadores">Indicadores y metas</Link>.
        </p>
      </section>

      <section className="tarjeta">
        <h2 style={{ marginTop: 0 }}>Secciones</h2>
        <div className="secciones-reporte">
          {secciones.map((s) => (
            <Link key={s.titulo} href={s.href} className="seccion-reporte">
              <strong>{s.titulo}</strong>
              <span>{s.texto}</span>
            </Link>
          ))}
          {proximas.map((s) => (
            <div key={s.titulo} className="seccion-reporte proxima" aria-disabled="true">
              <strong>{s.titulo} <span className="etiqueta">Próximamente</span></strong>
              <span>{s.texto}</span>
            </div>
          ))}
        </div>
      </section>
    </>
  );
}
