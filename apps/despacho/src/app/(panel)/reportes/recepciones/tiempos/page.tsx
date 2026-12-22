import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import { fechaHora, placaTexto } from '@/lib/recepciones';
import { NOMBRE_EVENTO, kgEntero, leerFiltros, porHoraLlegada, registroControl, textoMinutos, textoPeriodo, tiempos, type RecepcionReporte } from '@/lib/recepcionesReportes';
import { cargarMetasRecepcion, cargarRecepciones, cuarentenaAditivos, opcionesFiltro } from '@/lib/recepcionesReportesServidor';
import NavReportes from '@/componentes/NavReportes';
import { AccionesRecepcionesReporte, BarraRecepcionesReporte, SinAccesoPlanta } from '@/componentes/BarraRecepcionesReporte';

export const dynamic = 'force-dynamic';

const RUTA = '/reportes/recepciones/tiempos';

/** Planta · Tiempos y control (RR4): tiempo en planta, llegadas por hora, aditivos en cuarentena y registro de control. */
export default async function PaginaTiemposRecepcion({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const p = await searchParams;
  const hoy = hoyBolivia();
  const f = leerFiltros(p, hoy);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const nav = (acciones?: React.ReactNode) => (
    <NavReportes activa="tiempos-planta" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos} vePlanta={permisos.veReportesPlanta}
      titulo="Tiempos y control" descripcion="Cuánto esperan los camiones en planta y qué se corrigió o anuló. Soya y aditivos." acciones={acciones} />
  );
  if (!permisos.veReportesPlanta) return <><AvisoLectura />{nav()}<SinAccesoPlanta /></>;

  const [{ filas, error }, opciones, { metas }] = await Promise.all([cargarRecepciones(supabase, f), opcionesFiltro(supabase, f), cargarMetasRecepcion(supabase)]);
  const cuarentena = await cuarentenaAditivos(supabase, filas);
  const t = tiempos(filas);
  const horas = porHoraLlegada(filas);
  const eventos = registroControl(filas as RecepcionReporte[]);
  const mayor = Math.max(1, ...horas.map((h) => h.camiones));
  // Horas pico en dorado (30 % o más sobre el promedio de las horas con llegadas): ahí se forma la cola.
  const conLlegadas = horas.filter((h) => h.camiones > 0);
  const promedio = conLlegadas.reduce((a, h) => a + h.camiones, 0) / Math.max(1, conLlegadas.length);
  const pico = new Set(conLlegadas.filter((h) => h.camiones >= promedio * 1.3).map((h) => h.hora));
  const cumple = t.mediana == null ? null : t.mediana <= metas.planta_min;

  return (
    <>
      <AvisoLectura />
      {nav(<AccionesRecepcionesReporte base={RUTA} f={f} />)}
      <BarraRecepcionesReporte ruta={RUTA} f={f} opciones={opciones} hoy={hoy} />
      {error && <p className="mensaje-error tarjeta">No se pudieron leer las recepciones: {error}</p>}
      {t.medidos > 0 && t.medidos < MINIMO_REPRESENTATIVO && (
        <p className="clave-aviso rr-aviso">Pocos datos todavía ({t.medidos} camión{t.medidos === 1 ? '' : 'es'} con entrada y salida): la mediana puede cambiar mucho.</p>
      )}

      <section className="rr-cifras" aria-label="Cifras del período">
        <article className={`rr-cifra ${cumple == null ? '' : cumple ? 'cumple' : 'bajo'}`}>
          <h3>Tiempo en planta · mediana</h3>
          <p className="rr-cifra-valor">{textoMinutos(t.mediana)}</p>
          <p className="rr-meta"><strong>{cumple == null ? 'Sin datos' : cumple ? 'Cumple la meta' : 'Sobre la meta'}</strong><span>Meta ≤ {metas.planta_min} min</span></p>
          <p className="rr-cifra-pie">De la entrada a la salida · {t.medidos} camión{t.medidos === 1 ? '' : 'es'}{t.enPlanta ? ` · ${t.enPlanta} en planta ahora` : ''}</p>
        </article>
        <article className="rr-cifra informativo">
          <h3>Más de 2 horas</h3>
          <p className="rr-cifra-valor">{t.largas}</p>
          <p className="rr-cifra-pie">{t.peor ? `Peor: ${textoMinutos(t.peor.m)} (${fechaHora(t.peor.r.entrada_en ?? t.peor.r.fecha).split(' ')[0]}, ${placaTexto(t.peor.r.placa)})` : 'Ningún camión esperó más de 2 horas'}</p>
        </article>
        <article className="rr-cifra informativo">
          <h3>Alertas de tara</h3>
          <p className="rr-cifra-valor">{t.alertas}</p>
          <p className="rr-cifra-pie">Tara fuera de ±10 % de la habitual o baja, confirmada al salir</p>
        </article>
        <article className={`rr-cifra ${t.anuladas ? 'bajo' : ''}`}>
          <h3>Anuladas</h3>
          <p className="rr-cifra-valor">{t.anuladas}</p>
          <p className="rr-cifra-pie">Con motivo y responsable · no suman en los reportes</p>
        </article>
      </section>

      <div className="rr-dos">
        <section className="rr-tarjeta">
          <div className="rr-tarjeta-cabeza"><div>
            <h2>Camiones por hora de llegada</h2>
            <p>Para ver cuándo se forma cola en la balanza (en dorado, las horas pico) · {textoPeriodo(f)}</p>
          </div></div>
          {!horas.length ? <p className="rr-sin-datos">Sin llegadas con estos filtros.</p> : (
            <svg className="rr-grafico" viewBox="0 0 720 230" role="img" aria-label="Camiones por hora de llegada">
              {horas.map((h, i) => {
                const banda = 720 / horas.length;
                const ancho = Math.min(80, banda * 0.8);
                const x = banda * i + (banda - ancho) / 2;
                const alto = (170 * h.camiones) / mayor;
                return (
                  <g key={h.hora}>
                    <title>{`${h.hora}:00 a ${h.hora}:59 · ${h.camiones} camión${h.camiones === 1 ? '' : 'es'}`}</title>
                    {alto > 0 && <rect x={x} y={190 - alto} width={ancho} height={alto} className={pico.has(h.hora) ? 'rr-col-desc' : 'rr-col-liq'} rx={3} />}
                    {h.camiones > 0 && <text x={x + ancho / 2} y={184 - alto} textAnchor="middle" className="rr-valor">{h.camiones}</text>}
                    <text x={x + ancho / 2} y={212} textAnchor="middle" className="rr-eje">{h.hora === horas.at(-1)!.hora ? `${h.hora} h` : h.hora}</text>
                  </g>
                );
              })}
            </svg>
          )}
        </section>

        <section className="rr-tarjeta">
          <div className="rr-tarjeta-cabeza"><div>
            <h2>Aditivos en cuarentena</h2>
            <p>Días esperando análisis · hoy (todos los proveedores)</p>
          </div></div>
          <ul className="rr-productos">
            {cuarentena.espera.map(({ r, dias }) => (
              <li key={r.id}>
                <div><strong><Link href={r.lote_id ? `/lotes/${r.lote_id}` : `/produccion/recepciones/${r.id}`}>{r.producto?.nombre ?? 'Aditivo'} · {r.lote?.codigo ?? '—'}</Link></strong>
                  <span className={`rp-pildora ${dias >= 5 ? 'rojo' : 'oro'}`}>{dias} día{dias === 1 ? '' : 's'}</span></div>
                <small>Proveedor {r.proveedor?.nombre ?? '—'} · {kgEntero(Number(r.neto_kg ?? 0))} kg</small>
              </li>
            ))}
            {!cuarentena.espera.length && <li className="rr-sin-datos">Ningún aditivo espera análisis.</li>}
          </ul>
          <div className="rr-aditivos rr-aditivos-claro">
            <p><span>Liberados en el período</span><strong>{cuarentena.liberados}{cuarentena.promedioDias != null ? ` · promedio ${cuarentena.promedioDias.toLocaleString('es-BO')} días` : ''}</strong></p>
            <p><span>Rechazados en el período</span><strong className={cuarentena.rechazados ? 'rojo' : undefined}>{cuarentena.rechazados}</strong></p>
          </div>
        </section>
      </div>

      <section className="rr-tarjeta rr-detalle">
        <div className="rr-tarjeta-cabeza"><div>
          <h2>Registro de control</h2>
          <p>Anulaciones, alertas de tara y esperas de más de 2 horas, con quién y cuándo</p>
        </div></div>
        <div className="tabla-desplazable">
          <table className="rr-tabla">
            <thead><tr><th>Fecha</th><th>Tipo</th><th>Camión · proveedor</th><th>Detalle</th><th>Responsable</th></tr></thead>
            <tbody>
              {eventos.map((e) => (
                <tr key={e.id}>
                  <td>{fechaHora(e.fecha)}</td>
                  <td><span className={`rp-pildora ${NOMBRE_EVENTO[e.tipo].clase}`}>{NOMBRE_EVENTO[e.tipo].texto}</span></td>
                  <td>{e.camion}</td>
                  <td>{e.detalle}</td>
                  <td>{e.responsable ?? '—'}</td>
                </tr>
              ))}
              {!eventos.length && <tr><td colSpan={5} className="rr-sin-datos">Sin anulaciones, alertas de tara ni esperas largas en {textoPeriodo(f)}.</td></tr>}
            </tbody>
          </table>
        </div>
      </section>
    </>
  );
}
