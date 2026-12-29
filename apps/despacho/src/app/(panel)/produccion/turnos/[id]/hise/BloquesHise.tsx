import { randomUUID } from 'node:crypto';
import Link from 'next/link';
import { textoPropio, type LotePropio } from '@/lib/calidadSalidas';
import ConciliacionHis from '@/componentes/ConciliacionHis';
import LotesHis from '@/componentes/LotesHis';
import FormularioAccion from '@/componentes/FormularioAccion';
import DeclaracionHisExt from '@/app/planta/DeclaracionHisExt';
import { guardarAvance } from '@/app/planta/accionesRevision';
import RespaldosHisExt from '@/app/planta/RespaldosHisExt';
import ResolverExcepcion from '@/app/planta/ResolverExcepcion';
import { anularConstanciaHisExt, dictaminarHisExt, incidenciaHisExt } from '@/app/planta/accionesHisExt';
import { dictamenHis, sinDictamen } from '@/lib/dictamenHis';
import { fechaHoraBo } from '@/lib/fechas';
import { minutosTexto, type EstimadoTurno } from '@/lib/estimado';
import { textoExcepcionHis, TIPO_INCIDENCIA } from '@/lib/hisExt';
import { avisoHoras, type MaximosTurno } from '@/lib/previaCorreccion';
import ParadasIncompletas from './ParadasIncompletas';
import {
  borradorHis, detalleMatematico, ESTADO_OBSERVACION, faltaMetodo, hisSinRespaldo, hisSinRespuesta, justificacionSilo, kg1, metodoConsumo, participacion, pendienteHis, silosSobreCapacidad, TEXTO_BALANCE,
  type BalanceHise, type FilaEquipo, type Observacion, type PasoExistencia, type RevisionHise,
} from '@/lib/revisionHise';
import { horaConDia } from '@/lib/turnos';
import FormMetodo from './FormMetodo';
import './hise.css';

const n1 = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 });
const horas = (h: number | null) => (h == null ? 'Sin anotar' : `${Number(h).toLocaleString('es-BO', { maximumFractionDigits: 2 })} h`);
const dia = (f: string) => `${f.slice(8, 10)}/${f.slice(5, 7)}`;

/** A · Los datos del turno y, en una frase, qué falta y qué hacer. */
export function EncabezadoHise({ datos, aviso, pendientes, enlace }: {
  datos: { etiqueta: string; valor: string }[]; aviso: { tono: 'rojo' | 'ambar' | 'verde'; titulo: string; accion: string } | null; pendientes: number; enlace: { href: string; texto: string } | null;
}) {
  return (
    <div className="hs-encabezado">
      <dl className="hs-datos">
        {datos.map((d) => <div key={d.etiqueta}><dt>{d.etiqueta}</dt><dd>{d.valor}</dd></div>)}
        <div className={pendientes ? 'hs-pend' : undefined}><dt>Observaciones pendientes</dt><dd><a href="#observaciones">{pendientes}</a></dd></div>
      </dl>
      {aviso && (
        <div role={aviso.tono === 'rojo' ? 'alert' : 'status'} className={`rv-alerta ${aviso.tono}`}>
          <strong>{aviso.titulo}</strong><p>{aviso.accion}</p>
          {enlace && <Link href={enlace.href} className="boton no-imprimir">{enlace.texto}</Link>}
        </div>
      )}
    </div>
  );
}

/** B · Cada extrusora con lo declarado, lo que cuenta y lo que se estima. Las dos reciben la misma mezcla. */
export function ExtrusorasHise({ equipos, fecha, duracion, maximos = null, turnoId = '', edita = false, children }: { equipos: FilaEquipo[]; turnoId?: string; /** Puede completar la hora de una parada. */ edita?: boolean; fecha: string; duracion: string; /** Tiempo posible de cada una. null: la base todavía no lo calcula. */ maximos?: MaximosTurno | null; children?: React.ReactNode }) {
  if (!equipos.length) return null;
  return (
    <section className="rv-tarjeta" id="extrusoras" aria-labelledby="hs-b">
      <div className="rv-tarjeta-cabeza"><h3 id="hs-b">Extrusoras</h3><span className="rv-nota">Turno de {duracion} · las dos reciben la misma mezcla</span></div>
      {maximos && <ParadasIncompletas turnoId={turnoId} paradas={maximos.incompletas} edita={edita} />}
      <div className="hs-equipos">
        {equipos.map((q) => { const m = maximos?.equipos.find((x) => x.equipo_id === q.id), aviso = m ? avisoHoras(m) : null, paradas = m ? Number(m.paradas_min) : q.paradasMin; return (
          <article key={q.id} className="hs-equipo">
            <header><h4>{q.nombre}</h4><span className={`rv-insignia ${q.categoria === 'medida' ? 'verde' : q.categoria === 'estimada' ? 'ambar' : 'gris'}`}>{q.fuente}</span></header>
            <dl>
              <div><dt>Arranque</dt><dd>{q.arranque ? horaConDia(q.arranque, fecha) : 'Sin anotar'}</dd></div>
              <div><dt>Parada</dt><dd>{q.parada ? horaConDia(q.parada, fecha) : 'Sin anotar'}</dd></div>
              <div><dt>Horas declaradas</dt><dd>{horas(q.declaradasH)}</dd></div>
              <div><dt>Horas efectivas</dt><dd>{q.efectivasH == null ? 'Sin registro' : horas(q.efectivasH)}{m && !m.definitivo && q.efectivasH != null && <small>por comprobar</small>}</dd></div>
              <div><dt>Paradas</dt><dd>{paradas > 0 ? minutosTexto(paradas) : 'Sin paradas'}</dd></div>
              {m && <div><dt>Tiempo posible{m.definitivo ? '' : ' (provisional)'}</dt><dd className={aviso?.tono === 'rojo' ? 'rojo' : undefined}>{horas(m.maximo_h)}<small>{horas(m.tramo_h)}{paradas > 0 ? ` menos ${paradas} min` : ' sin paradas'}</small></dd></div>}
              <div><dt>Horómetro</dt><dd className="hs-suave">{q.medicion}</dd></div>
              <div><dt>Capacidad nominal</dt><dd>{kg1(q.capacidadKgH)}/h</dd></div>
              <div><dt>Factor</dt><dd>{q.factor.toLocaleString('es-BO', { minimumFractionDigits: 2 })}</dd></div>
              <div><dt>Producción estimada{m && !m.definitivo ? ' (provisional)' : ''}</dt><dd><strong>{kg1(q.kg)}</strong></dd></div>
              <div><dt>Energía {q.energiaMedida ? 'medida' : 'calculada'}</dt><dd>{q.kwh == null ? 'Sin dato' : `${n1(q.kwh)} kWh`}</dd></div>
              <div><dt>Consumo específico</dt><dd>{q.kwhT == null ? 'Sin dato' : `${n1(q.kwhT)} kWh/t`}</dd></div>
            </dl>
            {aviso && <p className={`rv-alerta-linea ${aviso.tono}`}>{aviso.texto}</p>}
            {m && Number(m.sin_hora_min) > 0 && <p className="rv-nota">{m.sin_hora_min} min de paradas no tienen hora: se restan completos porque no se sabe si coinciden con otra.</p>}
            {q.registradoPor && <p className="rv-nota">Anotó {q.registradoPor}</p>}
          </article>); })}
      </div>
      <p className="rv-nota">{maximos ? 'Las horas anotadas ya son en marcha: las paradas solo limitan cuántas caben, no se vuelven a restar. ' : ''}Producción = horas efectivas × capacidad × factor. Es una estimación hasta contar el silo.</p>
      {children}
    </section>
  );
}

/** C · Un renglón por ingrediente registrado, más lo que falta declarar. */
export function ConsumosHise({ v, turnoId, fecha }: { v: RevisionHise; turnoId: string; fecha: string }) {
  const pend = pendienteHis(v);
  const edita = v.opera && !v.rechaza;
  const total = v.consumos.reduce((s, c) => s + Number(c.kg), 0);
  return (
    <section className="rv-tarjeta hs-contenedor" id="consumos" aria-labelledby="hs-c">
      <div className="rv-tarjeta-cabeza"><h3 id="hs-c">Consumos de la mezcla</h3><span className={`rv-insignia ${pend > 0 ? 'ambar' : 'verde'}`}>{pend > 0 ? 'Incompletos' : 'Completos'}</span></div>
      <table className="hs-tabla">
        <thead><tr><th scope="col">Ingrediente</th><th scope="col">Origen</th><th scope="col">Lote</th><th scope="col" className="num">Cantidad</th><th scope="col">Unidad</th><th scope="col">Cómo se conoce</th><th scope="col" className="num">Participación</th><th scope="col">Estado</th><th scope="col">Acción</th></tr></thead>
        <tbody>
          {v.consumos.map((c) => {
            const m = metodoConsumo(c), p = participacion(v, c.kg);
            return (
              <tr key={c.id}>
                <th scope="row" data-etiqueta="Ingrediente">{c.producto ?? 'Producto sin identificar'}<small>{horaConDia(c.registrado_en, fecha)}{c.registrado_por ? ` · ${c.registrado_por}` : ''}</small></th>
                <td data-etiqueta="Origen">{c.silo ?? 'Sin ubicación'}</td>
                <td data-etiqueta="Lote">{c.lotes.length ? c.lotes.join(', ') : 'Sin lote'}</td>
                <td data-etiqueta="Cantidad" className="num">{n1(c.kg)}</td>
                <td data-etiqueta="Unidad">kg</td>
                <td data-etiqueta="Cómo se conoce">{m.texto}{m.detalle && <small>{m.detalle}</small>}</td>
                <td data-etiqueta="Participación" className="num">{p == null ? '—' : `${n1(p)} %`}</td>
                <td data-etiqueta="Estado"><span className={`rv-insignia ${m.estado.clase || 'gris'}`}>{m.estado.texto}</span></td>
                <td data-etiqueta="Acción" className="hs-accion no-imprimir">
                  {c.calculada ? <span className="hs-suave">Se recalcula sola</span> : (<>
                    {edita && (
                      <details className="hs-menu"><summary>{faltaMetodo(c) ? 'Indicar método' : 'Cambiar método'}</summary>
                        <div className="hs-caja"><FormMetodo turnoId={turnoId} eventoId={c.id} kg={kg1(c.kg)} actual={c.metodo} /></div></details>
                    )}
                    <Link href={`/produccion/turnos/${turnoId}?pestana=registrado`}>{edita ? 'Corregir cantidad' : 'Ver registro'}</Link>
                  </>)}
                </td>
              </tr>
            );
          })}
          {pend > 0 && (
            <tr className="hs-falta">
              <th scope="row" data-etiqueta="Ingrediente">HIS-EXT<small>Grano partido y rechazo electrónico</small></th>
              <td data-etiqueta="Origen">{v.his_ext?.silo ?? 'Sin ubicación'}</td><td data-etiqueta="Lote">Por declarar</td>
              <td data-etiqueta="Cantidad" className="num">Hasta {n1(pend)}</td><td data-etiqueta="Unidad">kg</td><td data-etiqueta="Cómo se conoce">Pendiente de declaración</td>
              <td data-etiqueta="Participación" className="num">—</td><td data-etiqueta="Estado"><span className="rv-insignia rojo">{hisSinRespaldo(v) ? 'Sin respaldo' : 'Pendiente'}</span></td>
              <td data-etiqueta="Acción" className="hs-accion no-imprimir"><a href="#his-ext">{edita ? 'Declarar' : 'Ver qué falta'}</a></td>
            </tr>
          )}
        </tbody>
        <tfoot><tr><th scope="row" colSpan={3}>Materia prima registrada</th><td className="num">{n1(total)}</td><td>kg</td><td colSpan={4}>{pend > 0 ? `Falta declarar hasta ${kg1(pend)}: la participación se calcula al completarse` : 'Suma de los consumos vigentes'}</td></tr></tfoot>
      </table>
    </section>
  );
}

/** Lotes de HIS-EXT del turno que puede dictaminar quien está autorizado para Calidad. */
export const lotesPorDictaminar = (v: RevisionHise) => (v.his_ext?.dictamina ? [...new Map([...(v.his_ext.usado ?? []), ...(v.his_ext.fondo ?? [])].filter((l) => l.lote_id).map((l) => [l.lote_id!, l])).values()] : []);

/** D · Declarar HIS-EXT, o pedir a quien puede el dato exacto que falta. */
export function HisExtHise({ v, turnoId, devolver, jefe, propios }: { v: RevisionHise; turnoId: string; devolver: { href: string } | null; jefe: string | null; /** Lotes en los que trabajó quien mira: no los dictamina. */ propios: Map<string, LotePropio> }) {
  const h = v.his_ext;
  if (!v.his_ext_por_registro || !h) return null;
  const pend = pendienteHis(v), registrado = Number(h.registrado_kg ?? 0), silo = h.silo ?? 'HIS-EXT';
  const compartido = pend > 0 && ((v.conciliacion?.turnos.length ?? 0) > 1 || Number(h.saldo_kg ?? 0) < pend);
  const vigente = v.constancias.find((c) => !c.anulado_en) ?? null, anuladas = v.constancias.filter((c) => c.anulado_en);
  const edita = v.opera && !v.rechaza, sin = v.avances.find((a) => a.clave === 'his_ext' && a.estado === 'sin_respaldo');
  const responde = hisSinRespuesta(v), falta = pend > 0 || responde, x = falta ? h.entrega?.excepcion : null, conIncidencia = !!h.incidencias?.some((i) => i.datos.declara);
  const lotesHis = lotesPorDictaminar(v), porDictaminar = lotesHis.filter((l) => !propios.has(l.lote_id!)), suyos = lotesHis.filter((l) => propios.has(l.lote_id!));
  const estado = pend > 0 ? { texto: hisSinRespaldo(v) ? 'Sin respaldo' : 'Por declarar', clase: 'rojo' } : vigente ? { texto: 'Declarado', clase: 'verde' } : registrado > 0 ? { texto: 'Declarado', clase: 'verde' } : conIncidencia ? { texto: 'Con incidencia', clase: 'ambar' } : responde ? { texto: 'Falta responder', clase: 'rojo' } : { texto: 'Sin saldo por declarar', clase: 'gris' };
  return (
    <section className={`rv-tarjeta hs-his${falta ? ' pendiente' : ''}`} id="his-ext" aria-labelledby="hs-d">
      <div className="rv-tarjeta-cabeza"><h3 id="hs-d">Declaración de HIS-EXT</h3><span className={`rv-insignia ${estado.clase}`}>{estado.texto}</span></div>
      {pend > 0 && <p>Para producir lo estimado faltan <strong>{kg1(pend)}</strong> de grano que pudieron salir de {silo}, donde quedan {kg1(Number(h.saldo_kg ?? 0))}. No se tomó como cero, ni como soya, ni se descontó.</p>}
      {responde && <p>En libros {silo} no tiene saldo para este turno. Falta decir <strong>si se usó o no</strong>: si se usó sin figurar en libros, se anota la incidencia; no se registra ningún consumo.</p>}
      {compartido && v.conciliacion && <ConciliacionHis c={v.conciliacion} turnoId={turnoId} />}
      {hisSinRespaldo(v) && sin && <p className="rv-alerta-linea rojo">Sin respaldo, según {sin.por ?? 'quien revisó'}: «{sin.nota}». Se resuelve al aparecer el dato o al estimarlo con fundamento.</p>}
      {vigente && <p>{Number(vigente.registrado_kg) > 0 ? <>Se usaron <strong>{kg1(vigente.registrado_kg)}</strong>.</> : <strong>No se usó HIS-EXT en este turno.</strong>} {vigente.nota ? `«${vigente.nota}». ` : ''}<span className="hs-suave">{vigente.por ?? 'Planta'}, {fechaHoraBo(vigente.en)}</span></p>}
      {(h.usado?.length ?? 0) > 0 && <LotesHis lotes={h.usado!} titulo="Lotes que usó este turno" />}
      {sinDictamen(h.usado).length > 0 && <p className="rv-alerta-linea ambar">{sinDictamen(h.usado).map((l) => l.lote).join(', ')}: {sinDictamen(h.usado).every((l) => l.posterior) ? 'Calidad decidió después de que se usó.' : 'se usó sin que Calidad lo revisara antes.'} Queda a la vista aunque el lote se libere después.</p>}
      {!vigente && registrado > 0 && <p>Declarado hasta ahora: <strong>{kg1(registrado)}</strong>.</p>}
      <RespaldosHisExt turnoId={turnoId} r={h.respaldo} aviso="rv-alerta-linea ambar" />
      {falta && edita && <DeclaracionHisExt turnoId={turnoId} uid={randomUUID()} silo={silo} saldoKg={Number(h.saldo_kg ?? 0)} registradoKg={registrado} avanza={v.avanza} borrador={borradorHis(v)} />}
      {falta && !edita && (
        <div className="hs-pedir">
          <p><strong>{v.opera && v.rechaza ? v.rechaza : 'Su perfil consulta, no declara consumos.'}</strong> {devolver ? `Devuelva el turno a ${jefe ?? 'su jefe'}: el pedido ya lleva el dato exacto.` : `Producción debe devolver el turno a ${jefe ?? 'su jefe'} para que declare el HIS-EXT de ${silo}.`}</p>
          {devolver && <Link href={devolver.href} className="boton no-imprimir">Devolver con el pedido escrito</Link>}
        </div>
      )}
      {x && (() => { const t = textoExcepcionHis(x, fechaHoraBo); return <p className={`rv-alerta-linea ${t.tono === 'rojo' ? 'rojo' : 'ambar'}`}><strong>{t.titulo}</strong> {t.detalle}</p>; })()}
      {x?.estado === 'solicitada' && h.entrega?.autoriza && <ResolverExcepcion turnoId={turnoId} x={x} puede />}
      {pend > 0 && v.avanza && !hisSinRespaldo(v) && (
        <details className="rv-ayuda no-imprimir"><summary>No hay ningún respaldo de lo que se usó</summary>
          <FormularioAccion accion={guardarAvance.bind(null, turnoId, 'his_ext', 'sin_respaldo')} boton="Marcar sin respaldo" claseBoton="boton secundario" clase="hs-form">
            <p>Deja constancia del dato histórico que no existe. No registra kilos y el turno sigue sin poder aprobarse.</p>
            <input type="hidden" name="uid" value={randomUUID()} />
            <label>Qué se buscó y con quién se consultó *<textarea name="nota" rows={2} required minLength={10} maxLength={500} /></label>
          </FormularioAccion></details>
      )}
      {(h.incidencias?.length ?? 0) > 0 && <ul className="hs-lista">{h.incidencias!.map((i) => <li key={i.id}><strong>{TIPO_INCIDENCIA[i.datos.tipo] ?? 'Incidencia'}</strong>{i.datos.lote ? ` · lote ${i.datos.lote}${i.datos.dictamen ? ` (entonces, ${dictamenHis({ dictamen: i.datos.dictamen, estado: i.datos.estado_lote }).corto})` : ''}` : ''}{i.datos.kg ? ` · ${kg1(i.datos.kg)}` : ''}: «{i.nota}» {i.por ?? 'Planta'}, {fechaHoraBo(i.en)}{i.responsable ? `. Lo ve ${i.responsable}` : ''}</li>)}</ul>}
      {h.incidencias && v.opera && (
        <details className="rv-ayuda no-imprimir"><summary>{responde && edita ? 'Se usó y no figura en libros: declarar con una incidencia' : 'Anotar una incidencia de HIS-EXT'}</summary>
          <FormularioAccion accion={incidenciaHisExt.bind(null, turnoId, responde && edita)} boton="Anotar incidencia" claseBoton="boton secundario" clase="hs-form">
            <p>{responde && edita ? 'Responde por el turno sin descontar kilos. Quien apruebe tiene que escribir su motivo.' : 'Sirve también en un turno aprobado. No mueve existencias, no cambia el lote y no se borra. El dictamen lo da Calidad.'}</p>
            <input type="hidden" name="uid" value={randomUUID()} />
            <div className="hs-par"><label>Qué ocurrió *<select name="tipo" required defaultValue={responde ? 'sin_saldo' : sinDictamen(h.usado).length ? 'sin_dictamen' : 'otro'}>{Object.entries(TIPO_INCIDENCIA).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
              <label>Lote<input name="lote" maxLength={40} autoComplete="off" defaultValue={sinDictamen(h.usado)[0]?.lote ?? ''} /></label>
              <label>Kilos, si se conocen<input name="kg" inputMode="decimal" maxLength={9} autoComplete="off" /></label><label>Quién lo resuelve<input name="responsable" maxLength={80} autoComplete="off" /></label></div>
            <label>Descripción *<textarea name="nota" rows={2} required minLength={20} maxLength={500} /></label>
          </FormularioAccion></details>
      )}
      {suyos.map((l) => <p key={l.lote_id} className="rv-alerta-linea ambar no-imprimir"><strong>{l.lote}:</strong> {textoPropio(propios.get(l.lote_id!)!, 'dictaminar')}</p>)}
      {porDictaminar.length > 0 && (
        <details className="rv-ayuda no-imprimir"><summary>Dictamen de Calidad de un lote de HIS-EXT</summary>
          <FormularioAccion accion={dictaminarHisExt.bind(null, turnoId)} boton="Guardar dictamen" claseBoton="boton secundario" clase="hs-form">
            <p>Su cuenta está autorizada para Calidad y el dictamen queda con su nombre. «Apto» libera el lote; «No apto» lo retiene. Ninguno mueve kilos.</p>
            <input type="hidden" name="uid" value={randomUUID()} />
            <div className="hs-par"><label>Lote *<select name="lote" required defaultValue={porDictaminar[0]!.lote_id}>{porDictaminar.map((l) => <option key={l.lote_id} value={l.lote_id}>{l.lote} ({dictamenHis(l).corto})</option>)}</select></label>
              <label>Dictamen *<select name="decision" required defaultValue=""><option value="" disabled>Elija</option><option value="apto">Apto</option><option value="no_apto">No apto</option></select></label></div>
            <label>En qué se basa *<textarea name="nota" rows={2} required minLength={10} maxLength={300} /></label>
          </FormularioAccion></details>
      )}
      {vigente && edita && (
        <details className="rv-ayuda no-imprimir"><summary>Corregir la declaración</summary>
          <FormularioAccion accion={anularConstanciaHisExt.bind(null, turnoId)} boton="Anular constancia" claseBoton="boton secundario" clase="hs-form"
            confirmar="La soya calculada vuelve a su silo hasta que se declare de nuevo. ¿Anular la constancia?">
            <p>Los kilos ya declarados se anulan aparte, en «Lo registrado».</p>
            <label>Motivo *<input name="motivo" required minLength={5} maxLength={200} autoComplete="off" /></label>
          </FormularioAccion></details>
      )}
      {anuladas.length > 0 && (
        <details className="rv-ayuda"><summary>{anuladas.length === 1 ? '1 constancia anulada' : `${anuladas.length} constancias anuladas`}</summary>
          <ul className="hs-lista">{anuladas.map((c) => <li key={c.en}>{Number(c.registrado_kg) > 0 ? kg1(c.registrado_kg) : 'No se usó'} · {c.por ?? 'Planta'}, {fechaHoraBo(c.en)}. Anulada por {c.anulado_por ?? 'planta'} el {fechaHoraBo(c.anulado_en!)}: «{c.motivo}»</li>)}</ul></details>
      )}
    </section>
  );
}

/** E · De la extrusora al despacho. El envasado es una transferencia: no suma producción. */
export function ExistenciasHise({ v, turnoId, pasos, puedeEnvasar }: { v: RevisionHise; turnoId: string; pasos: PasoExistencia[]; puedeEnvasar: boolean }) {
  const exceso = silosSobreCapacidad(v);
  return (
    <section className="rv-tarjeta hs-contenedor" id="existencias" aria-labelledby="hs-e">
      <div className="rv-tarjeta-cabeza"><h3 id="hs-e">Producción y existencias</h3><span className="rv-nota">Envasar traslada la harina; no es otra producción</span></div>
      <dl className="hs-pasos">{pasos.map((p) => <div key={p.clave}><dt>{p.etiqueta}</dt><dd className={p.clase}>{p.kg == null ? 'Sin comprobar' : kg1(p.kg)}</dd><dd className="hs-suave">{p.detalle}</dd></div>)}</dl>
      {exceso.map((s) => {
        const j = justificacionSilo(v, s), previa = v.avances.find((a) => a.clave === `silo:${s.silo}` && a.estado === 'justificado');
        return (
          <div key={s.silo} className={`${j || v.aprobado ? 'mensaje-aviso' : 'rv-alerta-linea rojo'} hs-exceso`}>
            <p><strong>{s.silo} figura con más harina de la que cabe:</strong> {kg1(s.saldo_kg)} en libros y {kg1(Number(s.capacidad_kg))} de capacidad. {j ? 'El saldo no se ajustó.' : 'Revise si falta registrar envasado o contar el silo.'}{puedeEnvasar && <> <Link href="/planta/envasar-silo">Registrar envasado</Link></>}</p>
            {j && <p>Justificado por {j.por ?? 'Producción'} el {fechaHoraBo(j.en)}: «{j.nota}»</p>}
            {!j && !v.aprobado && previa && <p>La justificación de {previa.por ?? 'Producción'} fue con {kg1(Number(previa.datos?.saldo_kg ?? 0))}; el exceso creció y se revisa de nuevo.</p>}
            {!j && !v.aprobado && (v.justifica ? (
              <FormularioAccion accion={guardarAvance.bind(null, turnoId, `silo:${s.silo}`, 'justificado')} boton="Guardar justificación" claseBoton="boton secundario" clase="hs-form no-imprimir">
                <input type="hidden" name="uid" value={randomUUID()} />
                <label>Qué se revisó y por qué figura más de lo que cabe *<textarea name="nota" rows={2} required minLength={20} maxLength={500} /></label>
                <p className="rv-nota">Queda con su nombre y permite aprobar. No cambia existencias.</p>
              </FormularioAccion>
            ) : <p>Para aprobar el turno, producción o gerencia escriben aquí la justificación al revisarlo.</p>)}
          </div>
        );
      })}
      {v.silos.map((s) => (
        <details key={s.silo} className="rv-ayuda"><summary>Movimientos de {s.silo} desde este turno{s.turnos.length > 1 ? ` · compartido por ${s.turnos.length} turnos` : ''}</summary>
          <table className="hs-libro"><tbody>
            <tr><th scope="row">Había antes</th><td className="num">{kg1(s.antes_kg)}</td></tr>
            <tr><th scope="row">Entró por este turno</th><td className="num">{kg1(s.turno_kg)}</td></tr>
            <tr><th scope="row">Entró por otros turnos</th><td className="num">{kg1(s.otros_turnos_kg)}</td></tr>
            <tr><th scope="row">Envasado</th><td className="num">{kg1(s.envasado_kg)}</td></tr>
            <tr><th scope="row">Conteos y ajustes</th><td className="num">{kg1(s.ajustes_kg)}</td></tr>
          </tbody><tfoot><tr><th scope="row">Saldo en libros hoy</th><td className="num">{kg1(s.saldo_kg)}</td></tr></tfoot></table>
          {s.turnos.length > 1 && <p>Lo envasado de un silo compartido no se reparte entre turnos: {s.turnos.map((t) => `${dia(t.fecha)} ${t.nombre?.split(' - ')[0] ?? ''} ${kg1(t.kg)}`).join(' · ')}.</p>}
        </details>
      ))}
    </section>
  );
}

/** F · Balance de masa. Con consumos por declarar no muestra rendimiento ni diferencia. */
export function BalanceMasaHise({ b, estimado, tolerancia, mermas }: { b: BalanceHise; estimado: EstimadoTurno | null; tolerancia: number; mermas: string }) {
  const t = TEXTO_BALANCE[b.estado];
  const parcial = b.diferenciaKg == null;
  const desvio = b.estado === 'desviacion' ? (b.semaforo === 'rojo' ? 'rojo' : 'ambar') : t.clase;
  const filas: { etiqueta: string; valor: string; nota?: string; clase?: string }[] = [
    { etiqueta: 'Materia prima registrada', valor: kg1(b.entraKg), nota: `Soya ${n1(b.soyaKg)} calculada · HIS-EXT ${b.hisKg > 0 ? n1(b.hisKg) : b.pendienteKg > 0 ? 'por declarar' : 'no se usó'}` },
    { etiqueta: 'De ella, ingredientes declarados', valor: kg1(b.ingredientesKg), nota: 'Entraron a la mezcla una sola vez, para las dos extrusoras' },
    { etiqueta: 'Consumos pendientes', valor: b.pendienteKg > 0 ? `Hasta ${kg1(b.pendienteKg)}` : 'Ninguno', clase: b.pendienteKg > 0 ? 'rojo' : undefined },
    { etiqueta: 'Materia prima estimada', valor: b.necesariaKg == null ? 'Sin dato' : kg1(b.necesariaKg), nota: 'La que haría falta con el rendimiento teórico' },
    { etiqueta: 'Producción obtenida', valor: kg1(b.produccionKg), nota: b.estado === 'comprobado' ? 'Con control físico del silo' : 'Estimada por horas' },
    { etiqueta: 'Variación de producto en proceso', valor: b.variacionProcesoKg == null ? 'Sin medir' : kg1(b.variacionProcesoKg) },
    { etiqueta: 'Mermas comprobadas', valor: b.mermaKg > 0 ? kg1(b.mermaKg) : 'Ninguna registrada', nota: mermas || undefined },
    { etiqueta: 'Pérdida prevista', valor: parcial && b.pendienteKg > 0 ? 'Al completar' : kg1(b.perdidaPrevistaKg), nota: 'Humedad y proceso según el rendimiento teórico; no es una merma medida' },
    { etiqueta: 'Diferencia por investigar', valor: b.diferenciaKg == null ? 'No se calcula todavía' : `${kg1(b.diferenciaKg)}${b.diferenciaPct != null ? ` (${n1(b.diferenciaPct)} %)` : ''}`, clase: b.estado === 'desviacion' ? desvio : undefined, nota: b.diferenciaKg == null ? undefined : `Tolerancia ±${n1(tolerancia)} %` },
  ];
  return (
    <section className="rv-tarjeta" id="balance" aria-labelledby="hs-f">
      <div className="rv-tarjeta-cabeza"><h3 id="hs-f">Balance de masa</h3><span className={`rv-insignia ${desvio}`}>{t.sello}</span></div>
      <p className={b.estado === 'provisional' || desvio === 'ambar' ? 'rv-alerta-linea ambar' : desvio === 'rojo' ? 'rv-alerta-linea rojo' : 'rv-nota'}>{t.texto}</p>
      <dl className="hs-balance">{filas.map((f) => <div key={f.etiqueta}><dt>{f.etiqueta}{f.nota && <small>{f.nota}</small>}</dt><dd className={f.clase}>{f.valor}</dd></div>)}</dl>
      {b.rendimientoPct != null && <p className="rv-nota">{b.estado === 'comprobado' ? 'Rendimiento conciliado' : 'Producción estimada ÷ materia prima'}: {n1(b.rendimientoPct)} %.{b.estado === 'calculado' ? ' Sale de la misma fórmula que calculó la soya: no es una eficiencia comprobada.' : ''}</p>}
      <details className="rv-ayuda"><summary>Detalle matemático para auditoría</summary>
        <div className="hs-contenedor"><table className="hs-libro"><thead><tr><th scope="col">Cantidad</th><th scope="col">Cuenta</th><th scope="col" className="num">Resultado</th></tr></thead>
          <tbody>{detalleMatematico(b, estimado).map((x) => <tr key={x.concepto}><th scope="row">{x.concepto}</th><td>{x.cuenta}</td><td className="num">{x.resultado}</td></tr>)}</tbody></table></div>
      </details>
    </section>
  );
}

/** G · Qué falta, por qué, quién y cómo. Guardar un avance no mueve inventario ni da nada por resuelto. */
export function ObservacionesHise({ obs, turnoId, avanza, historial }: { obs: Observacion[]; turnoId: string; avanza: boolean; historial: RevisionHise['avances'] }) {
  const pendientes = obs.filter((o) => o.estado !== 'resuelto').length;
  const notas = historial.filter((a) => a.estado !== 'borrador');
  const verNotas = notas.length > 1 || notas.some((a) => !obs.some((o) => o.avance?.id === a.id));
  return (
    <section className="rv-tarjeta" id="observaciones" aria-labelledby="hs-g">
      <div className="rv-tarjeta-cabeza"><h3 id="hs-g">Observaciones</h3><span className={`rv-insignia ${pendientes ? 'ambar' : 'verde'}`}>{pendientes === 0 ? 'Ninguna pendiente' : `${pendientes} pendiente${pendientes === 1 ? '' : 's'}`}</span></div>
      {obs.length === 0 && <p className="rv-vacio">El turno no tiene observaciones.</p>}
      <ul className="hs-obs">
        {obs.map((o) => (
          <li key={o.clave}>
            <div className="hs-obs-cabeza"><strong>{o.ancla ? <a href={`#${o.ancla}`}>{o.observacion}</a> : o.observacion}</strong><span className={`rv-insignia ${ESTADO_OBSERVACION[o.estado].clase}`}>{ESTADO_OBSERVACION[o.estado].texto}</span></div>
            <dl><div><dt>Motivo</dt><dd>{o.motivo}</dd></div><div><dt>Responsable</dt><dd>{o.responsable}</dd></div><div><dt>Acción</dt><dd>{o.accion}</dd></div></dl>
            {o.avance && !['justificado', 'declarado'].includes(o.avance.estado) && <p className="rv-nota">Último avance, {o.avance.por ?? 'planta'} el {fechaHoraBo(o.avance.en)}: «{o.avance.nota}»</p>}
            {avanza && o.estado !== 'resuelto' && (
              <details className="rv-ayuda no-imprimir"><summary>Anotar avance</summary>
                <FormularioAccion accion={guardarAvance.bind(null, turnoId, o.clave, 'en_gestion')} boton="Guardar avance" claseBoton="boton secundario boton-chico" clase="hs-form">
                  <input type="hidden" name="uid" value={randomUUID()} />
                  <div className="hs-par"><label>Quién lo resuelve<input name="responsable" maxLength={80} autoComplete="off" defaultValue={o.avance?.responsable ?? ''} placeholder={o.responsable} /></label>
                    <label>Qué se hizo *<input name="nota" required minLength={3} maxLength={500} autoComplete="off" /></label></div>
                </FormularioAccion></details>
            )}
          </li>
        ))}
      </ul>
      {verNotas && (
        <details className="rv-ayuda"><summary>Historial de avances ({notas.length})</summary>
          <ul className="hs-lista">{notas.map((a) => <li key={a.id}>{fechaHoraBo(a.en)} · {a.por ?? 'Planta'}{a.estado === 'sin_respaldo' ? ' · sin respaldo' : a.estado === 'declarado' ? ` · declaró HIS-EXT: ${Number(a.datos?.kg ?? 0) > 0 ? kg1(Number(a.datos?.kg)) : 'no se usó'}` : a.estado === 'justificado' ? ` · justificó ${a.clave.replace('silo:', '')} con ${kg1(Number(a.datos?.saldo_kg ?? 0))}` : ''}{a.responsable ? ` · a cargo de ${a.responsable}` : ''}{a.nota ? `: «${a.nota}»` : ''}</li>)}</ul></details>
      )}
      <p className="rv-nota">Una observación pasa a «Resuelta» cuando aparece el dato que faltaba; un silo sobre su capacidad, con su justificación escrita. Las devoluciones, correcciones y aprobaciones están en <Link href={`/produccion/turnos/${turnoId}?pestana=registrado#historial`}>Cambios y aprobaciones</Link>.</p>
    </section>
  );
}

