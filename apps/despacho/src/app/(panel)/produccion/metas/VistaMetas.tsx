import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import type { CambioMetas, LineaMetas } from '@/lib/metasProduccionServidor';
import { mejorSemana } from '@/lib/metasProduccion';
import { dec, leerMetas, type Metas, type ValoresMetas } from '@/lib/resumenProduccion';
import { guardarMetas } from './acciones';


const kgh = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg/h`;
const fecha = (iso: string) => new Date(iso).toLocaleDateString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric' });
const num = (n: number | null | undefined) => (n === null || n === undefined ? '' : Number(n).toLocaleString('es-BO', { maximumFractionDigits: 2 }));

const NOMBRES: Record<keyof ValoresMetas, string> = {
  disponibilidad_bien: 'disponibilidad bien', disponibilidad_bajo: 'disponibilidad bajo', calidad_bien: 'calidad bien', calidad_bajo: 'calidad bajo',
  capacidad_bien: 'producción bien', capacidad_bajo: 'producción bajo', capacidad_revisar: 'revisar kg/h', velocidad_meta: 'velocidad meta',
  factor_atencion: 'desvío atención', factor_bajo: 'desvío bajo', silo_atencion: 'silo atención', silo_bajo: 'silo bajo',
  hh_t_meta: 'HH por tonelada',
};

/** «disponibilidad bien 85 → 88» para el historial. */
function cambiosTexto(c: CambioMetas): string {
  const partes: string[] = [];
  for (const k of Object.keys(NOMBRES) as (keyof ValoresMetas)[]) {
    const a = c.antes?.[k] ?? null; const d = c.despues?.[k] ?? null;
    if (c.antes && a !== d) partes.push(`${NOMBRES[k]} ${a ?? '—'} → ${d ?? '—'}`);
  }
  if (c.capacidad_antes !== c.capacidad_despues) partes.push(`capacidad ${num(c.capacidad_antes)} → ${num(c.capacidad_despues)} kg/h`);
  return c.antes ? partes.join(' · ') || 'Sin cambios de valores' : 'Primeras metas propias de la línea';
}

function Campo({ id, k, v, editable, unidad = '%' }: { id: string; k: keyof ValoresMetas; v: number | null; editable: boolean; unidad?: string }) {
  if (!editable) return <span className="pm-valor">{v === null ? '—' : `${num(v)}${unidad ? ` ${unidad}` : ''}`}</span>;
  return (
    <span className="pm-campo">
      <input name={`${id}__${k}`} defaultValue={num(v)} inputMode="decimal" aria-label={NOMBRES[k]} />
      {unidad && <small>{unidad}</small>}
    </span>
  );
}

function Par({ id, m, b, editable, ta = '▲ desde', tb = '▼ bajo', ca = 'verde', unidad }: {
  id: string; m: [keyof ValoresMetas, number | null]; b?: [keyof ValoresMetas, number | null]; editable: boolean; ta?: string; tb?: string; ca?: string; unidad?: string;
}) {
  return (
    <div className="pm-par">
      <span className={`pm-etq ${ca}`}>{ta}</span><Campo id={id} k={m[0]} v={m[1]} editable={editable} unidad={unidad} />
      {b && <><span className="pm-etq rojo">{tb}</span><Campo id={id} k={b[0]} v={b[1]} editable={editable} unidad={unidad} /></>}
    </div>
  );
}

/** Campos que no aplican a la línea: se envían igual, con su valor, para que la meta quede completa. */
function Ocultos({ id, claves, m }: { id: string; claves: (keyof ValoresMetas)[]; m: ValoresMetas }) {
  return <>{claves.map((k) => <input key={k} type="hidden" name={`${id}__${k}`} defaultValue={num(m[k])} />)}</>;
}

const valores = (m: Metas): ValoresMetas => ({
  disponibilidad_bien: m.disponibilidad.bien, disponibilidad_bajo: m.disponibilidad.bajo, calidad_bien: m.calidad.bien, calidad_bajo: m.calidad.bajo,
  capacidad_bien: m.capacidad.bien, capacidad_bajo: m.capacidad.bajo, capacidad_revisar: m.capacidad.revisar, velocidad_meta: m.velocidad,
  factor_atencion: m.factorDesvio.atencion, factor_bajo: m.factorDesvio.bajo, silo_atencion: m.siloDias.atencion, silo_bajo: m.siloDias.bajo,
  hh_t_meta: m.hhT,
});

/** Metas y umbrales por línea (diseño Subframe «Producción v2 - Metas y umbrales por línea»). Sin datos de la base: se prueba aparte. */
export default function VistaMetas({ lineas, todas, velocidades, editable }: {
  lineas: LineaMetas[]; todas: LineaMetas[]; velocidades: Record<string, (number | null)[]>; editable: boolean;
}) {
  const velocidad = (l: LineaMetas, i: number) => velocidades[l.linea_id]?.[i] ?? null;
  const historial = todas.flatMap((l) => l.historial.map((h) => ({ ...h, linea: l.linea }))).sort((a, b) => b.en.localeCompare(a.en)).slice(0, 12);

  const columnas = lineas.map((l) => {
    const m = leerMetas(l.valores);
    const v = valores(m);
    const sem = mejorSemana([0, 1, 2, 3].map((i) => velocidad(l, i)));
    const ultima = velocidad(l, 0);
    return { l, m, v, sem, ultima };
  });

  const tabla = (
    <div className="tarjeta rpp-tarjeta">
      <div className="tabla-desplazable">
        <table className="rpp-tabla pm-tabla">
          <thead><tr><th>Indicador</th>{columnas.map(({ l }) => <th key={l.linea_id}>{l.linea}</th>)}<th>Cómo se lee</th></tr></thead>
          <tbody>
            <tr>
              <td className="pm-ind">Disponibilidad</td>
              {columnas.map(({ l, v }) => <td key={l.linea_id}><Par id={l.linea_id} m={['disponibilidad_bien', v.disponibilidad_bien]} b={['disponibilidad_bajo', v.disponibilidad_bajo]} editable={editable} /></td>)}
              <td className="pm-lee">Horas de marcha ÷ (horario − paradas planificadas)</td>
            </tr>
            <tr>
              <td className="pm-ind">Capacidad de la línea (kg/h)</td>
              {columnas.map(({ l, ultima }) => (
                <td key={l.linea_id}>
                  <div className="pm-par">
                    {editable && !l.capacidad_de_equipos
                      ? <span className={`pm-campo ancho${ultima && ultima > 1.05 ? ' alerta' : ''}`}><input name={`${l.linea_id}__capacidad`} defaultValue={num(l.capacidad_kg_h)} inputMode="decimal" aria-label="Capacidad kg/h" /></span>
                      : <span className="pm-valor">{l.capacidad_kg_h ? kgh(Number(l.capacidad_kg_h)) : '—'}</span>}
                    {l.capacidad_de_equipos
                      ? <small className="pm-nota">suma de las extrusoras (Catálogos → Equipos)</small>
                      : ultima && l.capacidad_kg_h ? <small className={`pm-nota${ultima > 1.05 ? ' oro' : ''}`}>{ultima > 1.05 ? '● ' : ''}Real 7 días ≈ {kgh(Number(l.capacidad_kg_h) * ultima)}</small> : null}
                  </div>
                  {(!editable || l.capacidad_de_equipos) && <input type="hidden" name={`${l.linea_id}__capacidad`} value="" />}
                </td>
              ))}
              <td className="pm-lee">Base del indicador principal. Si lo producido pasa «revisar», pide revisarla.</td>
            </tr>
            <tr>
              <td className="pm-ind">Producción frente a capacidad</td>
              {columnas.map(({ l, v }) => (
                <td key={l.linea_id}>
                  {l.estimado ? <><span className="pm-no">No aplica: producción estimada</span>{editable && <Ocultos id={l.linea_id} claves={['capacidad_bien', 'capacidad_bajo', 'capacidad_revisar']} m={v} />}</> : (
                    <div className="pm-par">
                      <Par id={l.linea_id} m={['capacidad_bien', v.capacidad_bien]} b={['capacidad_bajo', v.capacidad_bajo]} editable={editable} />
                      <span className="pm-etq oro">● revisar</span><Campo id={l.linea_id} k="capacidad_revisar" v={v.capacidad_revisar} editable={editable} />
                    </div>
                  )}
                </td>
              ))}
              <td className="pm-lee">Envasado ÷ (capacidad × horas de turno)</td>
            </tr>
            <tr>
              <td className="pm-ind">Velocidad (factor)</td>
              {columnas.map(({ l, v, sem }) => (
                <td key={l.linea_id}>
                  {l.estimado ? (
                    <>
                      <Par id={l.linea_id} m={['factor_atencion', v.factor_atencion]} b={['factor_bajo', v.factor_bajo]} editable={editable} ta="● desvío" tb="▼ desvío" ca="oro" />
                      {editable && <input type="hidden" name={`${l.linea_id}__velocidad_meta`} value="" />}
                    </>
                  ) : (
                    <div className="pm-par">
                      <span className="pm-etq">Meta</span>
                      {editable
                        ? <span className="pm-campo"><input name={`${l.linea_id}__velocidad_meta`} defaultValue={num(v.velocidad_meta)} placeholder="—" inputMode="decimal" aria-label="Velocidad meta" /></span>
                        : <span className="pm-valor">{v.velocidad_meta === null ? '—' : dec(v.velocidad_meta)}</span>}
                      <small className="pm-nota">{v.velocidad_meta === null
                        ? `Calibrando: mejor semana de 4 (va ${sem.conDatos} de 4${sem.mejor !== null ? ` · mejor ${dec(sem.mejor)}` : ''})`
                        : sem.mejor !== null ? `Mejor de las últimas 4 semanas: ${dec(sem.mejor)}` : ''}</small>
                      {editable && <Ocultos id={l.linea_id} claves={['factor_atencion', 'factor_bajo']} m={v} />}
                    </div>
                  )}
                </td>
              ))}
              <td className="pm-lee">Pesada: real ÷ meta. Harina: factor en uso contra el último real del corte.</td>
            </tr>
            <tr>
              <td className="pm-ind">Calidad</td>
              {columnas.map(({ l, v }) => (
                <td key={l.linea_id}>
                  <Par id={l.linea_id} m={['calidad_bien', v.calidad_bien]} b={['calidad_bajo', v.calidad_bajo]} editable={editable} />
                  {l.estimado && <small className="pm-nota">Solo con lote cerrado</small>}
                </td>
              ))}
              <td className="pm-lee">Conforme ÷ (conforme + reproceso + descarte)</td>
            </tr>
            <tr>
              <td className="pm-ind">Antigüedad en silo (días)</td>
              {columnas.map(({ l, v }) => (
                <td key={l.linea_id}>
                  {l.estimado
                    ? <Par id={l.linea_id} m={['silo_atencion', v.silo_atencion]} b={['silo_bajo', v.silo_bajo]} editable={editable} ta="● más de" tb="▼ más de" ca="oro" unidad="" />
                    : <><span className="pm-no">Sin silo de producto terminado</span>{editable && <Ocultos id={l.linea_id} claves={['silo_atencion', 'silo_bajo']} m={v} />}</>}
                  {editable && <input type="hidden" name="linea" value={l.linea_id} />}
                </td>
              ))}
              <td className="pm-lee">Días desde el lote más antiguo del silo</td>
            </tr>
            <tr>
              <td className="pm-ind">Horas-hombre por tonelada</td>
              {columnas.map(({ l, v }) => (
                <td key={l.linea_id}>
                  <div className="pm-par">
                    <span className="pm-etq verde">▲ hasta</span>
                    {editable
                      ? <span className="pm-campo"><input name={`${l.linea_id}__hh_t_meta`} defaultValue={num(v.hh_t_meta ?? null)} placeholder="—" inputMode="decimal" aria-label="Meta de horas-hombre por tonelada" /><small>HH/t</small></span>
                      : <span className="pm-valor">{v.hh_t_meta == null ? '—' : `${dec(v.hh_t_meta)} HH/t`}</span>}
                    <small className="pm-nota">{v.hh_t_meta == null ? 'Sin meta: fíjela cuando haya unas semanas de turnos con equipo' : 'Más de un 10 % arriba: ▼'}</small>
                  </div>
                </td>
              ))}
              <td className="pm-lee">Horas de las personas presentes ÷ toneladas (Reportes → Mano de obra)</td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
  );

  return (
    <section className="rp-pagina tb-pagina pm-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/produccion/tablero">Producción</Link> › <Link href="/produccion/tablero">Tablero</Link> › <span>Metas</span></p>
          <h1>Metas y umbrales por línea</h1>
          <p className="rp-bajada">Los fija gerencia. Cambian los semáforos del Tablero y de Reportes desde hoy; no reescriben el pasado.</p>
        </div>
        <div className="rp-acciones"><Link className="boton secundario" href="/produccion/tablero">Volver al tablero</Link></div>
      </div>

      {editable ? (
        <FormularioAccion accion={guardarMetas} boton="Guardar cambios" clase="pm-form">
          {tabla}
          <div className="pm-pie">
            <div className="tarjeta pm-motivo">
              <label>Motivo del cambio *
                <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej.: capacidad de Soya para leche medida en planta, 2.450 kg/h" />
              </label>
              <small className="ayuda">Pueden guardar gerencia y administración. Producción las ve sin editar.</small>
            </div>
            <Historial filas={historial} />
          </div>
        </FormularioAccion>
      ) : (
        <>
          {tabla}
          <div className="pm-pie">
            <div className="tarjeta pm-motivo"><p className="ayuda">Las metas las cambian gerencia o administración, con motivo. Usted las ve sin editar.</p></div>
            <Historial filas={historial} />
          </div>
        </>
      )}
    </section>
  );
}

function Historial({ filas }: { filas: (CambioMetas & { linea: string })[] }) {
  return (
    <div className="tarjeta rpp-tarjeta pm-historial">
      <div className="tb-dias-cab"><h2>Historial de cambios</h2></div>
      <ul>
        {filas.length === 0 && <li><span>—</span><span>Valores iniciales del plan v2 (todas las líneas)</span><span>Sistema</span></li>}
        {filas.map((h, i) => (
          <li key={i}>
            <span>{fecha(h.en)}</span>
            <span><strong>{h.linea}</strong> · {cambiosTexto(h)}<small>{h.motivo}</small></span>
            <span>{h.por ?? '—'}</span>
          </li>
        ))}
      </ul>
      <p className="ayuda">Cada cambio guarda: quién, cuándo, valor anterior, valor nuevo y motivo.</p>
    </div>
  );
}
