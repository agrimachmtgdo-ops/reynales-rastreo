import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import BotonCopiar from '@/componentes/BotonCopiar';
import { TIPOS_CONTACTO, cuentaMeta, dolares, fechaLaPaz, horaLaPaz, tramosDe, type EstadoAnalisis } from '@/lib/whatsapp';
import ActivarAvisos from '../../../pendientes/ActivarAvisos';
import TarjetaAtencion, { type DatosReglasAtencion } from './TarjetaAtencion';
import { avisoPrueba, configurarAnalisis, guardarAvisos, guardarCambioTurno, guardarReglas, guardarRespuesta, leerPlantillas, quitarCambioTurno } from '../acciones';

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
    return <><AvisoLectura /><section className="tarjeta"><h1>Reglas de atención</h1><p>Solo administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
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
  // B7: reglas de atención comercial (sin la migración 20271006000100 falla y no se muestra la tarjeta).
  const { data: atencionData } = await supabase.rpc('wa_reglas_atencion');
  const atencion = (atencionData ?? null) as DatosReglasAtencion | null;
  const silencio = { desde: '19:00', hasta: '07:00', ...((silencioData?.valor ?? {}) as { desde?: string; hasta?: string }) };
  if (errResp) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Reglas de atención</h1><div className="mensaje-error">{mensajeLectura('esta información', errResp)}</div></section></>;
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
  const fueraTexto = typeof conf.whatsapp_fuera_horario === 'string' ? conf.whatsapp_fuera_horario : '';
  const sel = (name: string, valor: string | null | undefined, vacio: string) => (
    <select name={name} defaultValue={valor ?? ''} disabled={!edita}>
      <option value="">{vacio}</option>
      {equipo.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
    </select>
  );

  return (
    <>
    <AvisoLectura />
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
              <label className="wa-fila-min oro"><input type="number" name="escalar" min={10} max={240} defaultValue={Number(conf.whatsapp_escalar_min ?? 60)} disabled={!edita} /> min: queda «Sin dueño» y se avisa a la encargada de turno; cualquiera puede tomarla</label>
              <label className="wa-fila-min">Si la dueña es la encargada, se avisa a {sel('escalar_a', typeof conf.whatsapp_escalar_a === 'string' ? conf.whatsapp_escalar_a : null, 'Elegir…')}</label>
              <p className="wa-nota-gris">La bandeja, las cifras y el celular usan esta misma regla: ámbar desde el aviso, rojo y sin dueño desde la hora. Los chats de prueba no cuentan.</p>
              <p className="wa-ayuda">El reloj solo corre en horario de atención. Un mensaje del sábado a las 13:00 empieza a contar el lunes a las 8:00; uno de las 12:30 empieza a las 14:00.</p>
            </section>

            <section className="tarjeta">
              <h2 className="wa-titulo-interruptor">
                Mensaje fuera de horario
                <label className="wa-interruptor"><input type="checkbox" name="fuera_activo" value="si" defaultChecked={fueraActivo} disabled={!edita} /> <span>{fueraActivo ? 'Encendido' : 'Apagado'}</span></label>
              </h2>
              {/* Entrega 2: el texto se arma solo con el horario de la izquierda; la IA lee ese mismo horario. */}
              <p className="wa-ayuda">Se arma solo con el horario de la izquierda: si cambia el horario y guarda, el texto cambia también.</p>
              <div className="wa-texto-automatico" aria-label="Mensaje fuera de horario">{fueraTexto || 'Cargue el horario para armar el mensaje.'}</div>
              <p className="wa-texto-verde">✓ La IA lee este mismo horario: si lo cambia aquí, ella también.</p>
              <p className="wa-ayuda">Se envía una sola vez por conversación cada 12 horas. No cuenta como respuesta.</p>
              {fueraTexto && (
                <div className="wa-tarea-suya">
                  <span>Tarea suya (2 min): pegue este mismo texto en el mensaje de ausencia de la app WhatsApp Business del celular.</span>
                  <BotonCopiar texto={fueraTexto} etiqueta="Copiar texto" />
                </div>
              )}
              <p className="wa-nota-rojo">Apague el mensaje de ausencia de la app WhatsApp Business del celular el mismo día que encienda este, para que el cliente no reciba dos.</p>
              <p className="wa-nota-oro">Abra la app WhatsApp Business del celular al menos cada 13 días: si pasan 14 sin abrirla, el panel pierde la conexión.</p>
            </section>
          </div>
        </div>
      </Envoltura>

      {analisis && <TarjetaAnalisis a={analisis} />}

      {atencion && <TarjetaAtencion r={atencion} edita={edita} equipo={equipo} personas={avisos?.personas ?? null} />}

      {avisos && <TarjetaAvisos a={avisos} vapid={typeof vapid === 'string' && vapid ? vapid : null} silencio={silencio} edita={edita} analisis={analisis} nombre={nombre} />}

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
    </>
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
      {a.apagado_motivo === 'limite' && <p className="wa-nota-rojo">Se apagó solo al llegar al límite de gasto del mes. Suba el límite para volver a encender, o se encenderá solo el día 1.</p>}
      <div className="wa-gasto">
        {a.gasto_audios != null && (
          <>
            <div className="wa-gasto-linea"><span>Análisis (Claude)</span><span>{dolares(Number(a.gasto_analisis ?? gasto - Number(a.gasto_audios)))}</span></div>
            <div className="wa-gasto-linea"><span>Audios (OpenAI)</span><span>{dolares(Number(a.gasto_audios))}</span></div>
          </>
        )}
        <div className="wa-gasto-linea"><span>Total de {mes}</span><strong>{dolares(gasto)} de {dolares(limite)}</strong></div>
        <div className="wa-gasto-barra" role="progressbar" aria-valuenow={Math.round(pct)} aria-valuemin={0} aria-valuemax={100}><span style={{ width: `${pct}%` }} className={pct >= 80 ? 'alto' : undefined} /></div>
        <small>El límite cuenta análisis y audios. Al 80 % avisa; al llegar al límite se apaga solo, suena una alarma y el día 1 vuelve a encenderse.</small>
      </div>
      <dl className="wa-analisis-cifras">
        <dt>Analizados hoy</dt><dd>{a.analizados_hoy}</dd>
        <dt>Analizados este mes</dt><dd>{a.analizados_mes}</dd>
        <dt>Corregidos por el equipo</dt><dd>{a.corregidos_mes}</dd>
        <dt>Modelo</dt><dd>{a.modelo === 'claude-opus-5-5' ? 'Claude Opus 5.5' : a.modelo ?? '—'}</dd>
      </dl>
      {sugerir && <p className="wa-nota-oro">Tipo de contacto: solo sugerir hasta el {sugerir} (un clic para confirmar). Después se pone solo cuando la IA está muy segura; «Cliente» siempre lo confirma una persona.</p>}
      {a.errores_hoy > 0 && <p className="wa-nota-gris">{a.errores_hoy} error{a.errores_hoy === 1 ? '' : 'es'} hoy (se reintenta solo hasta 3 veces){a.ultimo_error ? `: ${a.ultimo_error}` : '.'}</p>}
      {Number(a.sin_analizar ?? 0) > 0 && (
        <p className="wa-nota-rojo">{a.sin_analizar} conversación{a.sin_analizar === 1 ? '' : 'es'} con mensajes sin analizar (la IA falló 3 veces). En la bandeja figuran como «Sin analizar», con el botón Reintentar.</p>
      )}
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
  reciben?: string[] | null;
  final?: string | null;
  personas: { id: string; nombre: string; celulares: number; ultimo_ok: string | null; gerencia: boolean; perfiles?: string[]; recibe?: boolean }[] | null;
  fallos?: { analisis: number; audios: number; ultimo_error_analisis: string | null; ultimo_error_audio: string | null } | null;
  semana: { alarmas: number; avisos: number; fallidos: number } | null;
};

const PERFIL: Record<string, string> = { administrador: 'administrador', gerencia: 'gerencia', comercial: 'comercial' };

/** A2 + entrega 1 «Avisos confiables» (diseño «Entrega 1 - Reglas de atención: avisos confiables»). */
function TarjetaAvisos({ a, vapid, silencio, edita, analisis, nombre }: {
  a: EstadoAvisos; vapid: string | null; silencio: { desde: string; hasta: string }; edita: boolean;
  analisis: EstadoAnalisis | null; nombre: (id: string | null | undefined) => string;
}) {
  const personas = a.personas ?? [];
  const cfg = a.config ?? { escalar_min: 30, repetir_min: 30, separacion_min: 15 };
  const esc = Number(cfg.escalar_min ?? 30);
  const reciben = new Set(a.reciben ?? []);
  const conCelular = personas.filter((p) => p.celulares > 0).length;
  const nadieDeNoche = a.personas != null && !personas.some((p) => reciben.has(p.id) && p.celulares > 0);
  const fallos = a.fallos ?? null;
  const fallosSeguidos = Math.max(fallos?.analisis ?? 0, fallos?.audios ?? 0);
  const gasto = Number(analisis?.gasto_mes ?? 0);
  const limite = Number(analisis?.limite_usd ?? 50);
  const lista = (
    <ul className="wa-reciben">
      {personas.map((p) => (
        <li key={p.id}>
          <label>
            <input type="checkbox" name="recibe" value={p.id} defaultChecked={reciben.has(p.id)} disabled={!edita} />
            <span className="wa-reciben-nombre">{p.nombre}</span>
          </label>
          <span className="wa-ayuda">{(p.perfiles ?? []).filter((x) => PERFIL[x]).map((x) => PERFIL[x]).join(' · ')}</span>
          <span className={p.celulares ? 'wa-texto-verde' : 'wa-texto-rojo'}>{p.celulares ? 'Celular activo' : 'Sin activar'}</span>
        </li>
      ))}
    </ul>
  );
  return (
    <section className="tarjeta wa-avisos">
      <h2>Avisos</h2>
      <p className="wa-ayuda">Quién recibe cada aviso, cuándo se escala y qué pasa si algo falla.</p>
      <div className="wa-avisos-estado" role="status">
        <strong>Estado ahora</strong>
        <span className={analisis?.activo ? 'ok' : 'mal'}>● Análisis {analisis?.activo ? 'encendido' : 'apagado'}</span>
        <span className={fallosSeguidos >= 3 ? 'mal' : 'ok'}>● {fallosSeguidos ? `${fallosSeguidos} fallo${fallosSeguidos === 1 ? '' : 's'} seguido${fallosSeguidos === 1 ? '' : 's'}` : 'Sin fallos'}</span>
        {a.personas != null && <span className={conCelular === personas.length ? 'ok' : 'aviso'}>● Celulares con avisos: {conCelular} de {personas.length}</span>}
        {analisis && <span>Gasto del mes: {dolares(gasto)} de {dolares(limite)}</span>}
      </div>
      {nadieDeNoche && <div className="wa-franja rojo">Nadie de la lista «Quién recibe fuera de horario» tiene el celular activo: ningún urgente de la noche sonaría.</div>}

      <div className="wa-avisos-grilla">
        <div>
          <h3>1. Quién recibe fuera de horario</h3>
          <p className="wa-ayuda">Almuerzo, noche, domingo y feriado. También reciben el resumen de las 7:30 y las alarmas del análisis con IA.</p>
          {a.personas == null ? <p className="wa-ayuda">Solo administración y gerencia ven esta lista.</p>
            : edita ? <FormularioAccion accion={guardarAvisos} boton="Guardar quién recibe">{lista}</FormularioAccion> : lista}
        </div>
        <div>
          <h3>2. Sin dueño en horario (una sola regla)</h3>
          <ol className="wa-escalada-pasos">
            <li><strong>Llega el mensaje</strong><span>Avisa a quien atiende la conversación.</span></li>
            <li><strong>Sin respuesta en {esc} min → Sin dueño</strong><span>Se avisa a la encargada de turno y cualquiera puede tomarla.</span></li>
            <li><strong>Si la dueña es la encargada → {primerNombreDe(nombre(a.final))}</strong><span>Solo cuentan minutos de horario.</span></li>
          </ol>
          <p className="wa-ayuda">La bandeja y el celular usan esta misma regla. Los minutos y «Después pasa a» se cambian arriba, en «Alertas por tiempo sin responder».</p>
        </div>
      </div>

      <div className="wa-avisos-grilla tres">
        <div>
          <h3>3. Qué cuenta como urgente</h3>
          <ul className="wa-avisos-reglas">
            <li>Prospecto nuevo con intención clara de comprar.</li>
            <li>Reclamo de un cliente.</li>
            <li>Cliente con pedido activo que pregunta por su envío o pago.</li>
            <li>Cliente con un camión o envío en los últimos 15 días que pregunta por él.</li>
            <li>Mensaje de un cliente que habla de chofer, camión, descarga o frontera.</li>
          </ul>
          <p className="wa-ayuda">Compañeros, proveedores y «otro» nunca suenan.</p>
        </div>
        <div>
          <h3>4. Gasto de la IA</h3>
          <ul className="wa-avisos-reglas">
            <li>Al 80 % del límite: aviso en Pendientes y al celular de quien recibe.</li>
            <li>Al 100 %: se apaga y suena la alarma «Análisis IA apagado».</li>
            <li>El día 1 de cada mes vuelve a encenderse solo (si lo apagó el límite, no una persona).</li>
          </ul>
        </div>
        <div>
          <h3>5. Audios y fallos</h3>
          <p className="wa-ayuda">Audios con OpenAI gpt-transcribe (el modelo anterior se apaga el 26-feb-2027).</p>
          {fallos && (
            <dl className="wa-analisis-cifras">
              <dt>Análisis: fallos seguidos</dt><dd className={fallos.analisis >= 3 ? 'wa-texto-rojo' : undefined}>{fallos.analisis}</dd>
              <dt>Audios: fallos seguidos</dt><dd className={fallos.audios >= 3 ? 'wa-texto-rojo' : undefined}>{fallos.audios}</dd>
            </dl>
          )}
          <p className="wa-ayuda">Si fallan 3 seguidos suena una alarma: puede faltar saldo o una clave vencida (Anthropic u OpenAI).</p>
        </div>
      </div>

      <div className="wa-avisos-grilla">
        <div>
          <h3>Para no molestar de más</h3>
          <ul className="wa-avisos-reglas">
            <li>Un aviso por conversación; fuera de horario se repite una vez a los {cfg.repetir_min} min.</li>
            <li>Al menos {cfg.separacion_min} min entre avisos al mismo celular. «Lo veo a la apertura» y «No es urgente» lo callan.</li>
          </ul>
          {a.semana && (
            <p className="wa-ayuda">Últimos 7 días: {a.semana.alarmas} urgente{a.semana.alarmas === 1 ? '' : 's'} · {a.semana.avisos} aviso{a.semana.avisos === 1 ? '' : 's'} enviado{a.semana.avisos === 1 ? '' : 's'}{a.semana.fallidos ? ` · ${a.semana.fallidos} fallido${a.semana.fallidos === 1 ? '' : 's'}` : ''}.</p>
          )}
        </div>
        <div>
          <h3>Este celular</h3>
          <ActivarAvisos vapid={vapid} silencio={silencio}
            texto="Recibirá los avisos que le tocan según estas reglas. Actívelo en cada celular donde tenga el panel instalado." />
          {a.yo > 0 ? (
            <FormularioAccion accion={avisoPrueba} boton="Enviarme un aviso de prueba">
              <p className="wa-ayuda">Tiene avisos activos en {a.yo} celular{a.yo === 1 ? '' : 'es'}.</p>
            </FormularioAccion>
          ) : <p className="wa-ayuda">Cuando active los avisos podrá enviarse un aviso de prueba.</p>}
        </div>
      </div>
    </section>
  );
}

function primerNombreDe(n: string) {
  return n === '—' ? 'la persona elegida' : n.split(' ')[0];
}
