'use client';
import { useEffect, useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaHoraBo } from '@/lib/fechas';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { PUNTOS_ENTREGA, estadoMaquina, type PuntoEntrega, type Relevo as DatosRelevo, type TurnoOp } from '@/lib/operacionTurno';
import CamposFirma from '../CamposFirma';
import { continuarTurno, entregarTurno, ratificarContinuidad, recibirTurno } from '../accionesOperacion';
import { nuevoUid } from '../Teclado';
import { Etiqueta, Seccion } from './comun';

type Jefe = { id: string; nombre: string };
const claves = Object.keys(PUNTOS_ENTREGA) as PuntoEntrega[];

/** Lo que dejó escrito quien entregó y lo que pasó después. */
export function ResumenRelevo({ r, turnoId, mismo = false }: { r: DatosRelevo; turnoId: string; mismo?: boolean }) {
  const c = r.continuidad;
  return (
    <div className="ot-relevo">
      <p><b>Entregó {r.entrego}</b> el {fechaHoraBo(r.hora_entrega)}{Date.parse(r.entregado_en) - Date.parse(r.hora_entrega) > 300_000 ? ` (registrado el ${fechaHoraBo(r.entregado_en)})` : ''}. {r.recibido_en ? <><b>Recibió {r.recibio}</b> el {fechaHoraBo(r.recibido_en)}, {r.conforme ? 'conforme' : `con observaciones: ${r.observacion}`}.</> : c || mismo ? null : 'Falta la firma del jefe entrante.'}</p>
      {c && (
        <div className={`pt-alerta ${c.ratificado_en ? (c.ratificado_conforme ? 'verde' : 'oro') : 'oro'}`}>
          <strong>Continuidad del mismo responsable.</strong> {r.entrego} siguió a cargo desde las {horaLaPaz(c.desde)}. Motivo: {c.motivo}. La registró {c.por ?? 'sin nombre'} el {fechaHoraBo(c.registrado_en)}.{' '}
          {c.ratificado_en ? <>{c.ratificado_conforme ? 'Ratificada' : 'Observada'} por {c.ratifico} el {fechaHoraBo(c.ratificado_en)}{c.ratificado_nota ? `: ${c.ratificado_nota}` : ''}.</> : 'Falta que la ratifique un supervisor.'}
          {c.puede_ratificar && <Ratificar turnoId={turnoId} relevoId={r.id} />}
        </div>)}
      <dl className="ot-puntos">{claves.map((k) => <div key={k}><dt>{PUNTOS_ENTREGA[k]}</dt><dd>{r.estado_linea[k]}</dd></div>)}</dl>
      {r.tareas.length > 0 && <><h3>Tareas pendientes</h3><ul className="ot-tareas">{r.tareas.map((t, i) => <li key={i}>{t.texto} <small>{t.responsable}</small></li>)}</ul></>}
    </div>
  );
}
export function Ratificar({ turnoId, relevoId }: { turnoId: string; relevoId: string }) {
  return (
    <FormularioAccion accion={ratificarContinuidad.bind(null, turnoId, relevoId)} boton="Guardar la revisión" clase="ot-form">
      <fieldset className="ot-opciones"><legend>Revisión del supervisor *</legend><label><input type="radio" name="conforme" value="si" required /> Ratifico la continuidad</label><label><input type="radio" name="conforme" value="no" required /> La observo</label></fieldset>
      <label>Nota <small>(obligatoria si la observa)</small><input name="nota" maxLength={300} autoComplete="off" /></label>
    </FormularioAccion>
  );
}

/** Recepción del turno anterior. Si el mismo jefe abrió este turno, corresponde la continuidad y no una segunda firma. */
export function Recibir({ turnoId, r, jefes, jefeApertura }: { turnoId: string; r: DatosRelevo; jefes: Jefe[]; jefeApertura: string | null }) {
  const mismo = r.entrego_id === jefeApertura;
  return (
    <Seccion id="ot-recibir" titulo={mismo ? 'Continuidad del mismo responsable' : 'Recibir el turno'} estado={<Etiqueta clase="ambar">Pendiente</Etiqueta>}>
      <ResumenRelevo r={r} turnoId={turnoId} mismo={mismo} />
      {mismo ? (
        <FormularioAccion accion={continuarTurno.bind(null, turnoId, r.id, r.entrego_id)} boton="Registrar la continuidad" clase="ot-form">
          <p className="ayuda">{r.entrego} entregó el turno anterior y abrió este. No firma como segunda persona: declara que continúa. Cada turno conserva sus registros, las máquinas siguen sin parada y un supervisor lo ratifica después.</p>
          <div className="ot-campos">
            <label>Hora real en que continuó *<input type="time" name="hora" required /></label>
            <label className="ot-ancho">Motivo *<input name="motivo" required minLength={10} maxLength={300} placeholder="Por qué no hubo relevo" autoComplete="off" /></label>
            <label>PIN de {r.entrego} *<input name="pin" type="password" inputMode="numeric" pattern="[0-9]{4,8}" minLength={4} maxLength={8} required autoComplete="new-password" data-1p-ignore data-lpignore="true" className="pl-pin" /></label>
          </div>
        </FormularioAccion>
      ) : (
        <FormularioAccion accion={recibirTurno.bind(null, turnoId, r.id)} boton="Firmar la recepción" clase="ot-form">
          <fieldset className="ot-opciones"><legend>Cómo recibe *</legend><label><input type="radio" name="conforme" value="si" required /> Conforme</label><label><input type="radio" name="conforme" value="no" required /> Con observaciones</label></fieldset>
          <label>Observaciones <small>(obligatorias si no está conforme)</small><textarea name="observacion" rows={2} maxLength={500} /></label>
          <CamposFirma jefes={jefes.filter((j) => j.id !== r.entrego_id)} jefe={jefeApertura ?? undefined} />
        </FormularioAccion>
      )}
    </Seccion>
  );
}

interface Borrador { puntos: Partial<Record<PuntoEntrega, string>>; tareas: { texto: string; responsable: string }[] }
/** Entrega del turno. El texto queda como borrador en el equipo (sin el PIN) hasta que se firma. */
export function Entregar({ turnoId, d, jefes, jefeApertura, enLinea }: { turnoId: string; d: TurnoOp; jefes: Jefe[]; jefeApertura: string | null; enLinea: boolean }) {
  const clave = `reynales.planta.entrega.${turnoId}`;
  const [uid] = useState(nuevoUid);
  const [b, setB] = useState<Borrador>({ puntos: {}, tareas: [] });
  const [listo, setListo] = useState(false);
  useEffect(() => {
    try { const x = JSON.parse(localStorage.getItem(clave) ?? 'null') as Borrador | null; if (x?.puntos && Array.isArray(x.tareas)) setB(x); } catch { /* sin borrador */ }
    setListo(true);
  }, [clave]);
  useEffect(() => { if (listo) try { localStorage.setItem(clave, JSON.stringify(b)); } catch { /* sigue en pantalla */ } }, [b, clave, listo]);
  const punto = (k: PuntoEntrega, v: string) => setB((x) => ({ ...x, puntos: { ...x.puntos, [k]: v } }));
  const andando = d.equipos.filter((e) => estadoMaquina(d.marcha, e.id).estado === 'marcha');
  async function accion(previo: Parameters<typeof entregarTurno>[2], f: FormData) {
    const r = await entregarTurno(turnoId, uid, previo, f);
    if (r.ok) try { localStorage.removeItem(clave); } catch { /* no estorba */ }
    return r;
  }
  return (
    <FormularioAccion accion={accion} boton="Firmar la entrega" clase="ot-form" botonApagado={!enLinea}>
      <p className="ayuda">Escriba cómo queda la línea. Lo que escribe se guarda como borrador en este equipo; la firma se pide al final y nunca se guarda.</p>
      <div className="ot-entrega">{claves.map((k) => (
        <div key={k}><div className="ot-entre"><label htmlFor={`entrega-${k}`}>{PUNTOS_ENTREGA[k]} *</label><button type="button" aria-label={`${PUNTOS_ENTREGA[k]}: sin novedad`} onClick={() => punto(k, 'Sin novedad')}>Sin novedad</button></div>
          <textarea id={`entrega-${k}`} name={`punto_${k}`} rows={2} maxLength={500} required value={b.puntos[k] ?? ''} onChange={(e) => punto(k, e.target.value)} /></div>))}</div>
      <fieldset className="ot-tareas-form"><legend>Tareas pendientes</legend>
        {b.tareas.map((t, i) => (
          <div key={i}><input name={`tarea_${i}`} aria-label={`Tarea ${i + 1}`} placeholder="Qué falta hacer" maxLength={200} value={t.texto} onChange={(e) => setB((x) => ({ ...x, tareas: x.tareas.map((y, j) => (j === i ? { ...y, texto: e.target.value } : y)) }))} />
            <input name={`responsable_${i}`} aria-label={`Responsable de la tarea ${i + 1}`} placeholder="Responsable" maxLength={80} value={t.responsable} onChange={(e) => setB((x) => ({ ...x, tareas: x.tareas.map((y, j) => (j === i ? { ...y, responsable: e.target.value } : y)) }))} />
            <button type="button" className="boton secundario" aria-label={`Quitar la tarea ${i + 1}`} onClick={() => setB((x) => ({ ...x, tareas: x.tareas.filter((_, j) => j !== i) }))}>Quitar</button></div>))}
        {b.tareas.length < 20 && <button type="button" className="boton secundario" onClick={() => setB((x) => ({ ...x, tareas: [...x.tareas, { texto: '', responsable: '' }] }))}>Agregar una tarea</button>}</fieldset>
      {andando.length > 0 && <fieldset className="ot-opciones"><legend>Se entregan en marcha</legend>{andando.map((e) => <label key={e.id}><input type="checkbox" name="en_marcha" value={e.id} defaultChecked /> {e.nombre}</label>)}
        <p className="ayuda">Siguen trabajando con el turno siguiente, sin anotar una parada. Si alguna ya paró, regístrelo antes en «Máquinas».</p></fieldset>}
      <label className="ot-corto">Hora de la entrega <small>(vacía: ahora)</small><input type="time" name="hora_entrega" /></label>
      <CamposFirma jefes={jefes} jefe={jefes.some((j) => j.id === jefeApertura) ? jefeApertura! : undefined} />
      {!enLinea && <p className="pt-alerta oro" role="status">Sin señal: el borrador queda en este equipo. La firma se comprueba con conexión.</p>}
    </FormularioAccion>
  );
}
