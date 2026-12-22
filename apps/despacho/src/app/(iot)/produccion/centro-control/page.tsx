import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { horaLaPaz, numero, PLACAS, vistaEstado, type ParadaIot } from '@/lib/centroControl';
import { leerCentro, leerParadasHoy, type Extrusora } from './leer';
import { ListaParadas, textoResumen } from './Paradas';
import { cargaPct, Dato, placaTexto, Tag } from './Piezas';
import { ChipEstado, DesdeVivo, MarchaHoy } from './Vivo';

export const dynamic = 'force-dynamic';

const BASE = '/produccion/centro-control';

/**
 * Pantalla 1 · Planta (diseño aprobado): las dos extrusoras lado a lado. Con E1 se ven estado, tiempo en el estado,
 * horas de marcha de hoy y arranques en vivo; lo de E2 a E4 aparece en su lugar con «— sin dato» y su etiqueta.
 */
export default async function PaginaPlanta() {
  const [{ extrusoras, leidoMs }, hoy] = await Promise.all([leerCentro(), leerParadasHoy()]);
  const nombres = Object.fromEntries(extrusoras.map((x) => [x.equipo_id, `Extrusora ${x.n}`]));
  // En marcha sin turno abierto en su línea: no hay comparación de paradas ni producción del turno (auditoría 20-dic).
  const sinTurno = extrusoras.filter((x) => {
    if (!x.fila || vistaEstado(x.fila).clave !== 'operando') return false;
    const linea = hoy.equipos.find((e) => e.equipo_id === x.equipo_id)?.linea_id;
    return !!linea && !hoy.turnos.some((t) => t.linea_id === linea && t.cerrado_en == null);
  });
  return (
    <>
      <AvisoLectura />
      <div className="iot-titular">
        <h1>Planta · Línea de extrusión de soya</h1>
        <span className="iot-s">Dos extrusoras lado a lado. Tocar una tarjeta abre su pantalla completa.</span>
      </div>
      {sinTurno.length > 0 && (
        <section className="iot-p iot-aviso-turno" role="status" aria-label="En marcha sin turno abierto">
          <b>◆ {sinTurno.map((x) => `Extrusora ${x.n}`).join(' y ')} en marcha sin turno abierto</b>
          <p className="iot-s">Sin turno abierto no hay comparación de paradas ni producción del turno. El jefe de turno lo abre en el módulo Turno.</p>
        </section>
      )}
      {extrusoras.length === 0 ? (
        <div className="iot-p">No hay extrusoras activas en el catálogo de equipos de planta.</div>
      ) : (
        <div className="iot-fila">
          {extrusoras.map((x) => <Tarjeta key={x.equipo_id} x={x} leidoMs={leidoMs} abierta={hoy.paradas.find((p) => p.equipo_id === x.equipo_id && !p.fin)} />)}
        </div>
      )}
      <div className="iot-fila">
        <section className="iot-p iot-ancho" aria-label="Carga del motor, últimas 8 horas">
          <div className="iot-lb">Carga del motor · últimas 8 h<Tag e="E2" /></div>
          <div className="iot-grafico-vacio">— sin dato · la curva de carga de las dos extrusoras llega con el medidor de energía (E2)</div>
        </section>
        <section className="iot-p iot-angosto" aria-label="Turno en curso">
          <div className="iot-lb">Turno en curso<Tag e="E4" /></div>
          <table className="iot-tabla">
            <thead>
              <tr><th scope="col"><span className="iot-oculto">Dato</span></th>{extrusoras.slice(0, 2).map((x) => <th key={x.equipo_id} scope="col" className="iot-der">Extrusora {x.n}</th>)}</tr>
            </thead>
            <tbody>
              <tr>
                <th scope="row">Horas en marcha hoy <Tag e="E1" /></th>
                {extrusoras.slice(0, 2).map((x) => <td key={x.equipo_id} className="iot-n iot-der">{x.fila ? <MarchaHoy fila={x.fila} leidoMs={leidoMs} /> : '—'}</td>)}
              </tr>
              <tr>
                <th scope="row">Paradas hoy <Tag e="E1" /></th>
                {extrusoras.slice(0, 2).map((x) => <td key={x.equipo_id} className="iot-n iot-der"><a href="#paradas">{textoResumen(hoy.paradas, x.equipo_id, hoy.leidoMs)}</a></td>)}
              </tr>
              {['Producción estimada', 'Energía', 'kWh por tonelada'].map((r) => (
                <tr key={r}><th scope="row">{r}</th>{extrusoras.slice(0, 2).map((x) => <td key={x.equipo_id} className="iot-der iot-vacio">—</td>)}</tr>
              ))}
            </tbody>
          </table>
          <div className="iot-s">Paradas de 1 minuto o más que marcó el ESP32 hoy. Producción y energía llegan con E4 (y la energía con E2).</div>
        </section>
      </div>
      <div className="iot-fila">
        <ListaParadas filas={hoy.filas} totales={hoy.totales} nombres={nombres} error={hoy.error} cortes={hoy.cortes} leidoMs={hoy.leidoMs} />
      </div>
    </>
  );
}

function Tarjeta({ x, leidoMs, abierta }: { x: Extrusora; leidoMs: number; abierta?: ParadaIot }) {
  const f = x.fila;
  const inom = PLACAS[x.n]?.corrienteNominalA;
  const carga = cargaPct(x);
  // Falla o parada solo con conexión: sin envíos recientes el último estado ya puede no ser cierto.
  const vista = f ? vistaEstado(f).clave : null;
  const parada = vista === 'falla' || vista === 'detenida';
  return (
    <section className={`iot-p iot-tarjeta ${vista === 'falla' ? 'iot-tarjeta-falla' : ''} ${f ? '' : 'iot-tarjeta-sin'}`} aria-label={x.nombre}>
      <div className="iot-tarjeta-cabeza">
        <Link href={`${BASE}/extrusora/${x.n}`} className="iot-tarjeta-nombre">Extrusora {x.n}</Link>
        <span className="iot-s">{placaTexto(x)}</span>
        <span className="iot-empuje" />
        {f ? <ChipEstado fila={f} leidoMs={leidoMs} /> : <span className="iot-chip iot-chip-sin-datos">○ Sin ESP32</span>}
        <Tag e="E1" />
      </div>
      {f ? (
        <div className="iot-s iot-desde"><DesdeVivo fila={f} leidoMs={leidoMs} /></div>
      ) : (
        <div className="iot-s iot-desde">Todavía no tiene su ESP32 dado de alta{PLACAS[x.n] ? ` (${PLACAS[x.n]!.codigo})` : ''}. Sus datos aparecerán aquí en cuanto envíe.</div>
      )}
      <div className="iot-rejilla3">
        <Dato titulo="Temperatura salida" e="E3" valor={f?.temperatura_c} unidad="°C" decimales={1} sub="banda 135–150 °C" />
        <Dato titulo="Carga del motor" e="E2" valor={carga} unidad="% In" sub={f?.corriente_a != null && inom ? `${numero(f.corriente_a)} A de ${inom} A` : undefined} />
        <Dato titulo="Potencia" e="E2" valor={f?.potencia_actual_kw} unidad="kW" sub={x.potencia_kw != null ? `motor de ${numero(x.potencia_kw)} kW` : undefined} />
        <Dato titulo="Alimentador" e="E2" valor={f?.variador_hz} unidad="Hz" decimales={1} grande={false} />
        <Dato titulo="Producción" e="E4" falta="pesaje pendiente" valor={null} unidad="kg/h est." grande={false} />
        <Dato titulo="Energía" e="E4" valor={null} unidad="kWh/t" grande={false} />
      </div>
      {carga != null && (
        <div>
          <div className="iot-s iot-entre"><span>Carga 0–120 % · zona normal 60–90 %</span><span>100 % · 110 %</span></div>
          <div className="iot-barra-carga">
            <div className="iot-zona" /><div className="iot-valor" style={{ width: `${Math.min(100, (carga / 120) * 100)}%` }} />
            <div className="iot-marca" style={{ left: '83.3%' }} /><div className="iot-marca" style={{ left: '91.7%' }} />
          </div>
        </div>
      )}
      {parada && (
        <div className="iot-motivo">
          <div className="iot-lb">Parada en curso<Tag e="E1" /></div>
          {abierta ? (
            <div className="iot-s">
              Parada desde las {horaLaPaz(abierta.inicio)}. El jefe de turno la anota en el módulo Turno.{' '}
              <a href="#paradas">Ver paradas de hoy</a>
            </div>
          ) : (
            <div className="iot-s">Cuando la parada llegue a 1 minuto aparecerá en <a href="#paradas">Paradas de hoy</a>.</div>
          )}
        </div>
      )}
      <div className="iot-kpis">
        <span>Horas de marcha hoy <b className="iot-n">{f ? <MarchaHoy fila={f} leidoMs={leidoMs} /> : '—'}</b><Tag e="E1" /></span>
        <span>Arranques hoy <b className="iot-n">{f?.arranquesHoy ?? '—'}</b><Tag e="E1" /></span>
        <span>Disponibilidad turno <b className="iot-n iot-vacio">—</b><Tag e="E4" /></span>
        <span>Estabilidad <b className="iot-n iot-vacio">—</b><Tag e="E2" /></span>
        <span>Desbalance I <b className="iot-n iot-vacio">—</b><Tag e="E2" /></span>
      </div>
    </section>
  );
}
