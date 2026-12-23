import AvisoLectura from '@/componentes/AvisoLectura';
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
import NavReportes, { ICONOS_REPORTES } from '@/componentes/NavReportes';
import SelectorMes from '@/componentes/SelectorMes';
import { nombreMes } from '@/lib/tendencia';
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
type Cambio = { texto: string; dir: 'sube' | 'baja' | 'igual'; bueno?: boolean };

const flecha = (dir: Cambio['dir']) => dir === 'sube' ? <path d="M12 19V5M5 12l7-7 7 7" /> : dir === 'baja' ? <path d="M12 5v14M5 12l7 7 7-7" /> : null;

/** Indicador clave: valor del mes, cambio, barra hacia la meta, sobre cuántos se calcula y el mes anterior. */
function Clave({ id, valor, unidad, proporcion, base, unidadBase, meta, anterior, estado, cambio, nota }: {
  id: string; valor: string; unidad?: string; proporcion?: number | null; base: number; unidadBase: string; meta?: string;
  anterior?: string | null; estado: Estado; cambio?: Cambio | null; nota?: string;
}) {
  const ind = indicador(id)!;
  return (
    <article className={`clave clave-${estado}`}>
      <div className="clave-cabeza">
        <h3>{ind.nombre}</h3>
        <Definicion texto={ind.definicion} />
      </div>
      <p className="clave-valor">
        <span>{valor}</span>{unidad && <small>{unidad}</small>}
        {cambio && (
          <span className={`clave-cambio ${cambio.dir}${cambio.bueno === undefined ? '' : cambio.bueno ? ' bueno' : ' malo'}`}>
            {flecha(cambio.dir) && <svg viewBox="0 0 24 24" width="12" height="12" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{flecha(cambio.dir)}</svg>}
            {cambio.texto}
          </span>
        )}
      </p>
      {estado !== 'informativo' && (
        <div className="clave-meta-fila">
          <div className="clave-barra" aria-hidden="true"><span style={{ width: `${Math.max(0, Math.min(100, (proporcion ?? 0) * 100))}%` }} /></div>
          <p className="clave-estado">
            {estado === 'cumple' && <strong className="clave-ok">Cumple la meta</strong>}
            {estado === 'bajo' && <strong className="clave-bajo">Bajo la meta</strong>}
            {estado === 'sin-datos' && <strong>Sin datos</strong>}
            {meta && <span className="clave-meta">Meta {meta}</span>}
          </p>
        </div>
      )}
      <p className="clave-detalle">
        {base > 0 || estado === 'informativo' ? `Sobre ${base} ${unidadBase}` : `Sin ${unidadBase} en el mes`}{anterior ? ` · ${anterior}` : ''}
        {nota && <><br />{nota}</>}
      </p>
      {base > 0 && base < MINIMO_REPRESENTATIVO && (
        <p className="clave-aviso">Pocos datos todavía: la cifra puede cambiar mucho con cada envío.</p>
      )}
    </article>
  );
}

const estadoDe = (valor: number | null, meta: number): Estado => (valor === null ? 'sin-datos' : valor >= meta ? 'cumple' : 'bajo');

/** Diferencia en puntos porcentuales entre dos proporciones (0 a 1). */
function cambioPts(actual: number | null | undefined, anterior: number | null | undefined): Cambio | null {
  if (actual === null || actual === undefined || anterior === null || anterior === undefined) return null;
  const d = Math.round((actual - anterior) * 100);
  if (d === 0) return { texto: 'igual', dir: 'igual' };
  return { texto: `${Math.abs(d)} pts`, dir: d > 0 ? 'sube' : 'baja', bueno: d > 0 };
}

const mayuscula = (t: string) => t.charAt(0).toUpperCase() + t.slice(1);

/** Centro de reportes: los 4 indicadores clave del mes y el acceso a cada sección. */
/** Mismo día del mes (o el último, si el mes anterior es más corto) para comparar un mes en curso. */
function mismoDia(desde: string, finMes: string, hoy: string): string {
  const dia = Math.min(Number(hoy.slice(8)), Number(finMes.slice(8)));
  return `${desde.slice(0, 8)}${String(dia).padStart(2, '0')}`;
}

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
  // R2a (QA-R14): el mes en curso se compara con los mismos días del mes anterior, no con el mes entero.
  const previoCompleto = periodoMes(mesVecino(mes, -1), hoy);
  const previo = actual.enCurso ? { ...previoCompleto, hasta: mismoDia(previoCompleto.desde, previoCompleto.hasta, hoy) } : previoCompleto;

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
  const expedientes = r.entregas ? r.docsCompletos / r.entregas : null;
  const expedientesAnt = ra.entregas ? ra.docsCompletos / ra.entregas : null;
  const pct = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`;
  const cambioTn = variacion(r.toneladas, ra.toneladas);
  const error = rep.error ?? cum.error;

  const rango = `desde=${actual.desde}&hasta=${actual.hasta}`;
  const grupos: { id: 'clientes' | 'operacion' | 'planta' | 'costos' | 'gerencia'; titulo: string; enlaces: { href: string; titulo: string; texto: string }[] }[] = [
    { id: 'clientes', titulo: 'Clientes', enlaces: [
      { href: '/reportes/cartera', titulo: 'Cartera de pedidos', texto: 'Saldo por cliente, atrasos y próximas cargas' },
      { href: `/cumplimiento?${rango}`, titulo: 'Cumplimiento', texto: 'OTIF por envío, cliente y semana, con sus causas' },
      { href: `/reportes/documentos?${rango}`, titulo: 'Documentos', texto: 'Expedientes completos y pendientes' },
    ] },
    { id: 'operacion', titulo: 'Operación', enlaces: [
      { href: `/reportes/operacion?${rango}`, titulo: 'Entregas', texto: 'Entregas, tramos, frontera e incidencias' },
      ...(esComercial ? [] : [
        { href: `/reportes/transportistas?${rango}`, titulo: 'Transportistas', texto: 'Puntaje, riesgo y acción sugerida' },
        { href: `/reportes/calidad?${rango}`, titulo: 'Almacén', texto: 'Metas, turnos, alertas, inspecciones y faltantes en fábrica' },
        { href: `/reportes/tiempos?${rango}`, titulo: 'Tiempos y esperas', texto: 'Esperas en fábrica, frontera y destino' },
      ]),
    ] },
    ...(permisos.veReportesPlanta ? [{ id: 'planta' as const, titulo: 'Planta', enlaces: [
      { href: '/reportes/recepciones', titulo: 'Recepciones', texto: 'Soya y aditivos recibidos: neto, líquido, grado y rechazos' },
      { href: '/reportes/recepciones/proveedores', titulo: 'Proveedores', texto: 'Ranking por peso líquido y resumen imprimible por proveedor' },
      { href: '/reportes/recepciones/calidad', titulo: 'Calidad y castigos', texto: 'Kilos descontados por rubro, humedad, condiciones y rechazos' },
      { href: '/reportes/recepciones/tiempos', titulo: 'Tiempos y control', texto: 'Tiempo en planta, alertas de tara, anulaciones y cuarentena' },
    ] }] : []),
    ...(permisos.veCostos ? [{ id: 'costos' as const, titulo: 'Costos', enlaces: [
      { href: `/reportes/costos?${rango}`, titulo: 'Costo del flete', texto: 'Total y por tonelada, ruta y transportista' },
      { href: '/reportes/viajes', titulo: 'Viajes y costos', texto: 'Cada viaje con su costo, para revisar facturas' },
    ] }] : []),
    ...(permisos.vePendientes ? [{ id: 'gerencia' as const, titulo: 'Gerencia', enlaces: [
      { href: '/reportes/alarmas', titulo: 'Tiempo de respuesta', texto: 'Cuánto tarda cada área en resolver sus alarmas' },
    ] }] : []),
  ];
  const corto = (m: string) => nombreMes(m, true).split(' ')[0];
  const ant = corto(mesVecino(mes, -1));
  const siguiente = mes < mesHoy ? mesVecino(mes, 1) : null;

  return (
    <>
      <AvisoLectura />
      <NavReportes activa="resumen" esComercial={esComercial} veCostos={permisos.veCostos} vePlanta={permisos.veReportesPlanta} vePendientes={permisos.vePendientes}
        titulo="Resumen del mes"
        descripcion={<>Indicadores clave de {actual.nombre}{actual.enCurso ? ' (hasta hoy)' : ''}, comparados con {previo.nombre}.</>}
        acciones={<>
          <SelectorMes nombre={mayuscula(actual.nombre)} anterior={mesVecino(mes, -1)} siguiente={siguiente} href={(m) => `/reportes?mes=${m}`}
            textoAnterior={previo.nombre} textoSiguiente={siguiente ? periodoMes(siguiente, hoy).nombre : undefined} />
          <Link className="boton" href={`/reportes/mes?mes=${mes}`}>
            <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M6 9V2h12v7M6 18H4a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-2" /><rect x="6" y="14" width="12" height="8" /></svg>
            Reporte del mes
          </Link>
        </>} />

      {error && <p className="mensaje-error tarjeta">Algunas cifras no se pudieron calcular: {error}</p>}

      <div className="encabezado-bloque">
        <div>
          <p className="antetitulo-reportes">Indicadores clave</p>
          <h2>¿Cumplimos con el cliente este mes?</h2>
        </div>
        <p className="ayuda">Toque «?» para ver qué mide cada cifra</p>
      </div>
      <div className="claves">
        <Clave id="otif" valor={formatoPct(c?.pctOtif)} proporcion={c?.pctOtif} base={c?.conOtif ?? 0} unidadBase="envíos con resultado"
          meta={pct(metas.otif_pct)} estado={estadoDe(c?.pctOtif ?? null, metas.otif_pct / 100)}
          cambio={cambioPts(c?.pctOtif, ca?.pctOtif)} anterior={ca && ca.pctOtif !== null ? `${ant}: ${formatoPct(ca.pctOtif)}` : null} />
        <Clave id="expedientes" valor={formatoPct(expedientes)} proporcion={expedientes} base={r.entregas} unidadBase="misiones entregadas"
          meta={pct(metas.expedientes_pct)} estado={estadoDe(expedientes, metas.expedientes_pct / 100)}
          cambio={cambioPts(expedientes, expedientesAnt)} anterior={expedientesAnt !== null ? `${ant}: ${formatoPct(expedientesAnt)}` : null} />
        <Clave id="toneladas" valor={formatoTn(r.toneladas)} unidad="TN" base={r.entregas} unidadBase="misiones entregadas"
          estado={r.entregas ? 'informativo' : 'sin-datos'}
          cambio={cambioTn ? { texto: `${cambioTn.replace(/^[+−±]/, '')} frente a ${ant}`, dir: cambioTn.startsWith('+') ? 'sube' : cambioTn.startsWith('−') ? 'baja' : 'igual' } : null}
          anterior={ra.entregas ? `${ant}: ${formatoTn(ra.toneladas)} TN` : null}
          nota={actual.enCurso ? `El mes en curso aún no termina: se compara con el 1 al ${Number(previo.hasta.slice(8))} de ${previo.nombre}.` : undefined} />
      </div>
      {r.fueraPrograma > 0 && (
        <p className="ayuda">
          Además hubo {r.fueraPrograma} {r.fueraPrograma === 1 ? 'misión entregada fuera del Programa' : 'misiones entregadas fuera del Programa'}: suman en toneladas, pero no en el OTIF.{' '}
          <Link href={`/reportes/operacion?desde=${actual.desde}&hasta=${actual.hasta}&programa=fuera`}>Ver cuáles</Link>
        </p>
      )}
      <p className="ayuda no-imprimir">
        Las metas las fija el administrador en <Link href="/reportes/indicadores">Indicadores y metas</Link>.
      </p>

      <div className="encabezado-bloque no-imprimir">
        <div>
          <p className="antetitulo-reportes">Ir a un reporte</p>
          <h2>Secciones</h2>
        </div>
      </div>
      <div className="grupos-secciones no-imprimir">
        {grupos.map((g) => (
          <nav key={g.id} className={`grupo-secciones grupo-${g.id}`} aria-label={g.titulo}>
            <h3><span className="grupo-secciones-icono">{ICONOS_REPORTES[g.id]}</span>{g.titulo}</h3>
            {g.enlaces.map((e) => (
              <Link key={e.titulo} href={e.href}>
                <span><strong>{e.titulo}</strong><small>{e.texto}</small></span>
                <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="m9 18 6-6-6-6" /></svg>
              </Link>
            ))}
          </nav>
        ))}
      </div>
    </>
  );
}
