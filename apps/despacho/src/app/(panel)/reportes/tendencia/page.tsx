import Link from 'next/link';
import { cargarReporte, conFronteraRegistrada } from '@/lib/reportesServidor';
import { cargarCumplimiento } from '@/lib/cumplimientoServidor';
import { cargarMetas } from '@/lib/metasServidor';
import { formatoHoras, formatoPct, formatoTn, hoyBolivia } from '@/lib/reportes';
import { MES_VALIDO, mesVecino, periodoMes, tendenciaMensual, ultimosMeses } from '@/lib/tendencia';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import { GraficoLinea } from '@/componentes/GraficosReporte';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

/** Reportes R5: evolución de los últimos 12 meses. */
export default async function PaginaTendencia({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const p = await searchParams;
  const hoy = hoyBolivia();
  const mesHoy = hoy.slice(0, 7);
  const hasta = typeof p.hasta === 'string' && MES_VALIDO.test(p.hasta) && p.hasta <= mesHoy ? p.hasta : mesHoy;
  const meses = ultimosMeses(hasta, 12);
  const desde = `${meses[0]}-01`;
  const fin = periodoMes(hasta, hoy).hasta;

  const supabase = await crearClienteServidor();
  const [rep, cum, { metas }, { data: permisos }] = await Promise.all([
    cargarReporte({ desde, hasta: fin }),
    cargarCumplimiento({ desde, hasta: fin, vista: 'envios' }),
    cargarMetas(),
    consultarPermisos(supabase),
  ]);
  const filas = await conFronteraRegistrada(rep.filas);
  const serie = tendenciaMensual(filas, cum.datos?.envios ?? [], meses);
  const error = rep.error ?? cum.error;
  const pocos = (n: number) => (n > 0 && n < MINIMO_REPRESENTATIVO ? ' · pocos datos' : '');

  return (
    <>
      <NavReportes activa="tendencia" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos} />
      <section className="tarjeta">
        <div className="titulo-reporte">
          <div>
            <h1 style={{ margin: 0 }}>Tendencia de 12 meses</h1>
            <p className="ayuda" style={{ margin: '4px 0 0' }}>
              De {serie[0]!.nombre} a {serie[serie.length - 1]!.nombre}{hasta === mesHoy ? ' (el mes en curso llega hasta hoy)' : ''}.
              Cada punto es un mes; un mes sin datos corta la línea.
            </p>
          </div>
          <div className="acciones-reporte no-imprimir">
            <Link className="boton secundario" href={`/reportes/tendencia?hasta=${mesVecino(hasta, -12)}`}>← 12 meses antes</Link>
            {hasta < mesHoy && <Link className="boton secundario" href="/reportes/tendencia">Hasta hoy</Link>}
            <BotonImprimir />
          </div>
        </div>
        {error && <p className="mensaje-error">Algunas cifras no se pudieron calcular: {error}</p>}
      </section>

      <section className="tarjeta rejilla-graficos">
        <GraficoLinea titulo="OTIF (a tiempo y completo)" porcentaje meta={metas.otif_pct / 100} formato={(v) => formatoPct(v)}
          datos={serie.map((s) => ({ etiqueta: s.corto, valor: s.pctOtif, detalle: `${s.otif} de ${s.conOtif} envíos${pocos(s.conOtif)}` }))} />
        <GraficoLinea titulo="Puntualidad de las entregas" porcentaje meta={metas.puntualidad_pct / 100} formato={(v) => formatoPct(v)}
          datos={serie.map((s) => ({ etiqueta: s.corto, valor: s.puntualidad, detalle: `${s.aTiempo} de ${s.conCompromiso} entregas${pocos(s.conCompromiso)}` }))} />
        <GraficoLinea titulo="Toneladas entregadas" formato={(v) => `${formatoTn(v)} TN`}
          datos={serie.map((s) => ({ etiqueta: s.corto, valor: s.entregas ? s.toneladas : null, detalle: `${s.entregas} entregas` }))} />
        <GraficoLinea titulo="Tiempo de viaje (mediana)" formato={(v) => formatoHoras(v)}
          datos={serie.map((s) => ({ etiqueta: s.corto, valor: s.viajeMediana, detalle: `${s.entregas} entregas` }))} />
        <GraficoLinea titulo="Espera en frontera (mediana)" formato={(v) => formatoHoras(v)}
          datos={serie.map((s) => ({ etiqueta: s.corto, valor: s.fronteraMediana, detalle: `${s.conFrontera} cruces` }))} />
      </section>

      <section className="tarjeta">
        <h2 style={{ marginTop: 0 }}>Tabla por mes</h2>
        <div className="tabla-desplazable"><table className="tabla-tarjetas">
          <thead><tr><th>Mes</th><th className="numero">Entregas</th><th className="numero">Toneladas</th><th className="numero">OTIF</th><th className="numero">Puntualidad</th><th className="numero">Viaje (mediana)</th><th className="numero">Frontera (mediana)</th><th></th></tr></thead>
          <tbody>{[...serie].reverse().map((s) => (
            <tr key={s.mes}>
              <td>{s.nombre}</td>
              <td data-etiqueta="Entregas" className="numero">{s.entregas}</td>
              <td data-etiqueta="Toneladas" className="numero">{formatoTn(s.toneladas)}</td>
              <td data-etiqueta="OTIF" className="numero">{formatoPct(s.pctOtif)}{s.conOtif ? <span className="ayuda-campo" style={{ display: 'block' }}>{s.otif} de {s.conOtif}</span> : null}</td>
              <td data-etiqueta="Puntualidad" className="numero">{formatoPct(s.puntualidad)}{s.conCompromiso ? <span className="ayuda-campo" style={{ display: 'block' }}>{s.aTiempo} de {s.conCompromiso}</span> : null}</td>
              <td data-etiqueta="Viaje" className="numero">{formatoHoras(s.viajeMediana)}</td>
              <td data-etiqueta="Frontera" className="numero">{formatoHoras(s.fronteraMediana)}</td>
              <td className="acciones no-imprimir"><Link href={`/reportes/mes?mes=${s.mes}`}>Reporte del mes</Link></td>
            </tr>
          ))}</tbody>
        </table></div>
        <p className="ayuda" style={{ marginBottom: 0 }}>
          OTIF se cuenta por el mes de la fecha comprometida del envío; las demás cifras, por el mes de entrega. Con menos de {MINIMO_REPRESENTATIVO} envíos
          en un mes, el porcentaje puede cambiar mucho con cada viaje.
        </p>
      </section>
    </>
  );
}
