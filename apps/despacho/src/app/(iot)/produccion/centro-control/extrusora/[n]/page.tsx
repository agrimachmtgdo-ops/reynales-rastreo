import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { horas, numero, PLACAS, SIN_SENAL_S, totalesPorTurno, vistaEstado } from '@/lib/centroControl';
import { anchoBarra, estadoTexto, faltanHoras } from '@/lib/mantenimiento';
import { horasDelEsp32, kgPorHora, puntosMaquina, tramosDelDia } from '@/lib/maquina';
import { leerCentro, leerParadasHoy, leerVistaMaquina } from '../../leer';
import { LineaTiempo } from '../../LineaTiempo';
import { VariadorSimulado } from '../../VariadorSimulado';
import { VistaMaquina } from '../../VistaMaquina';
import { ListaParadas } from '../../Paradas';
import { cargaPct, Dato, Pendiente, placaTexto, Tag } from '../../Piezas';
import { ChipEstado, DesdeVivo, MarchaHoy, UltimaLectura } from '../../Vivo';

export const dynamic = 'force-dynamic';

const BASE = '/produccion/centro-control';

const SIN_SENSOR = ['pesaje en línea', 'humedad del grano', 'nivel de tolva', 'presión en la matriz', 'temperatura y vibración de rodamientos', 'humedad del producto'];

/**
 * Pantalla 2 · Extrusora (diseño aprobado). Datos E1 en vivo, mantenimiento con las horas reales del motor (engrase cada 500 h y
 * cambio de aceite cada 1.000 h, desde el último servicio cargado con el ESP32) y cada recuadro de E2 a E4 en su lugar.
 */
export default async function PaginaExtrusora({ params }: { params: Promise<{ n: string }> }) {
  const { n } = await params;
  const [{ extrusoras, leidoMs }, hoy] = await Promise.all([leerCentro(), leerParadasHoy()]);
  const x = extrusoras.find((e) => String(e.n) === n);
  if (!x) notFound();
  const f = x.fila;
  const vista = await leerVistaMaquina(x.equipo_id);
  const puntos = puntosMaquina(f, vista.produccion, { analizador: vista.analizador, corrienteNominalA: PLACAS[x.n]?.corrienteNominalA ?? null });
  const sinTension = f?.medidor === 'sin-tension';
  const kgh = kgPorHora(vista.produccion);
  const prod = vista.produccion;
  const sinTurno = !!f && vistaEstado(f).clave === 'operando' && !vista.turnoAbierto;
  const conectado = !!f && f.edad_s != null && f.edad_s <= SIN_SENAL_S;
  const placa = PLACAS[x.n];
  const carga = cargaPct(x);
  // Sus paradas y las que el jefe anotó para la línea sin nombrar extrusora.
  const linea = hoy.equipos.find((e) => e.equipo_id === x.equipo_id)?.linea_id ?? null;
  const filasParadas = hoy.filas.filter((p) => p.equipo_id === x.equipo_id || (p.equipo_id == null && p.linea_id === linea));

  return (
    <>
      <AvisoLectura />
      <p className="iot-migas"><Link href={BASE}>Planta</Link> › <span>Extrusora {x.n}</span></p>
      <div className="iot-titular">
        <h1>Extrusora {x.n} · soya</h1>
        <div className="iot-pestanas" role="tablist" aria-label="Extrusoras">
          {extrusoras.slice(0, 2).map((e) => (
            <Link key={e.equipo_id} href={`${BASE}/extrusora/${e.n}`} role="tab" aria-selected={e.n === x.n} className={e.n === x.n ? 'on' : ''}>Extrusora {e.n}</Link>
          ))}
        </div>
      </div>

      {sinTurno && (
        <section className="iot-p iot-aviso-turno" role="status" aria-label="En marcha sin turno abierto">
          <b>◆ En marcha sin turno abierto</b>
          <p className="iot-s">La Extrusora {x.n} está en marcha y la línea {vista.linea ?? ''} no tiene un turno abierto: no hay comparación de paradas ni producción del turno. El jefe de turno lo abre en el módulo Turno.</p>
        </section>
      )}

      <div className="iot-fila">
        <VistaMaquina nombre={`Extrusora ${x.n}`} puntos={puntos} />
      </div>

      <section className="iot-p iot-heroe" aria-label={`Estado de la Extrusora ${x.n}`}>
        <div className="iot-foto" aria-hidden="true">
          <svg width="56" height="56" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.2"><path d="M3 9h13v8H3ZM16 11h5v4h-5M6 9V5h5l1 4" /></svg>
        </div>
        <div className="iot-heroe-texto">
          <div className="iot-heroe-nombre">Extrusora {f?.dispositivo ?? placa?.codigo ?? x.nombre}</div>
          <div className="iot-s">{placa ? `Motor ${placa.motor} · ` : ''}{x.potencia_kw != null ? `${numero(x.potencia_kw)} kW · ` : ''}{placa ? `${placa.tensionV} V · ${placa.corrienteNominalA} A` : placaTexto(x)}</div>
          <div className="iot-heroe-estado">
            {f ? <ChipEstado fila={f} leidoMs={leidoMs} /> : <span className="iot-chip iot-chip-sin-datos">○ Sin ESP32</span>}
            <Tag e="E1" />
          </div>
          <div className="iot-s">{f ? <DesdeVivo fila={f} leidoMs={leidoMs} /> : 'Todavía no tiene su ESP32 dado de alta.'}</div>
        </div>
        <dl className="iot-e1">
          <div><dt>{horasDelEsp32(f).titulo}<Tag e="E1" /></dt><dd className="iot-n">{f && horasDelEsp32(f).valor != null ? horas(horasDelEsp32(f).valor!) : '—'}</dd></div>
          <div><dt>Horas en marcha hoy<Tag e="E1" /></dt><dd className="iot-n">{f ? <MarchaHoy fila={f} leidoMs={leidoMs} /> : '—'}</dd></div>
          <div><dt>Arranques hoy<Tag e="E1" /></dt><dd className="iot-n">{f?.arranquesHoy ?? '—'}</dd></div>
          <div><dt>Última lectura del equipo</dt><dd className="iot-n">{f ? <UltimaLectura fila={f} leidoMs={leidoMs} /> : '—'}</dd></div>
          <div><dt>Orden de producción (ERP)<Tag e="E4" /></dt><dd className="iot-vacio">— sin dato</dd></div>
          <div><dt>ESP32 · firmware</dt><dd>{f ? `${f.dispositivo} · ${f.firmware ?? '—'}` : '—'}</dd></div>
        </dl>
      </section>

      <div className="iot-rejilla4">
        <section className="iot-p"><Dato titulo="Temperatura de salida" e="E3" valor={f?.temperatura_c} unidad="°C" decimales={1} sub="banda 135–150 °C · alarma <130 o >160" /></section>
        <section className="iot-p"><Dato titulo="Potencia del motor" e="E2" valor={f?.potencia_actual_kw} unidad="kW" sub={x.potencia_kw != null ? `motor de ${numero(x.potencia_kw)} kW` : undefined} /></section>
        <section className="iot-p"><Dato titulo="Corriente promedio" e="E2" valor={f?.corriente_a} unidad="A" sub={sinTension ? 'medidor sin tensión: lectura no usada' : placa ? `de ${placa.corrienteNominalA} A nominales` : undefined} /></section>
        <section className="iot-p"><Dato titulo="Tensión entre fases" e="E2" valor={f?.tension_v} unidad="V" sub={placa ? `red ${placa.tensionV} V 50 Hz` : undefined} /></section>
        <section className="iot-p"><Dato titulo="Energía hoy" e="E2" valor={null} unidad="kWh" /></section>
        <section className="iot-p">
          {kgh != null && prod ? (
            <Dato titulo={`Producción de la línea · turno ${prod.turno}`} e="Turno" valor={kgh} unidad="kg/h"
              sub={`${numero(prod.sacos)} sacos · ${numero(prod.kgEnvasado)} kg envasados en ${numero(prod.horasTurno, 1)} h`} />
          ) : (
            <div className="iot-dato">
              <div className="iot-lb">Producción de la línea<Tag e="Turno" /></div>
              <div className="iot-n iot-vacio iot-g">— sin dato</div>
              <div className="iot-s">{prod ? 'Sin sacos contados en el envasado de este turno.' : 'Sin turno en curso en la línea.'}</div>
            </div>
          )}
        </section>
        <section className="iot-p"><Dato titulo="Consumo específico" e="E4" valor={null} unidad="kWh/t" /></section>
        <section className="iot-p"><Dato titulo="Utilización de carga" e="E2" valor={carga} unidad="%" sub="normal 60–90 %" /></section>
      </div>

      <div className="iot-fila">
        <Pendiente titulo="Corriente trifásica" e="E2">Corriente por fase L1, L2 y L3, desbalance (alerta 5 %), factor de potencia y kVA, con el medidor de energía.</Pendiente>
        <VariadorSimulado conectado={conectado} hzReal={f?.variador_hz ?? null} />
      </div>

      <div className="iot-fila">
        <Pendiente titulo="Tendencia" e="E2">Carga, potencia, temperatura y alimentador, cada variable con su propia escala, en los últimos 30 min, 2 horas o el turno.</Pendiente>
        <Pendiente titulo="Disponibilidad del turno" e="E4">Disponibilidad, temperatura en banda y tiempo hasta régimen.</Pendiente>
      </div>

      {f ? (<>
      <div className="iot-fila">
        <LineaTiempo tramos={tramosDelDia(vista.minutos, vista.desdeMs, vista.leidoMs)} desdeMs={vista.desdeMs} leidoMs={vista.leidoMs} nombre={`Extrusora ${x.n}`} />
      </div>

      <div className="iot-fila">
        <ListaParadas filas={filasParadas} totales={totalesPorTurno(filasParadas, hoy.turnos)}
          nombres={{ [x.equipo_id]: `Extrusora ${x.n}` }} error={hoy.error} titulo={`Paradas de hoy · Extrusora ${x.n}`}
          cortes={hoy.cortes.filter((c) => c.equipo_id === x.equipo_id)} leidoMs={hoy.leidoMs} />
      </div>
      </>) : (
      <div className="iot-fila">
        <section className="iot-p iot-ancho" aria-label="Sin ESP32">
          <div className="iot-lb">Hoy, hora por hora · paradas</div>
          <p className="iot-s">Sin ESP32: esta extrusora todavía no tiene sensor, así que no hay línea de tiempo ni paradas medidas. Las paradas que anote el jefe en el módulo Turno siguen allí.</p>
        </section>
      </div>
      )}

      <div className="iot-fila">
        <section className="iot-p iot-ancho" aria-label="Mantenimiento preventivo">
          <div className="iot-lb">Mantenimiento preventivo · horas del motor<Tag e="E1" /></div>
          {!f ? (
            <p className="iot-s">Aparecerá cuando la extrusora tenga su ESP32.</p>
          ) : f.horometro_placa_h == null || !f.mantenimiento?.length ? (
            <p className="iot-s">Faltan los datos del motor: el administrador carga el horómetro de placa y las fechas del último engrase y cambio de aceite en Centro de control › Dispositivos.</p>
          ) : (
            <div className="iot-servicios">
              {(f.mantenimiento ?? []).map((t) => {
                const faltan = faltanHoras(t);
                const pronto = t.estado !== 'al_dia' || (t.cada_horas != null && Number(t.horas) >= Number(t.cada_horas) * 0.9);
                return (
                  <div key={t.id} className={`iot-servicio ${pronto ? 'iot-servicio-pronto' : ''}`}>
                    <div className="iot-entre">
                      <b>{t.nombre} · cada {numero(t.cada_horas ?? 0)} h</b>
                      {t.estado === 'vencida'
                        ? <span className="iot-chip iot-chip-alta">▲ Vencido</span>
                        : pronto && <span className="iot-chip iot-chip-media">◆ {estadoTexto(t)}</span>}
                    </div>
                    <div className="iot-s">Lleva <b className="iot-n">{numero(Number(t.horas), 1)} h</b>{faltan != null && faltan > 0 ? <> · faltan <b className="iot-n">{numero(faltan, 1)} h</b></> : null}
                      {t.ultimo ? ` · último ${new Date(t.ultimo.hecho_en).toLocaleDateString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'America/La_Paz' })}` : ''}</div>
                    <div className="iot-barra" role="img" aria-label={`${anchoBarra(t.pct)} % del intervalo`}><div style={{ width: `${anchoBarra(t.pct)}%` }} /></div>
                    <Link className="iot-s" href={`/produccion/mantenimiento?tarea=${t.id}`}>Registrar hecho</Link>
                  </div>
                );
              })}
              <p className="iot-s">Horas del motor: {horas(f.horas_motor ?? null)} (placa {numero(Number(f.horometro_placa_h), 1)} h más lo medido por el ESP32). Producción recibe aviso cuando falta el 10 % o vence.</p>
            </div>
          )}
        </section>
        <section className="iot-p iot-angosto" aria-label="Alarmas recientes">
          <div className="iot-lb">Alarmas recientes</div>
          {f && vistaEstado(f).clave === 'falla'
            ? <p className="iot-s"><b>▲ Falla de motor</b> registrada por la entrada de falla del ESP32.</p>
            : f?.state === 'FAULT'
            ? <p className="iot-s">El último envío marcaba falla de motor, pero el ESP32 no envía desde hace más de 45 s.</p>
            : <p className="iot-s">Sin alarmas activas en esta extrusora.</p>}
          <p className="iot-s">El historial con prioridad y reconocimiento llega con E4.</p>
        </section>
      </div>

      <div className="iot-fila">
        <Pendiente titulo="Calidad del lote · laboratorio" e="E4">Humedad del grano, ureasa y KOH cargados en el ERP con hora y responsable.</Pendiente>
        <section className="iot-p iot-ancho" aria-label="Sin sensor todavía">
          <div className="iot-lb">Sin sensor todavía</div>
          <div className="iot-sensores">{SIN_SENSOR.map((s) => <Tag key={s} falta={s} />)}</div>
          <p className="iot-s">Mientras falten, la pantalla muestra «— sin dato».</p>
        </section>
      </div>
    </>
  );
}
