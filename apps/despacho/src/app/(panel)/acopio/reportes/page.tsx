import Link from 'next/link';
import { hoyBolivia } from '@/lib/reportes';
import { kgTexto } from '@/lib/acopio';
import { kg2Texto, textoEstado } from '@/lib/acopioCalidad';
import { montoTexto } from '@/lib/acopioLiquidacion';
import { centavosTexto } from '@/lib/acopioPagos';
import { permisosAcopio, reportesPermitidos } from '@/lib/acopioPermisos';
import {
  AGRUPACIONES, antiguedadSaldos, consultaFiltros, leerFiltrosAcopio, microlotesPorEstado, PERIODOS_REPORTE, REPORTES, totalesLiquidaciones,
  totalesRecepcion, type Agrupacion, type FiltrosAcopio,
} from '@/lib/acopioReportes';
import { hojasReporte, textoFiltrosAcopio, type DatosReporte } from '@/lib/acopioReportesHojas';
import { leerDatosReporte, leerOpcionesReportes, type OpcionesReportes } from '@/lib/acopioReportesServidor';
import type { Celda, Hoja } from '@/lib/xlsx';
import { CabeceraAcopio, contextoAcopio, SinAcopio } from '../comun';

export const dynamic = 'force-dynamic';

const MAX_FILAS_PANTALLA = 300;

/**
 * Fase 1 · E · Reportes del acopio de maní (solo lectura): acopio por período, calidad promedio, microlotes y aflatoxina,
 * liquidaciones, saldos a pagar con antigüedad y pagos. Cada perfil ve solo sus reportes (tesorería: saldos y pagos;
 * almacén: recepción, calidad y microlotes, sin precios). Las mismas tablas salen en Excel y el detalle en CSV.
 */
export default async function PaginaReportesAcopio({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const { supabase, permisos, activo } = await contextoAcopio();
  const pa = permisosAcopio(permisos);
  const permitidos = reportesPermitidos(pa);
  if (!activo || permitidos.length === 0) return <SinAcopio activo={activo} ve={permitidos.length > 0} />;
  const hoy = hoyBolivia();
  const f = leerFiltrosAcopio(sp, hoy, permitidos);
  const [{ datos, error, sinMigracion }, { opciones }] = await Promise.all([leerDatosReporte(supabase, f), leerOpcionesReportes(supabase)]);
  const consulta = consultaFiltros(f);
  const cabecera = (
    <CabeceraAcopio titulo="Reportes del acopio" seccion="reportes" permisos={permisos} bajada={REPORTES[f.reporte].bajada}
      acciones={datos ? (
        <>
          <a className="boton secundario" href={`/acopio/reportes/exportar?${consulta}&formato=xlsx`}>Excel</a>
          <a className="boton secundario" href={`/acopio/reportes/exportar?${consulta}&formato=csv`}>CSV</a>
        </>
      ) : undefined} />
  );
  if (sinMigracion) {
    return <section className="rp-pagina">{cabecera}<div className="mensaje-error" role="alert">Los reportes del acopio no están disponibles en esta base. Avise al administrador del sistema.</div></section>;
  }
  const nombres = {
    productor: opciones.productores.find((p) => p.id === f.productor)?.nombre ?? null,
    calibre: opciones.calibres.find((c) => c.id === f.calibre)?.codigo ?? null,
  };
  const { hojas, csv } = datos ? hojasReporte(datos, f, { empresa: '', filtros: '', emitido: '' }) : { hojas: [], csv: null };

  return (
    <section className="rp-pagina">
      {cabecera}
      <nav className="rp-segmentos" aria-label="Reportes">
        {permitidos.map((r) => (
          <Link key={r} href={`/acopio/reportes?${consultaFiltros(f, { reporte: r })}`} className={r === f.reporte ? 'activo' : undefined}
            aria-current={r === f.reporte ? 'page' : undefined}>{REPORTES[r].titulo}</Link>
        ))}
      </nav>
      <Filtros f={f} opciones={opciones} hoy={hoy} />
      <p className="rp-ayuda">{textoFiltrosAcopio(f, nombres)}</p>
      {error && <div className="mensaje-error" role="alert">No se pudo leer el reporte: {error.message ?? 'vuelva a intentarlo'}.</div>}
      {datos && <Cifras d={datos} />}
      {hojas.filter((h) => h !== csv).map((h) => <TablaHoja key={h.nombre} hoja={h} />)}
      {csv && <TablaHoja hoja={csv} max={MAX_FILAS_PANTALLA} />}
    </section>
  );
}

function Filtros({ f, opciones, hoy }: { f: FiltrosAcopio; opciones: OpcionesReportes; hoy: string }) {
  const conFechas = f.reporte !== 'saldos';
  const conCalibre = f.reporte !== 'saldos' && f.reporte !== 'pagos';
  return (
    <form className="rp-filtros" action="/acopio/reportes">
      <input type="hidden" name="reporte" value={f.reporte} />
      {conFechas && (
        <div className="rp-filtros-derecha" aria-label="Período">
          {PERIODOS_REPORTE.map((p) => (
            <Link key={p.id} className="boton secundario boton-chico" href={`/acopio/reportes?${consultaFiltros(f, { desde: p.desde(hoy), hasta: hoy })}`}>{p.titulo}</Link>
          ))}
        </div>
      )}
      <div className="rp-filtros-derecha">
        {conFechas && <label>Desde <input type="date" name="desde" defaultValue={f.desde} max={hoy} /></label>}
        {conFechas && <label>Hasta <input type="date" name="hasta" defaultValue={f.hasta} max={hoy} /></label>}
        <label><span className="solo-lector">Productor</span>
          <select name="productor" defaultValue={f.productor ?? ''}>
            <option value="">Todos los productores</option>
            {opciones.productores.map((p) => <option key={p.id} value={p.id}>{p.nombre} ({p.codigo})</option>)}
          </select></label>
        <label><span className="solo-lector">Comunidad o zona</span>
          <select name="zona" defaultValue={f.zona ?? ''}>
            <option value="">Todas las zonas</option>
            {opciones.zonas.map((z) => <option key={z} value={z}>{z}</option>)}
          </select></label>
        {conCalibre && (
          <label><span className="solo-lector">Calibre</span>
            <select name="calibre" defaultValue={f.calibre ?? ''}>
              <option value="">Todos los calibres</option>
              {opciones.calibres.map((c) => <option key={c.id} value={c.id}>{c.codigo}</option>)}
            </select></label>
        )}
        {f.reporte === 'recepcion' && (
          <label><span className="solo-lector">Agrupar</span>
            <select name="agrupar" defaultValue={f.agrupar}>
              {(Object.entries(AGRUPACIONES) as [Agrupacion, string][]).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
            </select></label>
        )}
        <button className="boton secundario boton-chico">Ver</button>
      </div>
    </form>
  );
}

/** Las cifras de arriba de cada reporte. */
function Cifras({ d }: { d: DatosReporte }) {
  const cifras: { t: string; v: string; s?: string; c?: string }[] = [];
  if (d.reporte === 'recepcion') {
    const t = totalesRecepcion(d.filas);
    cifras.push({ t: 'Neto recibido', v: kgTexto(t.netoKg), s: `${t.boletas} ${t.boletas === 1 ? 'boleta' : 'boletas'} · ${t.sacos.toLocaleString('es-BO')} sacos`, c: 'verde' });
    cifras.push({ t: 'Productores', v: String(t.productores), s: t.anuladas ? `${t.anuladas} anuladas (no suman)` : undefined });
  } else if (d.reporte === 'calidad') {
    const partes = new Set(d.filas.map((x) => x.microlote_id ?? x.boleta_id));
    cifras.push({ t: 'Muestras que valen', v: String(partes.size), s: 'microlotes o boletas con análisis' });
  } else if (d.reporte === 'microlotes') {
    for (const e of microlotesPorEstado(d.filas)) {
      cifras.push({ t: textoEstado(e.estado), v: String(e.microlotes), s: kg2Texto(e.kg), c: e.estado === 'retenido' ? 'rojo' : e.estado === 'pendiente_laboratorio' ? 'ambar' : undefined });
    }
  } else if (d.reporte === 'liquidaciones') {
    for (const t of totalesLiquidaciones(d.filas).filter((x) => x.estado !== 'anulada')) {
      cifras.push({ t: t.estado === 'aprobada' ? 'Aprobado' : t.estado === 'en_revision' ? 'En revisión' : 'Borrador', v: montoTexto(t.importe, t.moneda),
        s: `${t.liquidaciones} ${t.liquidaciones === 1 ? 'liquidación' : 'liquidaciones'} · ${kg2Texto(t.kg)}`, c: t.estado === 'aprobada' ? 'verde' : undefined });
    }
  } else if (d.reporte === 'saldos') {
    for (const a of antiguedadSaldos(d.filas)) {
      cifras.push({ t: `Por pagar (${a.moneda})`, v: centavosTexto(a.porPagarCts, a.moneda), s: a.aFavorCts ? `A favor de la empresa ${centavosTexto(a.aFavorCts, a.moneda)}` : undefined });
      cifras.push({ t: `Vencido (${a.moneda})`, v: centavosTexto(a.vencidoCts, a.moneda), s: `${a.vencidas} vencidas · ${a.vencenSemana} vencen esta semana (${centavosTexto(a.venceSemanaCts, a.moneda)})`, c: a.vencidoCts ? 'rojo' : undefined });
    }
  } else if (d.reporte === 'pagos') {
    const vig = d.filas.filter((p) => !p.anulado);
    for (const m of [...new Set(vig.map((p) => p.moneda))].sort()) {
      const v = vig.filter((p) => p.moneda === m);
      cifras.push({ t: `Pagado (${m})`, v: centavosTexto(v.reduce((a, p) => a + p.monto_cts, 0), m), s: `${v.length} ${v.length === 1 ? 'comprobante' : 'comprobantes'}` });
    }
  }
  if (cifras.length === 0) return null;
  return (
    <div className="rp-cifras">
      {cifras.map((c) => <div key={c.t}><small>{c.t}</small><strong className={c.c}>{c.v}</strong>{c.s && <span>{c.s}</span>}</div>)}
    </div>
  );
}

const celdaTexto = (v: Celda) => (v == null || v === '' ? '' : typeof v === 'number' ? v.toLocaleString('es-BO', { maximumFractionDigits: 4 })
  : typeof v === 'boolean' ? (v ? 'Sí' : 'No') : v);

/** Una hoja del Excel como tabla (la pantalla muestra lo mismo que el libro). */
function TablaHoja({ hoja, max }: { hoja: Hoja; max?: number }) {
  const filas = max ? hoja.filas.slice(0, max) : hoja.filas;
  return (
    <div className="rp-columna">
      <h2>{hoja.nombre}</h2>
      <div className="tabla-desplazable">
        <table className="tabla-importar">
          <thead><tr>{hoja.encabezado.map((e) => <th key={e}>{e}</th>)}</tr></thead>
          <tbody>
            {filas.length === 0 && <tr><td colSpan={hoja.encabezado.length} className="vacio-catalogo">No hay datos con estos filtros.</td></tr>}
            {filas.map((f, i) => (
              <tr key={i}>{f.map((v, j) => <td key={j} className={typeof v === 'number' ? 'numero' : undefined}>{celdaTexto(v)}</td>)}</tr>
            ))}
          </tbody>
        </table>
      </div>
      {max && hoja.filas.length > max && <small className="rp-ayuda">Se muestran {max} de {hoja.filas.length} filas: el Excel y el CSV traen todas.</small>}
    </div>
  );
}
