import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { TONO } from '@/lib/resumenProduccion';
import {
  AGRUPAR, agrupar, bs, cuadro, decimal, hhParadas, lecturaSemana, POCOS, tonoHhT, totales,
  type Agrupar, type Celda, type ManoObra,
} from '@/lib/manoObra';
import { guardarAcuerdosSemana, marcarAcuerdoSemana } from './acciones';

export interface Acuerdo { id: string; orden: number; texto: string; cumplido: boolean | null }
export interface AcuerdosSemana { semana: string; puede_editar: boolean; actuales: Acuerdo[]; anteriores: Acuerdo[] }

const fechaCorta = (f: string) => {
  const d = new Date(`${f}T12:00:00Z`);
  return `${d.toLocaleDateString('es-BO', { weekday: 'short', timeZone: 'UTC' }).replace('.', '')} ${d.getUTCDate()}`;
};
const diaMes = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { day: 'numeric', month: 'short', timeZone: 'UTC' }).replace('.', '');
const toneladas = (kg: number) => (kg / 1000).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

function Valor({ hhT, meta }: { hhT: number | null; meta: number | null }) {
  const t = tonoHhT(hhT, meta);
  return <span className={`tb-tono-${t}`}>{t !== 'neutro' ? `${TONO[t].icono} ` : ''}{decimal(hhT)}</span>;
}

function CeldaCuadro({ c, meta }: { c: Celda | undefined; meta: number | null }) {
  if (!c || c.n === 0 || c.hhT === null) return <td className="mo-celda vacia">—</td>;
  const t = c.n < POCOS ? 'pocos' : tonoHhT(c.hhT, meta);
  return (
    <td className={`mo-celda ${t}`}>
      <strong>{decimal(c.hhT)}</strong>
      <small>({c.n}){c.n < POCOS ? ' pocos datos' : ''}</small>
    </td>
  );
}

/**
 * J4 · Reportes → Mano de obra (diseño Subframe «Jefe de turno J4 - Reportes (Mano de obra) escritorio», aprobado
 * 19-dic-2026): horas-hombre por tonelada y por bolsa, costo por tonelada (administración y gerencia), cuadro
 * equipo × horario, revisión del lunes con dos acuerdos, detalle y HH perdidas en paradas.
 */
export function PestanaManoObra({ datos, anterior, meta, ver, enlaceVer, lineaId, lineaNombre, acuerdos, hasta }: {
  datos: ManoObra; anterior: ManoObra | null; meta: number | null; ver: Agrupar; enlaceVer: (v: Agrupar) => string;
  lineaId: string; lineaNombre: string; acuerdos: AcuerdosSemana | null; hasta: string;
}) {
  const ve = datos.ve_costo;
  const tot = totales(datos.turnos, ve);
  const antes = anterior ? totales(anterior.turnos, ve) : null;
  const q = cuadro(datos.turnos);
  const lectura = lecturaSemana(q);
  const paradas = hhParadas(datos.turnos);
  const filas = agrupar(datos.turnos, ver, ve);
  const sinEquipo = tot.turnos - tot.contados;
  const maxParada = Math.max(1, ...paradas.filas.map((p) => p.hh));

  if (datos.turnos.length === 0) return <p className="vacio-catalogo">No hay turnos cerrados de {lineaNombre} en este período.</p>;

  return (
    <>
      <nav className="mo-ver" aria-label="Ver por">
        <span>Ver por</span>
        {AGRUPAR.map((a) => <Link key={a.id} href={enlaceVer(a.id)} aria-current={a.id === ver ? 'page' : undefined}>{a.texto}</Link>)}
        <small>HH = horas de cada persona presente (jefe incluido) · t = toneladas {datos.turnos.some((t) => t.estimado) ? 'asentadas en silos (estimado)' : 'envasadas'} · bolsas de 50 kg</small>
      </nav>

      {tot.contados === 0 ? (
        <p className="mensaje-aviso">Todavía no hay turnos con equipo registrado en este período: el indicador aparece cuando el jefe abre su turno con su equipo.</p>
      ) : null}

      <div className="rpp-indicadores">
        <div className="rpp-indicador mo-principal">
          <small>Horas-hombre por tonelada</small>
          <strong><Valor hhT={tot.hhT} meta={meta} /> HH/t</strong>
          <span>{meta ? `Meta ≤ ${decimal(meta)}` : 'Sin meta (Producción › Metas)'} · {decimal(tot.hh, 1)} HH ÷ {decimal(tot.t, 1)} t{antes?.hhT != null ? ` · período anterior ${decimal(antes.hhT)}` : ''}</span>
        </div>
        <div className="rpp-indicador">
          <small>HH por bolsa</small>
          <strong>{decimal(tot.hhBolsa, 3)} HH</strong>
          <span>{tot.minBolsa === null ? '—' : `${decimal(tot.minBolsa, 1)} min por bolsa`} · {tot.bolsas.toLocaleString('es-BO')} bolsas</span>
        </div>
        <div className="rpp-indicador">
          <small>Costo de mano de obra</small>
          {ve ? (
            <>
              <strong>{tot.costoT === null ? '—' : `${bs(tot.costoT)} / t`}</strong>
              <span>{bs(tot.costo)} en el período{tot.contados && !tot.costoCompleto ? ' · falta el costo por hora de alguna categoría' : ''}</span>
            </>
          ) : (
            <><strong>—</strong><span>Solo administración y gerencia</span></>
          )}
        </div>
        <div className="rpp-indicador">
          <small>Toneladas por hora efectiva</small>
          <strong>{tot.tHoraEfectiva === null ? '—' : `${decimal(tot.tHoraEfectiva)} t/h`}</strong>
          <span>{decimal(tot.turnoH, 1)} h de turno − {decimal(tot.paradasH, 1)} h de paradas</span>
        </div>
        <div className={`rpp-indicador${sinEquipo ? ' mo-aviso' : ''}`}>
          <small>Turnos contados</small>
          <strong>{tot.contados} de {tot.turnos}</strong>
          <span>{sinEquipo ? `${sinEquipo} sin equipo registrado: no entran en HH` : 'Todos con su equipo'}</span>
        </div>
      </div>

      <div className="mo-dos">
        <div className="tarjeta rpp-tarjeta">
          <div className="tb-dias-cab"><h2>Equipo × horario · HH por tonelada</h2><span>Verde = dentro de la meta · ámbar o rojo = arriba · (n.º de turnos)</span></div>
          {q.filas.length === 0 ? <p className="vacio-catalogo">Sin turnos con equipo en el período.</p> : (
            <div className="tabla-desplazable">
              <table className="rpp-tabla mo-cuadro">
                <thead><tr><th>Equipo · jefe</th>{q.horarios.map((h) => <th key={h.id} className="centro">{h.nombre} {h.inicio}–{h.fin}</th>)}<th className="num">Equipo</th></tr></thead>
                <tbody>
                  {q.filas.map((f) => (
                    <tr key={f.equipoId}>
                      <td><strong>{f.equipo}</strong><br /><small>{f.jefe ?? 'Sin jefe'}{f.personas ? ` · ${f.personas} personas` : ''}</small></td>
                      {q.horarios.map((h) => <CeldaCuadro key={h.id} c={f.celdas[h.id]} meta={meta} />)}
                      <td className="num fuerte"><Valor hhT={f.total.hhT} meta={meta} /></td>
                    </tr>
                  ))}
                </tbody>
                <tfoot><tr><td>Horario</td>{q.horarios.map((h) => <td key={h.id} className="centro"><Valor hhT={q.porHorario[h.id]?.hhT ?? null} meta={meta} /></td>)}<td className="num"><Valor hhT={q.total.hhT} meta={meta} /></td></tr></tfoot>
              </table>
            </div>
          )}
          <p className="mo-nota">Como los grupos rotan de horario, la fila «Horario» muestra el efecto del horario y la columna «Equipo» el del equipo. Con menos de {POCOS} turnos la celda sale gris (pocos datos).</p>
        </div>

        <div className="tarjeta mo-revision">
          <p className="mo-etiqueta">Revisión del lunes · semana del {acuerdos ? diaMes(acuerdos.semana) : diaMes(hasta)}</p>
          <ul className="mo-lectura">
            <li className="bien"><span>Mejor equipo</span><strong>{lectura.mejorEquipo ? `${lectura.mejorEquipo.nombre} · ${decimal(lectura.mejorEquipo.hhT)}` : '—'}</strong></li>
            <li className="bien"><span>Mejor horario</span><strong>{lectura.mejorHorario ? `${lectura.mejorHorario.nombre} · ${decimal(lectura.mejorHorario.hhT)}` : '—'}</strong></li>
            <li className="oro"><span>A revisar</span><strong>{lectura.revisar ? `${lectura.revisar.nombre} · ${decimal(lectura.revisar.hhT)}` : '—'}</strong></li>
            <li><span>Parada que más HH costó</span><strong>{paradas.filas[0] ? `${paradas.filas[0].motivo} · ${decimal(paradas.filas[0].hh, 1)} HH` : '—'}</strong></li>
          </ul>
          {acuerdos && (acuerdos.puede_editar ? (
            <FormularioAccion accion={guardarAcuerdosSemana.bind(null, lineaId, acuerdos.semana)} boton="Guardar acuerdos" clase="mo-acuerdos">
              {[1, 2].map((i) => (
                <label key={i}>Acuerdo {i}{i === 1 ? ' (máximo dos)' : ''}
                  <input name={`acuerdo_${i}`} maxLength={200} defaultValue={acuerdos.actuales.find((a) => a.orden === i)?.texto ?? ''}
                    placeholder={i === 1 ? 'Ej. Grupo 2: revisar el arranque de la Tarde con el supervisor' : 'Ej. Preparar mallas antes del cambio de clase'} autoComplete="off" />
                </label>
              ))}
              <small className="ayuda">Quedan guardados con la semana; el lunes siguiente se marca si se cumplieron.</small>
            </FormularioAccion>
          ) : (
            <ul className="mo-acuerdos-lista">
              {acuerdos.actuales.length === 0 ? <li>Sin acuerdos esta semana.</li> : acuerdos.actuales.map((a) => <li key={a.id}>{a.orden}. {a.texto}</li>)}
            </ul>
          ))}
          {acuerdos && acuerdos.anteriores.length > 0 && (
            <div className="mo-anteriores">
              <p className="mo-etiqueta gris">Semana anterior</p>
              {acuerdos.anteriores.map((a) => (
                <div key={a.id} className={`mo-anterior ${a.cumplido === true ? 'si' : a.cumplido === false ? 'no' : ''}`}>
                  <span>{a.cumplido === true ? '✓' : '○'} {a.texto} · {a.cumplido === true ? 'cumplido' : a.cumplido === false ? 'no se cumplió' : 'sin revisar'}</span>
                  {acuerdos.puede_editar && (
                    <span className="mo-marcar">
                      <FormularioAccion accion={marcarAcuerdoSemana.bind(null, a.id, true)} boton="Cumplido" claseBoton="boton secundario boton-chico">{null}</FormularioAccion>
                      <FormularioAccion accion={marcarAcuerdoSemana.bind(null, a.id, false)} boton="No" claseBoton="boton secundario boton-chico">{null}</FormularioAccion>
                    </span>
                  )}
                </div>
              ))}
            </div>
          )}
        </div>
      </div>

      <div className="mo-dos">
        <div className="tarjeta rpp-tarjeta">
          <div className="tb-dias-cab"><h2>Detalle por {AGRUPAR.find((a) => a.id === ver)?.texto.toLowerCase()}</h2><span>{ver === 'turno' ? 'Clic en el turno abre su ficha' : 'Solo cuentan los turnos con equipo'}</span></div>
          <div className="tabla-desplazable">
            <table className="rpp-tabla">
              <thead><tr>
                <th>{AGRUPAR.find((a) => a.id === ver)?.texto}</th>{ver !== 'equipo' && ver !== 'jefe' ? <th>{ver === 'turno' ? 'Equipo · jefe' : 'Turnos'}</th> : <th>Turnos</th>}
                <th className="num">HH</th><th className="num">t</th><th className="num">Bolsas</th><th className="num">HH/t</th><th className="num">min/bolsa</th>{ve && <th className="num">Bs/t</th>}
              </tr></thead>
              <tbody>
                {filas.map((f) => {
                  const sin = f.contados === 0;
                  return (
                    <tr key={f.clave} className={sin ? 'rpp-aviso' : undefined}>
                      <td className="fuerte">
                        {ver === 'turno' && f.turnoId ? <Link href={`/produccion/turnos/${f.turnoId}`}>{fechaCorta(f.etiqueta)} · {f.horario}</Link>
                          : ver === 'dia' ? fechaCorta(f.etiqueta) : ver === 'semana' ? `Semana del ${diaMes(f.clave)}` : f.etiqueta}
                        {(ver === 'equipo') && f.detalle ? <><br /><small>{f.detalle}</small></> : null}
                      </td>
                      <td>{ver === 'turno' ? (f.detalle ?? <small>Sin equipo registrado · no entra en HH/t</small>) : `${f.contados} de ${f.turnos}`}</td>
                      <td className="num">{sin ? '—' : decimal(f.hh, 1)}</td>
                      <td className="num">{sin ? '—' : toneladas(f.kg)}</td>
                      <td className="num">{sin ? '—' : f.bolsas.toLocaleString('es-BO')}</td>
                      <td className="num fuerte">{sin ? '—' : <Valor hhT={f.hhT} meta={meta} />}</td>
                      <td className="num">{sin ? '—' : decimal(f.minBolsa, 1)}</td>
                      {ve && <td className="num">{sin ? '—' : `${decimal(f.costoT)}${f.costoCompleto ? '' : ' *'}`}</td>}
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
          {ve && tot.contados > 0 && !tot.costoCompleto && <p className="mo-nota">* Falta el costo por hora de alguna categoría (Catálogos › Personal › Costo por hora): el costo sale bajo.</p>}
        </div>

        <div className="tarjeta rpp-tarjeta">
          <div className="tb-dias-cab"><h2>HH perdidas en paradas</h2><span>Minutos de parada × personas presentes</span></div>
          {paradas.filas.length === 0 ? <p className="vacio-catalogo">Sin paradas en los turnos con equipo.</p> : (
            <table className="rpp-tabla">
              <tbody>
                {paradas.filas.map((p) => (
                  <tr key={p.motivo}>
                    <td className="fuerte">{p.motivo}</td>
                    <td className="rpp-col-barra"><div className="tb-barra"><div className="oro" style={{ width: `${(p.hh * 100) / maxParada}%` }} /></div></td>
                    <td className="num fuerte">{decimal(p.hh, 1)} HH</td>
                  </tr>
                ))}
              </tbody>
              <tfoot><tr><td>Total</td><td /><td className="num">{decimal(paradas.total, 1)} HH{paradas.pctDeHh !== null ? ` · ${decimal(paradas.pctDeHh, 1)} %` : ''}</td></tr></tfoot>
            </table>
          )}
        </div>
      </div>
    </>
  );
}
