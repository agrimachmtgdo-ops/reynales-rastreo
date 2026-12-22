import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { cargarReporte } from '@/lib/reportesServidor';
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
  const filas = rep.filas;
  const serie = tendenciaMensual(filas, cum.datos?.envios ?? [], meses);
  const error = rep.error ?? cum.error;
  const pocos = (n: number) => (n > 0 && n < MINIMO_REPRESENTATIVO ? ' · pocos datos' : '');
  const ult = serie[serie.length - 1]!;
  const prev = serie.length > 1 ? serie[serie.length - 2]! : undefined;
  const destacadoPct = (v: number | null, meta: number) => ({
    valor: formatoPct(v), detalle: `${ult.nombre} · meta ${formatoPct(meta)}`, tono: v === null ? undefined : v >= meta ? 'cumple' as const : 'bajo' as const,
  });
  const puntBajo = ult.puntualidad !== null && ult.puntualidad < metas.puntualidad_pct / 100;
  const pts = (a: number | null, b: number | null | undefined) => {
    if (a === null || b === null || b === undefined) return null;
    const d = Math.round((a - b) * 100);
    return d === 0 ? null : `${d > 0 ? '+' : '−'}${Math.abs(d)} pts`;
  };
  const cambioPunt = pts(ult.puntualidad, prev?.puntualidad);
  const mejorPunt = serie.filter((s) => s.puntualidad !== null).sort((a, b) => b.puntualidad! - a.puntualidad!)[0];
  /** Cambio en horas frente al mes anterior: bajar es bueno. */
  const cambioHoras = (a: number | null, b: number | null | undefined) => {
    if (a === null || b === null || b === undefined) return null;
    const d = a - b;
    if (Math.abs(d) < 0.05) return null;
    return <small className={d < 0 ? 'texto-cumple' : 'texto-bajo'}>{d > 0 ? '+' : '−'}{formatoHoras(Math.abs(d))}</small>;
  };

  return (
    <>
      <AvisoLectura />
      <NavReportes activa="tendencia" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos}
        titulo="Últimos 12 meses"
        descripcion={<>
          De {serie[0]!.nombre} a {serie[serie.length - 1]!.nombre}{hasta === mesHoy ? ' (el mes en curso llega hasta hoy)' : ''}.
          Cada punto es un mes; un mes sin datos corta la línea.
        </>}
        acciones={<>
          <Link className="boton secundario" href={`/reportes/tendencia?hasta=${mesVecino(hasta, -12)}`}>← 12 meses antes</Link>
          {hasta < mesHoy && <Link className="boton secundario" href="/reportes/tendencia">Hasta hoy</Link>}
          <BotonImprimir principal texto="Imprimir" />
        </>} />
      {error && <p className="mensaje-error tarjeta">Algunas cifras no se pudieron calcular: {error}</p>}

      <div className="tendencia-cabeza">
        <section className="tarjeta tarjeta-grafico">
          <GraficoLinea titulo="OTIF (a tiempo y completo)" antetitulo="Servicio al cliente" porcentaje meta={metas.otif_pct / 100} formato={(v) => formatoPct(v)}
            destacado={destacadoPct(ult.pctOtif, metas.otif_pct / 100)}
            datos={serie.map((s) => ({ etiqueta: s.corto, valor: s.pctOtif, detalle: `${s.otif} de ${s.conOtif} envíos${pocos(s.conOtif)}` }))} />
        </section>
        <div className="tendencia-lateral">
          <article className={`cifra-tendencia ${puntBajo ? 'bajo' : ''}`}>
            <p className="antetitulo-reportes">Llegada contra lo estimado</p>
            <p className="cifra-tendencia-valor">{formatoPct(ult.puntualidad)}{cambioPunt && <small className={cambioPunt.startsWith('+') ? 'texto-cumple' : 'texto-bajo'}>{cambioPunt}</small>}</p>
            <p className="ayuda">{mejorPunt ? `Mejor mes: ${mejorPunt.nombre} (${formatoPct(mejorPunt.puntualidad)})` : 'Se mide desde R2a: cada camión guarda su llegada estimada al salir'}</p>
          </article>
          <article className="cifra-tendencia">
            <p className="antetitulo-reportes">Tiempo de viaje</p>
            <p className="cifra-tendencia-valor">{formatoHoras(ult.viajeMediana)}{cambioHoras(ult.viajeMediana, prev?.viajeMediana)}</p>
            <p className="ayuda">Mediana de fábrica a destino · {ult.entregas} {ult.entregas === 1 ? "entrega" : "entregas"}</p>
          </article>
          <article className="cifra-tendencia">
            <p className="antetitulo-reportes">Espera en frontera</p>
            <p className="cifra-tendencia-valor">{formatoHoras(ult.fronteraMediana)}{cambioHoras(ult.fronteraMediana, prev?.fronteraMediana)}</p>
            <p className="ayuda">Mediana de {ult.conFrontera} {ult.conFrontera === 1 ? "cruce" : "cruces"}</p>
          </article>
        </div>
      </div>

      <div className="rejilla-graficos">
        <section className="tarjeta tarjeta-grafico">
          <GraficoLinea titulo="Llegada contra lo estimado al salir" antetitulo="Operación" porcentaje meta={metas.puntualidad_pct / 100} formato={(v) => formatoPct(v)}
            destacado={destacadoPct(ult.puntualidad, metas.puntualidad_pct / 100)}
            datos={serie.map((s) => ({ etiqueta: s.corto, valor: s.puntualidad, detalle: `${s.aTiempo} de ${s.conEstimada} con llegada estimada${pocos(s.conEstimada)}` }))} />
        </section>
        <section className="tarjeta tarjeta-grafico">
          <GraficoLinea titulo="Toneladas entregadas" antetitulo="Volumen" formato={(v) => `${formatoTn(v)} TN`}
            destacado={{ valor: `${formatoTn(ult.toneladas)} TN`, detalle: `${ult.nombre} · ${ult.entregas} entregas` }}
            datos={serie.map((s) => ({ etiqueta: s.corto, valor: s.entregas ? s.toneladas : null, detalle: `${s.entregas} entregas` }))} />
        </section>
        <section className="tarjeta tarjeta-grafico">
          <GraficoLinea titulo="Tiempo de viaje (mediana)" antetitulo="Tiempos" formato={(v) => formatoHoras(v)}
            destacado={{ valor: formatoHoras(ult.viajeMediana), detalle: ult.nombre }}
            datos={serie.map((s) => ({ etiqueta: s.corto, valor: s.viajeMediana, detalle: `${s.entregas} entregas` }))} />
        </section>
        <section className="tarjeta tarjeta-grafico">
          <GraficoLinea titulo="Espera en frontera (mediana)" antetitulo="Tiempos" formato={(v) => formatoHoras(v)}
            destacado={{ valor: formatoHoras(ult.fronteraMediana), detalle: ult.nombre }}
            datos={serie.map((s) => ({ etiqueta: s.corto, valor: s.fronteraMediana, detalle: `${s.conFrontera} cruces` }))} />
        </section>
      </div>

      <section className="tarjeta">
        <h2 style={{ marginTop: 0 }}>Tabla por mes</h2>
        <div className="tabla-desplazable"><table className="tabla-tarjetas">
          <thead><tr><th>Mes</th><th className="numero">Entregas</th><th className="numero">Toneladas</th><th className="numero">OTIF</th><th className="numero">Llegada contra lo estimado</th><th className="numero">Viaje (mediana)</th><th className="numero">Frontera (mediana)</th><th></th></tr></thead>
          <tbody>{[...serie].reverse().map((s) => (
            <tr key={s.mes}>
              <td>{s.nombre}</td>
              <td data-etiqueta="Entregas" className="numero">{s.entregas}</td>
              <td data-etiqueta="Toneladas" className="numero">{formatoTn(s.toneladas)}</td>
              <td data-etiqueta="OTIF" className="numero">{formatoPct(s.pctOtif)}{s.conOtif ? <span className="ayuda-campo" style={{ display: 'block' }}>{s.otif} de {s.conOtif}</span> : null}</td>
              <td data-etiqueta="Llegada contra lo estimado" className="numero">{formatoPct(s.puntualidad)}{s.conEstimada ? <span className="ayuda-campo" style={{ display: 'block' }}>{s.aTiempo} de {s.conEstimada}</span> : null}</td>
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
