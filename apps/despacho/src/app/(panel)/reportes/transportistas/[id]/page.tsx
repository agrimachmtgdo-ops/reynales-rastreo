import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { cargarServicio, cargarServicioPorMes } from '@/lib/evaluacionServidor';
import { cargarMetas } from '@/lib/metasServidor';
import { cargarViajes } from '@/lib/costosServidor';
import {
  costosPorRuta, costosPorTransportista, evaluarServicio, indicadorQueMasResta, metasServicio, periodoPrevio, riesgosDe,
  VENTANA_DIAS, viajesQueRestan, accionSugerida, INDICADORES, type IdIndicador, type Tramo,
} from '@/lib/evaluacion';
import { formatoBs } from '@/lib/costos';
import { formatoFecha } from '@/lib/pedidos';
import { nombreMes, ultimosMeses } from '@/lib/tendencia';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import EstadoServicio from '@/componentes/EstadoServicio';
import { cargarEventos } from '../eventos/datos';
import { detalleEvento, liquidacion, NOMBRE_ESTADO_EVENTO, NOMBRE_EVENTO, rangoMes } from '@/lib/liquidacion';
import { formatoPuntaje, leerFiltrosEvaluacion, parametrosEvaluacion, pctEntero, textoIndicador, variacion } from '../filtros';
import { NombreEmpresa } from '@/componentes/EmpresaContexto';

export const dynamic = 'force-dynamic';

const NOMBRE_INDICADOR: Record<IdIndicador, string> = {
  presentacion: 'Presentación', puntualidad: 'Puntualidad en fábrica', transito: 'Tránsito a tiempo', faltante: 'Faltante atribuible',
  calidad: 'Calidad del camión', incidencias: 'Sin incidencias', senal: 'Señal GPS',
};
const uno = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
const fecha = (iso: string) => new Date(iso).toLocaleDateString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric' });

/**
 * Reportes R3a: ficha de un transportista para la reunión mensual: de dónde salen sus puntos, los
 * viajes que restaron, su costo frente a los demás en su ruta y el puntaje por mes (solo como dato).
 * Con «para=transportista» se imprime la versión que se le entrega: sin puesto, sin acción y sin otras empresas.
 */
export default async function FichaTransportista({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const { id } = await params;
  const sp = await searchParams;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const f = leerFiltrosEvaluacion(sp);
  const paraTransportista = sp.para === 'transportista';
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: transportista }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('transportistas').select('id, razon_social').eq('id', id).maybeSingle(),
  ]);
  if (permisos.soloClientesPropios || !transportista) notFound();
  const veCostos = permisos.veCostos && !paraTransportista;
  const interno = !paraTransportista;

  const meses = ultimosMeses(f.hasta.slice(0, 7), 3);
  const prev = periodoPrevio(f.desde, f.hasta);
  const [servicio, anterior, porMes, { metas: m }, costos] = await Promise.all([
    cargarServicio(f.desde, f.hasta),
    cargarServicio(prev.desde, prev.hasta),
    cargarServicioPorMes(meses),
    cargarMetas(),
    veCostos ? cargarViajes(f.desde, f.hasta) : Promise.resolve(null),
  ]);
  // R3b: eventos del mes de la fecha «hasta» (solo con permiso de costos).
  const mesEventos = f.hasta.slice(0, 7);
  const eventosMes = veCostos ? await cargarEventos(rangoMes(mesEventos).desde, f.hasta) : null;
  const misEventos = eventosMes?.datos ? eventosMes.datos.eventos.filter((e) => e.transportista_id === id) : [];
  const miLiquidacion = eventosMes?.datos ? liquidacion(eventosMes.datos).find((x) => x.transportista_id === id) ?? null : null;
  const metas = metasServicio(m.senal_pct);
  const filas = evaluarServicio(servicio.datos, metas);
  const tramos = ([1, 2] as Tramo[]).filter((t) => filas.some((x) => x.transportista_id === id && x.tramo === t));
  const tramo: Tramo = tramos.includes(f.tramo) ? f.tramo : tramos[0] ?? f.tramo;
  const fila = filas.find((x) => x.transportista_id === id && x.tramo === tramo) ?? null;
  const conEstado = filas.filter((x) => x.tramo === tramo && x.puesto !== null).length;
  const filaPrev = evaluarServicio(anterior.datos, metas).find((x) => x.transportista_id === id && x.tramo === tramo);
  const v = variacion(fila?.puntaje ?? null, filaPrev?.puntaje ?? null);
  const peor = fila ? indicadorQueMasResta(fila) : null;
  const restan = viajesQueRestan(servicio.datos, id, tramo, metas);
  const ausencias = tramo === 1 ? servicio.datos.cumplimiento.find((c) => c.transportista_id === id)?.detalle_ausencias ?? [] : [];
  const serieMes = meses.map((mes) => {
    const x = evaluarServicio(porMes.porMes.get(mes) ?? { cumplimiento: [], viajes: [] }, metas).find((y) => y.transportista_id === id && y.tramo === tramo);
    return { mes, puntaje: x?.puntaje ?? null, viajes: x?.viajes ?? 0 };
  });

  const viajesCosto = costos && !costos.error ? costos.viajes.filter((x) => (tramo === 1 ? x.tramo === 1 : x.tramo >= 2)) : null;
  const costo = viajesCosto ? costosPorTransportista(viajesCosto).find((c) => c.transportista_id === id) ?? null : null;
  const rutas = viajesCosto ? costosPorRuta(viajesCosto).filter((r) => r.transportistas.some((t) => t.transportista_id === id)) : [];
  const riesgos = riesgosDe({
    viajes: servicio.datos.viajes.filter((x) => x.transportista_id === id).length, totalViajes: servicio.datos.viajes.length,
    ausencias: fila?.ausencias ?? 0, pctSinCosto: costo?.pctSinCosto ?? null,
  });
  const q = parametrosEvaluacion({ hasta: f.hasta, tramo });
  const qPara = (t: Tramo) => `${parametrosEvaluacion({ hasta: f.hasta, tramo: t })}${paraTransportista ? '&para=transportista' : ''}`;

  return (
    <>
      <AvisoLectura />
      {interno && <NavReportes activa="transportistas" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos} />}
      <section className="tarjeta ficha-transportista">
        <div className="titulo-reporte">
          <div>
            {interno && <Link href={`/reportes/transportistas?${q}`} className="volver-arriba">‹ Transportistas</Link>}
            <h1 style={{ margin: 0, display: 'flex', gap: 12, alignItems: 'center', flexWrap: 'wrap' }}>
              {transportista.razon_social}
              {fila && <EstadoServicio estado={fila.estado} />}
              {fila && fila.puntaje !== null && <span className={`etiqueta-puntaje puntaje-${fila.estado}`}>{formatoPuntaje(fila.puntaje)}</span>}
              {interno && v && <span className={`variacion ${v.startsWith('▼') ? 'baja' : 'sube'}`}>{v} contra los {VENTANA_DIAS} días anteriores</span>}
            </h1>
            <p className="ayuda" style={{ margin: '4px 0 0' }}>
              Tramo {tramo} · {fila?.viajes ?? 0} viajes del {formatoFecha(f.desde)} al {formatoFecha(f.hasta)}
              {interno && fila?.puesto ? ` · puesto ${fila.puesto} de ${conEstado} con estado` : ''}
              {paraTransportista ? <> · <NombreEmpresa /> · versión para el transportista</> : ''}
            </p>
          </div>
          <div className="acciones-reporte no-imprimir">
            {tramos.length > 1 && (
              <nav className="segmento-estado" aria-label="Tramo">
                {tramos.map((t) => <Link key={t} href={`/reportes/transportistas/${id}?${qPara(t)}`} className={t === tramo ? 'activo' : undefined}>Tramo {t}</Link>)}
              </nav>
            )}
            {interno
              ? <Link className="boton secundario" href={`/reportes/transportistas/${id}?${q}&para=transportista`}>Versión para el transportista</Link>
              : <Link className="boton secundario" href={`/reportes/transportistas/${id}?${q}`}>Versión interna</Link>}
            <BotonImprimir texto="PDF para la reunión" />
          </div>
        </div>
        {servicio.error && <p className="mensaje-error">Algunas cifras no se pudieron calcular: {servicio.error}</p>}
        {interno && riesgos.length > 0 && <div className="aviso-riesgo"><strong>Señales de riesgo:</strong> {riesgos.map((r) => r.texto).join(' · ')}</div>}
      </section>

      {!fila ? <section className="tarjeta"><p>Sin viajes ni camiones pedidos en la ventana.</p></section> : (
        <>
          <section className="tarjeta">
            <div className="titulo-reporte">
              <h2 style={{ margin: 0 }}>{fila.puntaje === null ? 'Indicadores' : `De dónde salen los ${formatoPuntaje(fila.puntaje)} puntos`}</h2>
              <span className="ayuda">Puntos que aporta cada indicador sobre su peso</span>
            </div>
            <div className="desglose-puntos">
              {fila.indicadores.filter((i) => i.pesoBase > 0).map((i) => {
                const t = textoIndicador(i);
                return (
                  <div key={i.id} className={`tarjeta-indicador${interno && i.id === peor ? ' resta-mas' : ''}`}>
                    <span className="cifra-titulo">{NOMBRE_INDICADOR[i.id]}</span>
                    <span className={`cifra-valor${i.color ? ` valor-${i.color}` : ''}`}>{t.valor}</span>
                    <span className="ayuda-campo">{t.detalle} · piso {pctEntero(i.piso)} · meta {pctEntero(i.meta)}</span>
                    <strong>{i.aporte === null ? `sin medir (peso ${i.pesoBase} repartido)` : `${uno(i.aporte)} de ${uno(i.peso)}`}{interno && i.id === peor ? ' · lo que más resta' : ''}</strong>
                  </div>
                );
              })}
            </div>
          </section>

          <div className="rejilla-ficha">
            <section className="tarjeta">
              <h2 style={{ marginTop: 0 }}>Viajes que restaron puntos · {restan.length + ausencias.length}</h2>
              <p className="ayuda">Cada línea es un hecho con fecha.</p>
              {restan.length + ausencias.length === 0 ? <p>Ninguno.</p> : (
                <div className="tabla-desplazable"><table className="tabla-tarjetas">
                  <thead><tr><th>Salida</th><th>Misión · placa</th><th>Indicador</th><th>Qué pasó</th></tr></thead>
                  <tbody>
                    {restan.map((x, k) => (
                      <tr key={`${x.viaje.id}-${x.indicador}-${k}`}>
                        <td data-etiqueta="Salida">{fecha(x.viaje.salida)}</td>
                        <td data-etiqueta="Misión">{interno ? <Link href={`/misiones/${x.viaje.mision_id}`}>{x.viaje.mision}</Link> : x.viaje.mision}<span className="sub-celda">{x.viaje.placa}</span></td>
                        <td data-etiqueta="Indicador">{NOMBRE_INDICADOR[x.indicador]}</td>
                        <td data-etiqueta="Qué pasó">{x.texto}{x.detalle && <span className="sub-celda">{x.detalle}</span>}</td>
                      </tr>
                    ))}
                    {ausencias.map((a, k) => (
                      <tr key={`a-${k}`}>
                        <td data-etiqueta="Carga">{formatoFecha(a.carga)}</td>
                        <td data-etiqueta="Pedido">{a.pedido_codigo} · envío {a.numero}<span className="sub-celda">{a.placa}</span></td>
                        <td data-etiqueta="Indicador">Presentación</td>
                        <td data-etiqueta="Qué pasó">Camión confirmado que no se presentó<span className="sub-celda">causa anotada: «{a.causa}»</span></td>
                      </tr>
                    ))}
                  </tbody>
                </table></div>
              )}
              <p className="ayuda" style={{ marginBottom: 0 }}>La puntualidad en fábrica se mide por envío (hora de presentación); su detalle está en Cumplimiento.</p>
            </section>

            <div>
              {veCostos && (
                <section className="tarjeta">
                  <h2 style={{ marginTop: 0 }}>Costo frente a su ruta</h2>
                  {!costo ? <p className="ayuda">{costos?.error ?? 'Sin viajes con costo en la ventana.'}</p> : (
                    <>
                      {rutas.map((r) => {
                        const yo = r.transportistas.find((t) => t.transportista_id === id)!;
                        return (
                          <p key={r.ruta} className="linea-dato"><span>{r.ruta}</span>
                            <strong>{formatoBs(yo.porTnBs, 0)}/t{yo.difOtros !== null ? ` · ${yo.difOtros > 0 ? '+' : '−'}${Math.round(Math.abs(yo.difOtros) * 100)} %` : ''}</strong></p>
                        );
                      })}
                      <p className="linea-dato"><span>Bs/t-km</span><strong>{costo.porTnKmBs === null ? '—' : costo.porTnKmBs.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}</strong></p>
                      <p className="ayuda" style={{ marginBottom: 0 }}>
                        Contra el promedio de los demás transportistas de la misma ruta del tramo
                        {costo.difRuta !== null ? ` (en total, ${Math.round(Math.abs(costo.difRuta) * 100)} % ${costo.difRuta > 0 ? 'más caro' : 'más barato'})` : ' (sin otro transportista en sus rutas, no hay comparación)'}.
                        {' '}Acción: {accionSugerida(fila.estado, costo.difRuta)}.
                      </p>
                    </>
                  )}
                </section>
              )}
              {veCostos && eventosMes && (
                <section className="tarjeta">
                  <div className="titulo-reporte">
                    <h2 style={{ margin: 0 }}>Eventos del mes · {nombreMes(mesEventos, true)}</h2>
                    <Link className="no-imprimir" href={`/reportes/transportistas/eventos?mes=${mesEventos}&transportista=${id}`}>Ver y revisar</Link>
                  </div>
                  {eventosMes.error ? <p className="ayuda">{eventosMes.error}</p> : misEventos.length === 0 ? <p className="ayuda">Sin eventos en el mes.</p> : (
                    <ul className="datos-camion">
                      {misEventos.map((e) => (
                        <li key={e.clave} className={e.estado === 'justificado' ? 'texto-gris' : undefined}>
                          <strong>{NOMBRE_EVENTO[e.tipo]}</strong> · {e.mision_codigo} · {detalleEvento(e)} · {e.monto === null ? 'Bs —' : formatoBs(e.monto, 0)} · {NOMBRE_ESTADO_EVENTO[e.estado]}
                        </li>
                      ))}
                    </ul>
                  )}
                  {miLiquidacion && (
                    <p className="linea-dato"><span>Neto sugerido del mes</span>
                      <strong className={miLiquidacion.neto < 0 ? 'valor-rojo' : miLiquidacion.neto > 0 ? 'valor-verde' : undefined}>
                        {miLiquidacion.neto === 0 ? 'Bs 0' : `${miLiquidacion.neto > 0 ? '+' : '−'} ${formatoBs(Math.abs(miLiquidacion.neto), 0)}`}
                      </strong></p>
                  )}
                </section>
              )}
              <section className="tarjeta">
                <h2 style={{ marginTop: 0 }}>Por mes · solo como dato</h2>
                <div className="barras-mes">
                  {serieMes.map((s) => (
                    <div key={s.mes} className="barra-mes">
                      <strong>{s.puntaje === null ? '—' : formatoPuntaje(s.puntaje)}</strong>
                      <span className={`columna ${s.puntaje === null ? '' : s.puntaje >= 90 ? 'verde' : s.puntaje >= 80 ? 'dorado' : 'rojo'}`} style={{ height: `${Math.max(4, (s.puntaje ?? 0) * 0.6)}px` }} />
                      <span className="ayuda-campo">{nombreMes(s.mes, true)} · {s.viajes} v</span>
                    </div>
                  ))}
                </div>
                <p className="ayuda" style={{ marginBottom: 0 }}>Con pocos viajes por mes el valor salta mucho: las decisiones se toman con los {VENTANA_DIAS} días.</p>
              </section>
            </div>
          </div>
          {interno && (
            <p className="ayuda">Cómo se calcula: {INDICADORES.filter((i) => i.peso[tramo] > 0).map((i) => `${i.nombre} (peso ${i.peso[tramo]}): ${i.calculo.toLowerCase()}`).join('. ')}.</p>
          )}
        </>
      )}
    </>
  );
}
