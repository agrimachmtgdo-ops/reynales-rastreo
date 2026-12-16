import Link from 'next/link';
import { notFound } from 'next/navigation';
import { horas, numero, PLACAS, proximoServicio, SERVICIOS, vistaEstado } from '@/lib/centroControl';
import { leerCentro, leerOperaPlanta, leerParadasHoy } from '../../leer';
import { ListaParadas } from '../../Paradas';
import { cargaPct, Dato, Pendiente, placaTexto, Tag } from '../../Piezas';
import { ChipEstado, DesdeVivo, MarchaHoy, UltimaLectura } from '../../Vivo';

export const dynamic = 'force-dynamic';

const BASE = '/produccion/centro-control';

const SIN_SENSOR = ['pesaje en línea', 'humedad del grano', 'nivel de tolva', 'presión en la matriz', 'temperatura y vibración de rodamientos', 'humedad del producto'];

/**
 * Pantalla 2 · Extrusora (diseño aprobado). Datos E1 en vivo, mantenimiento por horómetro (engrase de motor cada 500 h y
 * cambio de aceite cada 1.000 h, aprobados por Ronald el 16-dic-2026) y cada recuadro de E2 a E4 en su lugar.
 */
export default async function PaginaExtrusora({ params }: { params: Promise<{ n: string }> }) {
  const { n } = await params;
  const [{ extrusoras, leidoMs }, hoy, operaPlanta] = await Promise.all([leerCentro(), leerParadasHoy(), leerOperaPlanta()]);
  const x = extrusoras.find((e) => String(e.n) === n);
  if (!x) notFound();
  const f = x.fila;
  const placa = PLACAS[x.n];
  const carga = cargaPct(x);

  return (
    <>
      <p className="iot-migas"><Link href={BASE}>Planta</Link> › <span>Extrusora {x.n}</span></p>
      <div className="iot-titular">
        <h1>Extrusora {x.n} · soya</h1>
        <div className="iot-pestanas" role="tablist" aria-label="Extrusoras">
          {extrusoras.slice(0, 2).map((e) => (
            <Link key={e.equipo_id} href={`${BASE}/extrusora/${e.n}`} role="tab" aria-selected={e.n === x.n} className={e.n === x.n ? 'on' : ''}>Extrusora {e.n}</Link>
          ))}
        </div>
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
          <div><dt>Horómetro acumulado<Tag e="E1" /></dt><dd className="iot-n">{f ? horas(f.horas_total) : '—'}</dd></div>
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
        <section className="iot-p"><Dato titulo="Corriente promedio" e="E2" valor={f?.corriente_a} unidad="A" sub={placa ? `de ${placa.corrienteNominalA} A nominales` : undefined} /></section>
        <section className="iot-p"><Dato titulo="Tensión entre fases" e="E2" valor={f?.tension_v} unidad="V" sub={placa ? `red ${placa.tensionV} V 50 Hz` : undefined} /></section>
        <section className="iot-p"><Dato titulo="Energía hoy" e="E2" valor={null} unidad="kWh" /></section>
        <section className="iot-p"><Dato titulo="Producción" e="E4" falta="pesaje pendiente" valor={null} unidad="kg/h est." /></section>
        <section className="iot-p"><Dato titulo="Consumo específico" e="E4" valor={null} unidad="kWh/t" /></section>
        <section className="iot-p"><Dato titulo="Utilización de carga" e="E2" valor={carga} unidad="%" sub="normal 60–90 %" /></section>
      </div>

      <div className="iot-fila">
        <Pendiente titulo="Corriente trifásica" e="E2">Corriente por fase L1, L2 y L3, desbalance (alerta 5 %), factor de potencia y kVA, con el medidor de energía.</Pendiente>
        <section className="iot-p iot-pendiente" aria-label="Variador del alimentador">
          <div className="iot-lb">Variador del alimentador<Tag e="E2" /></div>
          {f?.variador_hz != null
            ? <div className="iot-n iot-m">{numero(f.variador_hz, 1)}<span className="iot-u">Hz</span></div>
            : <p className="iot-s">Pendiente E2. Estado, frecuencia real, consigna y corriente del variador, leídos por Modbus.</p>}
          <p className="iot-s">Solo lectura. El modo y la velocidad se cambian en el tablero, no desde esta pantalla.</p>
        </section>
      </div>

      <div className="iot-fila">
        <Pendiente titulo="Tendencia" e="E2">Carga, potencia, temperatura y alimentador, cada variable con su propia escala, en los últimos 30 min, 2 horas o el turno.</Pendiente>
        <Pendiente titulo="Disponibilidad del turno" e="E4">Disponibilidad, temperatura en banda y tiempo hasta régimen.</Pendiente>
      </div>

      <div className="iot-fila">
        <ListaParadas paradas={hoy.paradas.filter((p) => p.equipo_id === x.equipo_id)} motivos={hoy.motivos} puedeAsignar={operaPlanta}
          nombres={{ [x.equipo_id]: `Extrusora ${x.n}` }} leidoMs={hoy.leidoMs} error={hoy.error} titulo={`Paradas de hoy · Extrusora ${x.n}`} />
      </div>

      <div className="iot-fila">
        <section className="iot-p iot-ancho" aria-label="Mantenimiento preventivo">
          <div className="iot-lb">Mantenimiento preventivo · según horómetro<Tag e="E1" /></div>
          {f?.horas_total == null ? (
            <p className="iot-s">Se calcula con el horómetro del ESP32; aparecerá con su primera lectura.</p>
          ) : (
            <div className="iot-servicios">
              {SERVICIOS.map((s) => {
                const p = proximoServicio(f.horas_total, s.cadaH);
                if (!p) return null;
                return (
                  <div key={s.clave} className={`iot-servicio ${p.pronto ? 'iot-servicio-pronto' : ''}`}>
                    <div className="iot-entre">
                      <b>{s.nombre} · cada {numero(s.cadaH)} h</b>
                      {p.pronto && <span className="iot-chip iot-chip-media">◆ Próximo</span>}
                    </div>
                    <div className="iot-s">Próximo a las <b className="iot-n">{numero(p.proximoH)} h</b> · faltan <b className="iot-n">{numero(p.faltanH, 1)} h</b></div>
                    <div className="iot-barra" role="img" aria-label={`${p.avancePct} % del intervalo`}><div style={{ width: `${p.avancePct}%` }} /></div>
                  </div>
                );
              })}
              <p className="iot-s">Horómetro actual: {horas(f.horas_total)}. Cuenta desde que se instaló el ESP32; el aviso ◆ sale cuando falta el 10 % del intervalo.</p>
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
