'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';
import { mensajePin, type RespuestaPin } from '@/lib/turnos';
import { PUNTOS_ENTREGA } from '@/lib/operacionTurno';

type Resultado = ResultadoFormulario & { pidePin?: boolean; sinSesion?: boolean; retenido?: boolean };
const texto = (f: FormData, k: string) => String(f.get(k) ?? '').trim();

/** Sesión vencida: la cola se detiene sin marcar nada. Un rechazo con texto propio de la base se muestra tal cual. */
function deBase(error: { code?: string; message: string }): Resultado {
  if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Esta función todavía no está habilitada. Avise al administrador del sistema.' };
  if ((error.code === '42501' && /^permission denied/i.test(error.message)) || error.code === 'PGRST301' || error.code === 'PGRST303' || /jwt/i.test(error.message)) {
    return { ok: false, mensaje: 'La sesión venció o no tiene permiso: inicie sesión de nuevo.', sinSesion: true };
  }
  return { ok: false, mensaje: mensajeError(error) };
}
function refrescar(turnoId: string) {
  for (const r of [`/planta/${turnoId}`, `/planta/${turnoId}/cerrar`, '/planta', '/produccion/operacion', `/produccion/operacion/${turnoId}`]) revalidatePath(r);
}
async function llamar(turnoId: string, f: string, p: Record<string, unknown>, ok: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc(f, p);
  if (error) return deBase(error);
  // Las funciones con firma devuelven el estado del PIN en lugar de un error.
  const r = data as { estado?: string; repetido?: boolean; retenido?: boolean } | null;
  if (r?.estado && !['ok', 'repetido', 'confirmada'].includes(r.estado)) return { ok: false, mensaje: mensajePin(r as RespuestaPin) ?? 'No se pudo comprobar la firma.', campo: 'pin', errorCampo: 'Revise el PIN.' };
  refrescar(turnoId);
  if (r?.retenido) return { ok: true, retenido: true, mensaje: 'Recibido: espera la regularización del inventario.' };
  return { ok: true, mensaje: r?.repetido || r?.estado === 'repetido' ? 'Ya estaba registrado: no se hizo dos veces.' : ok };
}

/** Cuenta con la que se enviaría ahora la cola. null si la sesión venció. */
export async function quienEnvia(): Promise<string | null> {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.auth.getClaims();
  return data?.claims?.sub ?? null;
}

/** Un registro de la cola de la operación de turno. El identificador evita que se guarde dos veces. */
export async function registrarOperacion(turnoId: string, evento: Record<string, unknown> & { uid: string; tipo: string }): Promise<Resultado> {
  if (evento.tipo === 'op_ingrediente') {
    const { metodo, tipo: _t, ...e } = evento;
    return llamar(turnoId, 'op_ingrediente_registrar', { p_turno: turnoId, p_evento: { ...e, tipo: 'consumo' }, p_metodo: metodo ?? null }, 'Ingrediente registrado.');
  }
  return llamar(turnoId, 'op_turno_registrar', { p_turno: turnoId, p_evento: evento }, 'Registrado.');
}
export async function informarCola(dispositivo: string, turnos: Record<string, number>): Promise<boolean> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('op_turno_cola_informar', { p_dispositivo: dispositivo, p_turnos: turnos });
  return !error;
}
/** Permiso, con vencimiento, para seguir anotando este turno en este equipo si se reinicia sin señal. */
export async function permisoRecuperacion(turnoId: string, dispositivo: string): Promise<{ activo: boolean; vence?: string }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('op_turno_recuperacion', { p_turno: turnoId, p_dispositivo: dispositivo });
  return error ? { activo: false } : (data as { activo: boolean; vence?: string });
}
/** Lo que llegó de antes del corte: aplicarlo, darlo por incluido en lo contado o descartarlo. Decide otra persona. */
export async function regularizarCorte(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('op_corte_regularizar', { p_id: id, p_decision: texto(f, 'decision') || null, p_motivo: texto(f, 'motivo') });
  if (error) return deBase(error);
  revalidatePath('/produccion/operacion');
  return { ok: true, mensaje: 'Decisión guardada con su fundamento.' };
}
export async function anularOperacion(turnoId: string, uid: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return llamar(turnoId, 'op_turno_anular', { p_turno: turnoId, p_uid: uid, p_motivo: texto(f, 'motivo') }, 'Anulado. El registro anterior queda en el historial.');
}

/** Entrega con la firma del jefe saliente. Las tareas llegan como texto_0, responsable_0, … */
export async function entregarTurno(turnoId: string, uid: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const estado_linea = Object.fromEntries(Object.keys(PUNTOS_ENTREGA).map((k) => [k, texto(f, `punto_${k}`)]));
  const vacio = Object.entries(PUNTOS_ENTREGA).find(([k]) => estado_linea[k]!.length < 2);
  if (vacio) return { ok: false, mensaje: `Complete «${vacio[1]}». Si no hay nada que informar, marque «Sin novedad».`, campo: `punto_${vacio[0]}`, errorCampo: 'Dato obligatorio.' };
  const tareas: { texto: string; responsable: string }[] = [];
  for (let i = 0; i < 20; i += 1) {
    const t = texto(f, `tarea_${i}`), r = texto(f, `responsable_${i}`);
    if (t || r) tareas.push({ texto: t, responsable: r });
  }
  return llamar(turnoId, 'op_relevo_entregar', {
    p_turno: turnoId, p_jefe: texto(f, 'jefe_id') || null, p_pin: texto(f, 'pin'),
    p_datos: { uid, estado_linea, tareas, en_marcha: f.getAll('en_marcha').map(String), hora_entrega: texto(f, 'hora_entrega') || null },
  }, 'Turno entregado. Falta que lo reciba el jefe entrante.');
}
export async function recibirTurno(turnoId: string, relevoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const c = texto(f, 'conforme');
  return llamar(turnoId, 'op_relevo_recibir', { p_relevo: relevoId, p_jefe: texto(f, 'jefe_id') || null, p_pin: texto(f, 'pin'), p_conforme: c === 'si' ? true : c === 'no' ? false : null, p_observacion: texto(f, 'observacion') || null },
    'Turno recibido.');
}
export async function continuarTurno(turnoId: string, relevoId: string, jefeId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return llamar(turnoId, 'op_relevo_continuar', { p_relevo: relevoId, p_turno: turnoId, p_jefe: jefeId, p_pin: texto(f, 'pin'), p_motivo: texto(f, 'motivo'), p_hora: texto(f, 'hora') || null },
    'Continuidad registrada. Falta la ratificación de un supervisor.');
}
export async function ratificarContinuidad(turnoId: string, relevoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const c = texto(f, 'conforme');
  return llamar(turnoId, 'op_relevo_ratificar', { p_relevo: relevoId, p_conforme: c === 'si' ? true : c === 'no' ? false : null, p_nota: texto(f, 'nota') || null }, 'Revisión de la continuidad guardada.');
}
export async function justificarControl(turnoId: string, clave: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return llamar(turnoId, 'op_turno_justificar', { p_turno: turnoId, p_clave: clave, p_motivo: texto(f, 'motivo') }, 'Justificación guardada. Si el dato cambia, se pide otra vez.');
}
export async function descartarCola(turnoId: string, dispositivo: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return llamar(turnoId, 'op_turno_cola_descartar', { p_turno: turnoId, p_dispositivo: dispositivo, p_motivo: texto(f, 'motivo') }, 'Los pendientes de ese equipo ya no impiden el cierre.');
}

/** Fotografía: se reserva el lugar, sube el archivo desde el equipo y al final se confirma que llegó. */
export async function reservarFoto(turnoId: string, d: { uid: string; asunto: string; nota: string | null; tomado_en: string; bytes: number; tipo_archivo: string; referencia_uid?: string | null }): Promise<{ ok: true; estado: string; ruta: string } | { ok: false; mensaje: string; sinSesion?: boolean }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('op_evidencia_reservar', { p_turno: turnoId, p_datos: d });
  if (error) { const r = deBase(error); return { ok: false, mensaje: r.mensaje, sinSesion: r.sinSesion }; }
  const r = data as { estado: string; ruta: string };
  return { ok: true, estado: r.estado, ruta: r.ruta };
}
export async function confirmarFoto(turnoId: string, uid: string): Promise<Resultado> {
  return llamar(turnoId, 'op_evidencia_confirmar', { p_uid: uid }, 'Fotografía guardada.');
}

const RUTA_CONTROLES = '/produccion/operacion/controles';
/** Control técnico nuevo, o una versión nueva de uno vigente: las lecturas anteriores conservan sus límites. */
export async function guardarControl(reemplaza: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const numero = (k: string) => { const v = texto(f, k).replace(',', '.'); return v || null; };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('op_control_guardar', { p_datos: {
    reemplaza_id: reemplaza, linea_id: texto(f, 'linea_id'), equipo_id: texto(f, 'equipo_id') || null, nombre: texto(f, 'nombre'), unidad: texto(f, 'unidad'), instrumento: texto(f, 'instrumento'),
    procedimiento: texto(f, 'procedimiento'), frecuencia_min: numero('frecuencia_min'), minimo: numero('minimo'), maximo: numero('maximo'), energia: f.get('energia') === 'si',
  } });
  if (error) return deBase(error);
  revalidatePath(RUTA_CONTROLES);
  return { ok: true, mensaje: reemplaza ? 'Versión nueva guardada. Lo ya medido conserva sus límites.' : 'Control técnico guardado.' };
}
export async function retirarControl(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('op_control_retirar', { p_id: id, p_motivo: texto(f, 'motivo') });
  if (error) return deBase(error);
  revalidatePath(RUTA_CONTROLES);
  return { ok: true, mensaje: 'Control retirado. Sus lecturas se conservan.' };
}
