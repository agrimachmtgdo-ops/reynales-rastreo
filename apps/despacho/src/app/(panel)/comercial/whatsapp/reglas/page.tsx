import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { TIPOS_CONTACTO, cuentaMeta, dolares, fechaLaPaz, horaLaPaz, tramosDe, type EstadoAnalisis } from '@/lib/whatsapp';
import ActivarAvisos from '../../../pendientes/ActivarAvisos';
import { avisoPrueba, configurarAnalisis, guardarCambioTurno, guardarReglas, guardarRespuesta, leerPlantillas, quitarCambioTurno } from '../acciones';

export const dynamic = 'force-dynamic';

const DIAS = ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];
type Miembro = { id: string; nombre: string; ausente: boolean };
type Respuesta = { id: string; titulo: string; texto: string; orden: number; activo: boolean };
const ESTADO_PLANTILLA: Record<string, [string, string]> = {
  APPROVED: ['Aprobada', 'aprobada'], PENDING: ['En revisión', 'revision'], IN_APPEAL: ['En revisión', 'revision'],
  REJECTED: ['Rechazada', 'rechazada'], PAUSED: ['Pausada', 'rechazada'], DISABLED: ['Desactivada', 'rechazada'],
};

/** Reglas de atención de WhatsApp (W2d, diseño «WhatsApp - v2 configuración»). Cambian administración y gerencia. */
export default async function PaginaReglas() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) {
    return <section className="tarjeta"><h1>Reglas de atención</h1><p>Solo administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section>;
  }
  const hoy = fechaLaPaz(new Date().toISOString());
  const [{ data: estado }, { data: eqData }, { data: turnosData }, { data: cambiosData }, { data: ausData }, { data: confData }, { data: respData, error: errResp }, plantillas] = await Promise.all([
    supabase.rpc('wa_estado_bandeja'),
    supabase.rpc('wa_equipo'),
    supabase.from('wa_turnos').select('dia, responsable, respaldo'),
    supabase.from('wa_turno_cambios').select('fecha, responsable, respaldo, motivo').gte('fecha', hoy).order('fecha'),
    supabase.from('wa_ausencias').select('usuario_id, desde').is('hasta', null),
    supabase.from('configuracion').select('clave, valor').in('clave', ['whatsapp_horario', 'whatsapp_alerta_min', 'whatsapp_escalar_min', 'whatsapp_escalar_a', 'whatsapp_fuera_horario', 'whatsapp_fuera_horario_activo']),
    supabase.from('wa_respuestas_rapidas').select('id, titulo, texto, orden, activo').order('orden').order('titulo'),
    leerPlantillas(true),
  ]);
  // A1: análisis 24/7 (sin la migración falla y no se muestra la tarjeta).
  const { data: analisisData } = await supabase.rpc('wa_analisis_estado');
  const analisis = (analisisData ?? null) as EstadoAnalisis | null;
  // A2: avisos urgentes al celular (sin la migración falla y no se muestra la tarjeta).
  const [{ data: avisosData }, { data: vapid }, { data: silencioData }] = await Promise.all([
    supabase.rpc('wa_avisos_estado'),
    supabase.rpc('alarmas_vapid_publica'),
    supabase.from('configuracion').select('valor').eq('clave', 'alarmas_silencio').maybeSingle(),
  ]);
  const avisos = (avisosData ?? null) as EstadoAvisos | null;
  const silencio = { desde: '19:00', hasta: '07:00', ...((silencioData?.valor ?? {}) as { desde?: string; hasta?: string }) };
  if (errResp) {
    return <section className="tarjeta"><h1>Reglas de atención</h1><div className="mensaje-error">Falta aplicar en Supabase la migración W2d (20270427000100_whatsapp_w2d).</div></section>;
  }
  const edita = !!(estado as { puede_configurar?: boolean } | null)?.puede_configurar;
  const equipo = (eqData ?? []) as Miembro[];
  const nombre = (id: string | null | undefined) => equipo.find((m) => m.id === id)?.nombre ?? '—';
  const conf = Object.fromEntries(((confData ?? []) as { clave: string; valor: unknown }[]).map((c) => [c.clave, c.valor]));
  const horario = (conf.whatsapp_horario ?? {}) as Record<string, unknown>;
  const turnos = new Map(((turnosData ?? []) as { dia: number; responsable: string | null; respaldo: string | null }[]).map((t) => [t.dia, t]));
  const cambios = (cambiosData ?? []) as { fecha: string; responsable: string; respaldo: string | null; motivo: string | null }[];
  const ausencias = (ausData ?? []) as { usuario_id: string; desde: string }[];
  const respuestas = (respData ?? []) as Respuesta[];
  const fueraActivo = conf.whatsapp_fuera_horario_activo === true;
  const sel = (name: string, valor: string | null | undefined, vacio: string) => (
    <select name={name} defaultValue={valor ?? ''} disabled={!edita}>
      <option value="">{vacio}</option>
      {equipo.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
    </select>
  );

  return (
    <div className="wa-reglas">
      <p className="wa-migas"><Link href="/comercial/whatsapp">WhatsApp comercial</Link> › Reglas de atención</p>
      <h1>Reglas de atención</h1>
      <p className="wa-subtitulo">{edita ? 'Solo administración y gerencia pueden cambiar estas reglas.' : 'Solo lectura: las cambian administración y gerencia.'}</p>

      <Envoltura edita={edita}>
        <div className="wa-reglas-grilla">
          <section className="tarjeta wa-reglas-horario">
            <h2>Horario y responsable de turno</h2>
            <p className="wa-ayuda">Los números nuevos van a quien está de turno; el respaldo los recibe si está ausente. Los clientes con comercial asignado van siempre a su comercial.</p>
            <p className="wa-ayuda">Mañana y tarde: el almuerzo (entre los dos tramos), la noche y el domingo no cuentan espera ni mandan avisos. Deje la tarde vacía si ese día se trabaja solo un tramo.</p>
            <table className="wa-tabla-turnos">
              <thead><tr><th>Día</th><th>Horario</th><th>Responsable</th><th>Respaldo</th></tr></thead>
              <tbody>
                {DIAS.map((dia, i) => {
                  const d = i + 1;
                  const h = tramosDe(horario[String(d)]);
                  const t = turnos.get(d);
                  return (
                    <tr key={d}>
                      <th scope="row">{dia}</th>
                      <td>
                        <span className="wa-horas">
                          <input type="time" name={`abre_${d}`} defaultValue={h[0]?.[0] ?? '08:00'} disabled={!edita} aria-label={`${dia}: abre en la mañana`} />
                          <span>–</span>
                          <input type="time" name={`cierra_${d}`} defaultValue={h[0]?.[1] ?? '12:00'} disabled={!edita} aria-label={`${dia}: cierra a mediodía`} />
                          <span className="wa-y">y</span>
                          <input type="time" name={`abre2_${d}`} defaultValue={h.length ? h[1]?.[0] ?? '' : d === 6 || d === 7 ? '' : '14:00'} disabled={!edita} aria-label={`${dia}: abre en la tarde (opcional)`} />
                          <span>–</span>
                          <input type="time" name={`cierra2_${d}`} defaultValue={h.length ? h[1]?.[1] ?? '' : d === 6 || d === 7 ? '' : '18:00'} disabled={!edita} aria-label={`${dia}: cierra en la tarde (opcional)`} />
                          <label className="wa-cerrado"><input type="checkbox" name={`cerrado_${d}`} value="si" defaultChecked={h.length === 0} disabled={!edita} /> Cerrado</label>
                        </span>
                      </td>
                      <td>{sel(`resp_${d}`, t?.responsable, 'Sin turno')}</td>
                      <td>{sel(`resp2_${d}`, t?.respaldo, 'Sin respaldo')}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </section>

          <div className="wa-reglas-lado">
            <section className="tarjeta">
              <h2>Alertas por tiempo sin responder</h2>
              <label className="wa-fila-min"><input type="number" name="aviso" min={5} max={120} defaultValue={Number(conf.whatsapp_alerta_min ?? 15)} disabled={!edita} /> min: aviso a quien atiende la conversación</label>
              <label className="wa-fila-min oro"><input type="number" name="escalar" min={10} max={240} defaultValue={Number(conf.whatsapp_escalar_min ?? 45)} disabled={!edita} /> min: escala a supervisión</label>
              <label className="wa-fila-min">Supervisión: {sel('escalar_a', typeof conf.whatsapp_escalar_a === 'string' ? conf.whatsapp_escalar_a : null, 'Elegir…')}</label>
              <p className="wa-nota-gris">Si la conversación es de quien supervisa o está de turno, la escalada va a {nombre((estado as { escalar_respaldo?: string } | null)?.escalar_respaldo)}.</p>
              <p className="wa-nota-oro">Primer mes de uso: 45 min. Al cumplir el mes conviene bajar a 30 min.</p>
              <p className="wa-ayuda">El reloj solo corre en horario de atención. Un mensaje del sábado a las 13:00 empieza a contar el lunes a las 8:00; uno de las 12:30 empieza a las 14:00.</p>
            </section>

            <section className="tarjeta">
              <h2 className="wa-titulo-interruptor">
                Mensaje fuera de horario
                <label className="wa-interruptor"><input type="checkbox" name="fuera_activo" value="si" defaultChecked={fueraActivo} disabled={!edita} /> <span>{fueraActivo ? 'Encendido' : 'Apagado'}</span></label>
              </h2>
              <textarea name="fuera_texto" rows={5} maxLength={1000} defaultValue={String(conf.whatsapp_fuera_horario ?? '')} disabled={!edita} aria-label="Mensaje fuera de horario" />
              <p className="wa-ayuda">Se envía una sola vez por conversación cada 12 horas. No cuenta como respuesta.</p>
              <p className="wa-nota-rojo">Apague el mensaje de ausencia de la app WhatsApp Business del celular el mismo día que encienda este, para que el cliente no reciba dos.</p>
            </section>
          </div>
        </div>
      </Envoltura>

      {analisis && <TarjetaAnalisis a={analisis} />}

      {avisos && <TarjetaAvisos a={avisos} vapid={typeof vapid === 'string' && vapid ? vapid : null} silencio={silencio} />}

      <div className="wa-reglas-grilla">
        <section className="tarjeta">
          <h2>Ausencias y cambios de turno</h2>
          <p className="wa-ayuda">Con el botón «Ausente» de la bandeja, las conversaciones nuevas y las alertas pasan al respaldo hasta que vuelva.</p>
          {ausencias.length === 0 ? <p className="wa-ayuda">Nadie está ausente ahora.</p> : ausencias.map((a) => (
            <p key={a.usuario_id} className="wa-nota-gris">{nombre(a.usuario_id)} ausente desde {fechaLaPaz(a.desde) === hoy ? horaLaPaz(a.desde) : `${fechaLaPaz(a.desde)} ${horaLaPaz(a.desde)}`}</p>
          ))}
          <h3>Cambios de turno por un día</h3>
          {cambios.length === 0 && <p className="wa-ayuda">No hay cambios programados.</p>}
          <ul className="wa-cambios">
            {cambios.map((c) => (
              <li key={c.fecha}>
                <strong>{c.fecha}</strong> · atiende {nombre(c.responsable)}{c.respaldo ? ` (respaldo ${nombre(c.respaldo)})` : ''}{c.motivo ? ` · ${c.motivo}` : ''}
                {edita && <form action={quitarCambioTurno}><input type="hidden" name="fecha" value={c.fecha} /><button className="boton-texto">Quitar</button></form>}
              </li>
            ))}
          </ul>
          {edita && (
            <FormularioAccion accion={guardarCambioTurno} boton="Agregar cambio" clase="wa-form-cambio">
              <label>Día<input type="date" name="fecha" min={hoy} /></label>
              <label>Atiende{sel('responsable', null, 'Elegir…')}</label>
              <label>Respaldo{sel('respaldo', null, 'Sin respaldo')}</label>
              <label>Motivo<input name="motivo" maxLength={120} placeholder="Opcional" /></label>
            </FormularioAccion>
          )}
          <p className="wa-ayuda">Vale solo ese día; al siguiente vuelve el turno normal.</p>
        </section>

        <section className="tarjeta">
          <h2>Tipos de contacto</h2>
          <p className="wa-ayuda">Solo cliente y prospecto cuentan para la meta de tiempo de respuesta y de respuesta útil.</p>
          <div className="wa-tipos-fijos">
            {TIPOS_CONTACTO.map((t) => <span key={t.id} className={cuentaMeta(t.id) ? 'cuenta' : undefined}>{cuentaMeta(t.id) ? `✓ ${t.nombre}` : `${t.nombre} · no cuenta`}</span>)}
          </div>
          <h2>Plantillas aprobadas por Meta</h2>
          <p className="wa-ayuda">Pasadas 24 horas desde el último mensaje del cliente, solo se puede escribir con una plantilla aprobada. Se crean en 360dialog.</p>
          {plantillas.error ? <p className="wa-ayuda">{plantillas.error}</p> : plantillas.plantillas.length === 0 ? <p className="wa-ayuda">Todavía no hay plantillas.</p> : (
            <ul className="wa-plantillas">
              {plantillas.plantillas.map((p) => {
                const [txt, cls] = ESTADO_PLANTILLA[String(p.status).toUpperCase()] ?? [String(p.status), 'revision'];
                return <li key={`${p.name}|${p.language}`}><span>{p.name.replace(/_/g, ' ')} · {p.language}</span><span className={`wa-estado-plantilla ${cls}`}>{txt}</span></li>;
              })}
            </ul>
          )}
        </section>
      </div>

      <section className="tarjeta">
        <h2>Respuestas rápidas</h2>
        <p className="wa-ayuda">Textos que el equipo inserta con un clic y puede editar antes de enviar. {'{nombre}'} se cambia por el nombre del contacto y {'{yo}'} por el de quien responde. El precio se inserta desde la lista vigente, nunca escrito a mano.</p>
        <ul className="wa-respuestas">
          {respuestas.map((r) => (
            <li key={r.id} className={r.activo ? undefined : 'apagada'}>
              {edita ? (
                <details>
                  <summary><strong>{r.titulo}</strong><span>{r.texto}</span>{!r.activo && <em>Desactivada</em>}</summary>
                  <FormularioAccion accion={guardarRespuesta} boton="Guardar" clase="wa-form-respuesta">
                    <input type="hidden" name="id" value={r.id} />
                    <label>Título<input name="titulo" maxLength={60} defaultValue={r.titulo} /></label>
                    <label>Texto<textarea name="texto" rows={3} maxLength={1000} defaultValue={r.texto} /></label>
                    <label>Orden<input name="orden" type="number" defaultValue={r.orden} /></label>
                    <label>Estado
                      <select name="activo" defaultValue={r.activo ? 'si' : 'no'}><option value="si">Activa</option><option value="no">Desactivada</option></select>
                    </label>
                  </FormularioAccion>
                </details>
              ) : <div className="wa-respuesta-fila"><strong>{r.titulo}</strong><span>{r.texto}</span></div>}
            </li>
          ))}
        </ul>
        {edita && (
          <details className="wa-nueva-respuesta">
            <summary>+ Nueva respuesta</summary>
            <FormularioAccion accion={guardarRespuesta} boton="Agregar" clase="wa-form-respuesta" cancelar>
              <label>Título<input name="titulo" maxLength={60} placeholder="Ej.: Pedir ubicación" /></label>
              <label>Texto<textarea name="texto" rows={3} maxLength={1000} /></label>
              <label>Orden<input name="orden" type="number" defaultValue={100} /></label>
            </FormularioAccion>
          </details>
        )}
      </section>
    </div>
  );
}

/** Con permiso, horario, alertas y mensaje fuera de horario van en un solo formulario «Guardar cambios». */
function Envoltura({ edita, children }: { edita: boolean; children: React.ReactNode }) {
  return edita
    ? <FormularioAccion accion={guardarReglas} boton="Guardar cambios" clase="wa-reglas-form">{children}</FormularioAccion>
    : <div className="wa-reglas-form">{children}</div>;
}

/** A1: análisis 24/7 con IA (diseño «A1 - configuración: análisis con IA y horario»). */
function TarjetaAnalisis({ a }: { a: EstadoAnalisis }) {
  const gasto = Number(a.gasto_mes ?? 0);
  const limite = Number(a.limite_usd ?? 50);
  const pct = Math.min(100, limite > 0 ? (gasto / limite) * 100 : 0);
  const mes = new Intl.DateTimeFormat('es-BO', { timeZone: 'America/La_Paz', month: 'long' }).format(new Date());
  const sugerir = a.solo_sugerir_hasta ? a.solo_sugerir_hasta.split('-').reverse().slice(0, 2).join('/') : null;
  const contenido = (
    <>
      <h2 className="wa-titulo-interruptor">
        Análisis con IA las 24 horas
        <span className={`wa-estado-analisis${a.activo ? ' activo' : ''}`}>{a.activo ? 'Encendido' : 'Apagado'}</span>
      </h2>
      <p className="wa-ayuda">Cada mensaje que llega, de día o de noche, se lee y se clasifica: resumen, qué quiere, prioridad, tipo de contacto y datos para cotizar. La IA nunca responde al cliente: responden las personas.</p>
      {a.apagado_motivo === 'limite' && <p className="wa-nota-rojo">Se apagó solo al llegar al límite de gasto del mes. Suba el límite para volver a encender.</p>}
      <div className="wa-gasto">
        <div className="wa-gasto-linea"><span>Gasto de {mes}</span><strong>{dolares(gasto)} de {dolares(limite)}</strong></div>
        <div className="wa-gasto-barra" role="progressbar" aria-valuenow={Math.round(pct)} aria-valuemin={0} aria-valuemax={100}><span style={{ width: `${pct}%` }} className={pct >= 80 ? 'alto' : undefined} /></div>
        <small>Al llegar al límite se apaga solo y avisa aquí.</small>
      </div>
      <dl className="wa-analisis-cifras">
        <dt>Analizados hoy</dt><dd>{a.analizados_hoy}</dd>
        <dt>Analizados este mes</dt><dd>{a.analizados_mes}</dd>
        <dt>Corregidos por el equipo</dt><dd>{a.corregidos_mes}</dd>
        <dt>Modelo</dt><dd>{a.modelo === 'claude-opus-5-5' ? 'Claude Opus 5.5' : a.modelo ?? '—'}</dd>
      </dl>
      {sugerir && <p className="wa-nota-oro">Tipo de contacto: solo sugerir hasta el {sugerir} (un clic para confirmar). Después se pone solo cuando la IA está muy segura; «Cliente» siempre lo confirma una persona.</p>}
      {a.errores_hoy > 0 && <p className="wa-nota-gris">{a.errores_hoy} error{a.errores_hoy === 1 ? '' : 'es'} hoy (se reintenta solo){a.ultimo_error ? `: ${a.ultimo_error}` : '.'}</p>}
      {a.puede_configurar && (
        <fieldset className="wa-elegir-estado">
          <legend>¿Analizar los mensajes?</legend>
          <label><input type="radio" name="activo" value="si" defaultChecked={a.activo} /> Encendido: analiza las 24 horas</label>
          <label><input type="radio" name="activo" value="no" defaultChecked={!a.activo} /> Apagado</label>
        </fieldset>
      )}
      <label className="wa-fila-min">Límite de gasto al mes: US$ <input type="number" name="limite" min={5} max={500} step={1} defaultValue={limite} disabled={!a.puede_configurar} /></label>
    </>
  );
  return (
    <section className="tarjeta wa-analisis-config">
      {a.puede_configurar
        ? <FormularioAccion accion={configurarAnalisis} boton="Guardar análisis">{contenido}</FormularioAccion>
        : contenido}
    </section>
  );
}

type EstadoAvisos = {
  config: { escalar_min: number; repetir_min: number; separacion_min: number };
  yo: number;
  personas: { id: string; nombre: string; celulares: number; ultimo_ok: string | null; gerencia: boolean }[] | null;
  semana: { alarmas: number; avisos: number; fallidos: number } | null;
};

/** A2: avisos urgentes al celular (diseño «A2 - configuración: avisos urgentes al celular»). */
function TarjetaAvisos({ a, vapid, silencio }: { a: EstadoAvisos; vapid: string | null; silencio: { desde: string; hasta: string } }) {
  const personas = a.personas ?? [];
  const nadie = a.personas != null && personas.every((p) => p.celulares === 0);
  const cfg = a.config ?? { escalar_min: 30, repetir_min: 30, separacion_min: 15 };
  return (
    <section className="tarjeta wa-avisos">
      <h2>Avisos urgentes al celular</h2>
      <p className="wa-ayuda">Cuando el análisis marca un mensaje como urgente (prospecto con intención de compra, reclamo o cliente con pedido activo) y nadie lo respondió, suena el celular. Llega como notificación aunque el panel esté cerrado.</p>
      {nadie && <div className="wa-franja rojo">Ningún celular tiene los avisos activados: hoy un urgente de la noche no le llega a nadie. Active los avisos en su celular con el botón de abajo.</div>}
      <div className="wa-avisos-grilla">
        <div>
          <h3>Quién recibe</h3>
          <ul className="wa-avisos-reglas">
            <li><strong>En horario de atención:</strong> quien atiende la conversación (o el turno). Si a los {cfg.escalar_min} min sigue sin respuesta, también gerencia.</li>
            <li><strong>Almuerzo, noche, domingo y feriados:</strong> solo gerencia. Si no lo atiende, se repite una vez a los {cfg.repetir_min} min.</li>
            <li><strong>Para no molestar de más:</strong> un aviso por conversación, al menos {cfg.separacion_min} min entre avisos al mismo celular. «Lo veo a la apertura» y «No es urgente» lo callan.</li>
          </ul>
          {a.semana && (
            <p className="wa-ayuda">Últimos 7 días: {a.semana.alarmas} urgente{a.semana.alarmas === 1 ? '' : 's'} · {a.semana.avisos} aviso{a.semana.avisos === 1 ? '' : 's'} enviado{a.semana.avisos === 1 ? '' : 's'}{a.semana.fallidos ? ` · ${a.semana.fallidos} fallido${a.semana.fallidos === 1 ? '' : 's'}` : ''}.</p>
          )}
        </div>
        <div>
          <h3>Este celular</h3>
          <ActivarAvisos vapid={vapid} silencio={silencio}
            texto="Recibirá los WhatsApp urgentes que le tocan según las reglas de la izquierda. Actívelo en cada celular donde tenga el panel instalado." />
          {a.yo > 0 ? (
            <FormularioAccion accion={avisoPrueba} boton="Enviarme un aviso de prueba">
              <p className="wa-ayuda">Tiene avisos activos en {a.yo} celular{a.yo === 1 ? '' : 'es'}.</p>
            </FormularioAccion>
          ) : <p className="wa-ayuda">Cuando active los avisos podrá enviarse un aviso de prueba.</p>}
        </div>
      </div>
      {a.personas != null && (
        <>
          <h3>Celulares del equipo</h3>
          <table className="tabla wa-avisos-tabla">
            <thead><tr><th>Persona</th><th>Recibe</th><th>Celulares con avisos</th><th>Último aviso entregado</th></tr></thead>
            <tbody>
              {personas.map((p) => (
                <tr key={p.id}>
                  <td>{p.nombre}</td>
                  <td>{p.gerencia ? 'Todo fuera de horario + escaladas' : 'Lo suyo en horario'}</td>
                  <td className={p.celulares ? '' : 'wa-texto-rojo'}>{p.celulares ? p.celulares : 'Ninguno'}</td>
                  <td>{p.ultimo_ok ? `${fechaLaPaz(p.ultimo_ok)} ${horaLaPaz(p.ultimo_ok)}` : '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </>
      )}
    </section>
  );
}
