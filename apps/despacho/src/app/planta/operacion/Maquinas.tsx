'use client';
import Link from 'next/link';
import { useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import { horaLaPaz } from '@/lib/turnoPlanta';
import {
  ACCION, ESTADO_MAQUINA, PARADA_TIPO, accionesPosibles, detenidaSinRegistro, duracion, estadoMaquina, instanteDe, lineaDetenida, minutosDe, type AccionMarcha, type EquipoOp, type Marcha, type ParadaTipo, type TurnoOp,
} from '@/lib/operacionTurno';
import { anularOperacion } from '../accionesOperacion';
import { Aviso, CampoHora, Etiqueta, HoraDoble, Seccion, usarRegistro } from './comun';

export const VERBO: Record<AccionMarcha, string> = { inicio: 'Iniciar', continua: 'Continúa en marcha', parada: 'Parar', reanudacion: 'Reanudar', fin: 'Terminar', entrega: 'Entregar' };
export interface MotivoOp { id: string; nombre: string; parada_tipo: ParadaTipo | null }

export function FormularioMarcha({ turnoId, equipo, accion, motivos, corrige, marcha, cerrar }: { turnoId: string; equipo: Pick<EquipoOp, 'id' | 'nombre' | 'recibida_en'>; accion: AccionMarcha; motivos: MotivoOp[]; corrige?: Marcha; /** Para no guardar dos registros de la máquina en el mismo minuto. */ marcha: Marcha[]; cerrar: () => void }) {
  const { registrar, aviso, setAviso } = usarRegistro(turnoId);
  const [hora, setHora] = useState(corrige ? horaLaPaz(corrige.ocurrido_en) : '');
  const [motivo, setMotivo] = useState(corrige?.motivo_id ?? '');
  const [tipo, setTipo] = useState<ParadaTipo | ''>(corrige?.parada_tipo ?? '');
  const [nota, setNota] = useState('');
  const [porQue, setPorQue] = useState('');
  const recibida = accion === 'continua' && equipo.recibida_en;
  return (
    <form className="ot-form" onSubmit={(e) => {
      e.preventDefault();
      if (accion === 'parada' && (!motivo || !tipo)) return setAviso({ ok: false, texto: 'Elija la causa y el tipo de parada.' });
      if (corrige && porQue.trim().length < 5) return setAviso({ ok: false, texto: 'Escriba por qué corrige el registro.' });
      const cuando = recibida && !hora ? equipo.recibida_en! : instanteDe(hora, new Date().toISOString());
      if (marcha.some((m) => m.equipo_id === equipo.id && !m.anulado_en && m.uid !== corrige?.uid && Date.parse(m.ocurrido_en) === Date.parse(cuando))) return setAviso({ ok: false, texto: `${equipo.nombre} ya tiene un registro a las ${horaLaPaz(cuando)}: escriba la hora real de este.` });
      if (registrar({
        tipo: 'op_marcha', equipo_id: equipo.id, accion, hora_real: hora || null, nota: nota.trim() || null, ...(accion === 'parada' ? { motivo_id: motivo, parada_tipo: tipo } : {}),
        ...(corrige ? { corrige_uid: corrige.uid, justificacion: porQue.trim() } : {}),
      }, `${equipo.nombre} · ${corrige ? 'corrección de ' : ''}${ACCION[accion].toLowerCase()}`, hora || 'ahora')) cerrar();
    }}>
      <h3>{corrige ? 'Corregir' : VERBO[accion]} · {equipo.nombre}</h3>
      <div className="ot-campos">
        <CampoHora valor={hora} cambiar={setHora} obligatoria={!!corrige || (accion === 'continua' && !recibida)} />
        {accion === 'parada' && <>
          <label>Causa *<select value={motivo} required onChange={(e) => { setMotivo(e.target.value); const t = motivos.find((m) => m.id === e.target.value)?.parada_tipo; if (t) setTipo(t); }}>
            <option value="">Elija la causa</option>{motivos.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}</select></label>
          <label>Tipo *<select value={tipo} required onChange={(e) => setTipo(e.target.value as ParadaTipo)}><option value="">Elija el tipo</option>{Object.entries(PARADA_TIPO).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
        </>}
        {corrige ? <label className="ot-ancho">Por qué se corrige *<input value={porQue} maxLength={300} required onChange={(e) => setPorQue(e.target.value)} autoComplete="off" /></label>
          : <label className="ot-ancho">Nota<input value={nota} maxLength={300} onChange={(e) => setNota(e.target.value)} autoComplete="off" /></label>}
      </div>
      {recibida && !hora && <p className="ayuda">Sigue desde las {horaLaPaz(equipo.recibida_en)}, la hora en que la entregó el turno anterior. No se cuenta una parada.</p>}
      <Aviso a={aviso} />
      <div className="ot-botones"><button type="submit" className="boton">Guardar</button><button type="button" className="boton secundario" onClick={cerrar}>Cancelar</button></div>
    </form>
  );
}

/** Marcha de cada máquina, por separado. La parada de la línea completa se registra una sola vez, en «Parada». */
export default function Maquinas({ turnoId, d, motivos, paradas, hasta }: {
  turnoId: string; d: TurnoOp; motivos: MotivoOp[]; paradas: { inicio: string; fin: string | null }[]; hasta: number;
}) {
  const [form, setForm] = useState<{ equipo: string; accion: AccionMarcha; corrige?: Marcha } | null>(null);
  const sinRegistro = detenidaSinRegistro(lineaDetenida(d.marcha, d.equipos, hasta), paradas, hasta);
  return (
    <Seccion id="ot-maquinas" titulo={d.equipos.length === 1 ? 'Máquina' : 'Máquinas'} estado={<small>Horas anotadas por el jefe. Los horómetros siguen en pruebas.</small>}>
      {sinRegistro.length > 0 && (
        <div className="pt-alerta oro" role="status"><strong>Toda la línea estuvo parada</strong> {sinRegistro.map((x) => `de ${horaLaPaz(x.desde)} a ${x.abierto ? 'ahora' : horaLaPaz(x.hasta)}`).join(' y ')}.{' '}
          {d.puede ? <Link href={`/planta/${turnoId}/registrar?tipo=parada`}>Registrar la parada de la línea</Link> : 'Falta la parada de la línea.'}</div>
      )}
      <div className="ot-maquinas">
        {d.equipos.map((e) => {
          const { estado, ultimo } = estadoMaquina(d.marcha, e.id), m = minutosDe(d.marcha, e.id, hasta), est = ESTADO_MAQUINA[estado];
          const historial = d.marcha.filter((x) => x.equipo_id === e.id);
          const desde = ultimo ? Date.parse(ultimo.ocurrido_en) : 0;
          return (
            <article key={e.id} className={`ot-maquina ${estado}`}>
              <div className="ot-maquina-cabeza"><h3>{e.nombre}</h3><Etiqueta clase={est.clase}>{est.texto}</Etiqueta></div>
              <p>{ultimo ? <>{ACCION[ultimo.accion]} a las <b>{horaLaPaz(ultimo.ocurrido_en)}</b>{ultimo.motivo ? ` · ${ultimo.motivo}` : ''}{estado === 'marcha' || estado === 'parada' ? ` · ${duracion((hasta - desde) / 60_000)}` : ''}</>
                : e.recibida_en ? `El turno anterior la entregó en marcha a las ${horaLaPaz(e.recibida_en)}. Confirme que continúa.` : 'Anote cuándo empezó.'}</p>
              <dl className="ot-pares"><div><dt>En marcha</dt><dd>{m ? duracion(m.marcha) : 'Sin registro'}</dd></div><div><dt>Parada</dt><dd>{m ? duracion(m.parada) : 'Sin registro'}</dd></div>
</dl>
              {d.puede && <div className="ot-botones">
                {accionesPosibles(estado, !!e.recibida_en, ultimo?.accion ?? null).map((a, i) => (
                  <button key={a} type="button" className={`boton${i ? ' secundario' : a === 'parada' ? ' peligro' : ''}`} aria-expanded={form?.equipo === e.id && form.accion === a && !form.corrige}
                    onClick={() => setForm({ equipo: e.id, accion: a })}>{VERBO[a]}</button>))}
              </div>}
              {form?.equipo === e.id && <FormularioMarcha key={`${form.accion}-${form.corrige?.uid ?? ''}`} turnoId={turnoId} equipo={e} accion={form.accion} motivos={motivos} corrige={form.corrige} marcha={d.marcha} cerrar={() => setForm(null)} />}
              {historial.length > 0 && (
                <details className="ot-historial"><summary>Historial ({historial.length})</summary>
                  <ul>{historial.map((x) => (
                    <li key={x.uid} className={x.anulado_en ? 'anulado' : undefined}>
                      <span><HoraDoble real={x.ocurrido_en} registro={x.registrado_en} /> <b>{ACCION[x.accion]}</b>{x.motivo ? ` · ${x.motivo}` : ''}{x.parada_tipo ? ` (${PARADA_TIPO[x.parada_tipo].toLowerCase()})` : ''}{x.nota ? ` · ${x.nota}` : ''}</span>
                      <small>{x.en_cola ? 'Guardado en este dispositivo, sin confirmar · ' : ''}{x.por ?? 'Sin nombre'}{x.antes_en ? ` · antes decía ${ACCION[x.antes_accion ?? x.accion].toLowerCase()} ${horaLaPaz(x.antes_en)}; motivo: ${x.justificacion}` : ''}{x.anulado_en ? ` · anulado por ${x.anulado_por ?? 'otra cuenta'}: ${x.motivo_anulacion}` : ''}</small>
                      {d.puede && !x.anulado_en && !x.en_cola && x.accion !== 'entrega' && <span className="ot-enlaces">
                        <button type="button" onClick={() => setForm({ equipo: e.id, accion: x.accion, corrige: x })}>Corregir</button>
                        <details><summary>Anular</summary>
                          <FormularioAccion accion={anularOperacion.bind(null, turnoId, x.uid)} boton="Anular registro" claseBoton="boton secundario boton-chico" cancelar>
                            <label>Por qué se anula *<input name="motivo" required minLength={5} maxLength={300} autoComplete="off" /></label>
                          </FormularioAccion></details>
                      </span>}
                    </li>))}</ul>
                </details>)}
            </article>);
        })}
      </div>
      {d.puede && d.equipos.length > 1 && <Link href={`/planta/${turnoId}/registrar?tipo=parada`} className="boton secundario ot-linea-parada">Parar toda la línea</Link>}
    </Seccion>
  );
}
