'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerLecturas, mensajePin, type RespuestaPin } from '@/lib/turnos';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function errorBase(error: { code?: string; message: string }): Resultado {
  if (error.code === 'PGRST202' || error.code === '42883') {
    return { ok: false, mensaje: 'Falta aplicar en Supabase la migración de turnos (20270312000100_turnos_planta.sql).' };
  }
  return { ok: false, mensaje: error.message.replace(/^.*?ERROR:\s*/, '') };
}

/** Firma común: jefe y PIN. */
function firma(f: FormData): { jefe: string; pin: string } | Resultado {
  const jefe = texto(f, 'jefe_id');
  if (!jefe) return { ok: false, mensaje: 'Elija el jefe de turno.', campo: 'jefe_id', errorCampo: 'Dato obligatorio.' };
  const pin = texto(f, 'pin');
  if (!pin || !/^[0-9]{4,6}$/.test(pin)) return { ok: false, mensaje: 'Escriba el PIN del jefe de turno (4 a 6 números).', campo: 'pin', errorCampo: 'De 4 a 6 números.' };
  return { jefe, pin };
}

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: abre el turno de una línea con la firma del jefe y las lecturas de energía. */
export async function abrirTurno(lineaId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const turno = texto(f, 'turno_id');
  if (!turno) return { ok: false, mensaje: 'Elija el turno.', campo: 'turno_id', errorCampo: 'Dato obligatorio.' };
  const { lecturas, error: errLectura } = leerLecturas(f);
  if (errLectura) return { ok: false, mensaje: 'Escriba la lectura del medidor tal como aparece (solo números).', campo: errLectura.campo, errorCampo: 'Revise la lectura.' };
  const fir = firma(f);
  if ('ok' in fir) return fir;

  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('abrir_turno', {
    p_linea: lineaId, p_turno: turno, p_fecha: texto(f, 'fecha'), p_jefe: fir.jefe, p_pin: fir.pin, p_lecturas: lecturas,
  });
  if (error) return errorBase(error);
  const r = data as RespuestaPin;
  const m = mensajePin(r);
  if (m) return { ok: false, mensaje: m, campo: r.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: r.estado === 'jefe_inactivo' ? 'Jefe inactivo.' : 'Revise el PIN.' };
  revalidatePath('/planta');
  revalidatePath('/produccion/turnos');
  redirect(`/planta/${r.turno_id}`);
}

/** Cierra y entrega el turno: lecturas finales, novedades y firma del jefe que cierra. */
export async function cerrarTurno(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const { lecturas, error: errLectura } = leerLecturas(f);
  if (errLectura) return { ok: false, mensaje: 'Escriba la lectura final del medidor (solo números).', campo: errLectura.campo, errorCampo: 'Revise la lectura.' };
  const novedades = texto(f, 'novedades');
  if (novedades && novedades.length > 1000) return { ok: false, mensaje: 'Las novedades van hasta 1.000 letras.', campo: 'novedades', errorCampo: 'Demasiado largo.' };
  const fir = firma(f);
  if ('ok' in fir) return fir;

  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('cerrar_turno', {
    p_turno: turnoId, p_jefe: fir.jefe, p_pin: fir.pin, p_novedades: novedades, p_lecturas: lecturas,
  });
  if (error) return errorBase(error);
  const r = data as RespuestaPin;
  const m = mensajePin(r);
  if (m) return { ok: false, mensaje: m, campo: r.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: r.estado === 'jefe_inactivo' ? 'Jefe inactivo.' : 'Revise el PIN.' };
  revalidatePath('/planta');
  revalidatePath('/produccion/turnos');
  redirect(`/planta?cerrado=${turnoId}`);
}

/** PRODUCCIÓN O ADMINISTRADOR: aprueba un turno cerrado. */
export async function aprobarTurno(turnoId: string, _?: Resultado | null, _f?: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('aprobar_turno', { p_turno: turnoId });
  if (error) return errorBase(error);
  revalidatePath('/produccion/turnos');
  return { ok: true, mensaje: 'Turno aprobado.' };
}

/** ADMINISTRADOR o GERENCIA: reabre un turno cerrado o aprobado, con motivo. Vuelve a la tableta para corregir. */
export async function reabrirTurno(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba por qué se reabre el turno.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('reabrir_turno', { p_turno: turnoId, p_motivo: motivo.slice(0, 300) });
  if (error) return errorBase(error);
  revalidatePath('/produccion/turnos');
  revalidatePath('/planta');
  return { ok: true, mensaje: 'Turno reabierto. La línea puede corregirlo y cerrarlo de nuevo.' };
}

/** Lo que la tableta manda al registrar un evento (lo arma la pantalla Registrar). */
export interface EventoNuevo {
  uid: string; tipo: 'consumo' | 'merma' | 'parada' | 'humedad' | 'energia' | 'nota';
  kg?: number | null; silo_id?: string | null; lote_id?: string | null; clase?: string | null; etapa_id?: string | null;
  equipo_id?: string | null; motivo_id?: string | null; minutos?: number | null; valor?: number | null; estimada?: boolean; nota?: string | null;
  /** Merma (T1a): descarte, alimento_animal, harina o reproceso. Sin destino, la base toma el del motivo. */
  destino?: string | null;
}

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: registra un evento del turno. Un envío repetido (mismo uid) no se duplica. */
export async function registrarEvento(turnoId: string, evento: EventoNuevo): Promise<Resultado> {
  if (!/^[0-9a-f-]{36}$/i.test(evento.uid)) return { ok: false, mensaje: 'Falta el identificador del evento. Recargue la pantalla.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_evento_turno', { p_turno: turnoId, p_evento: evento });
  if (error) return errorBase(error);
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath('/produccion/turnos');
  return { ok: true, mensaje: 'Registrado.' };
}

/** Anula un evento con motivo (un consumo devuelve los kg a sus lotes). */
export async function anularEvento(eventoId: string, turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 3) return { ok: false, mensaje: 'Escriba por qué se anula (ej. un cero de más).', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_evento_turno', { p_evento: eventoId, p_motivo: motivo.slice(0, 300) });
  if (error) return errorBase(error);
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath(`/produccion/turnos/${turnoId}`);
  revalidatePath('/produccion/turnos');
  return { ok: true, mensaje: 'Anulado.' };
}

export interface EnvasadoNuevo {
  uid: string; producto_id: string; presentacion: string; unidades?: number | null; kg?: number | null; jefe_id: string; pin: string; nota?: string | null;
}
export interface TransferenciaNueva { uid: string; producto_id: string; silo_id: string; kg: number; nota?: string | null }
export type ResultadoLote = Resultado & { codigo?: string };

const sinMigracionEnvasado = (error: { code?: string; message: string }) =>
  error.code === 'PGRST202' || error.code === '42883'
    ? { ok: false as const, mensaje: 'Falta aplicar en Supabase la migración de envasado (20270314000100_envasado_turno.sql).' }
    : errorBase(error);

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: envasa con la firma del jefe; suma al lote del turno o crea uno «en análisis». */
export async function envasar(turnoId: string, datos: EnvasadoNuevo): Promise<ResultadoLote> {
  if (!/^[0-9a-f-]{36}$/i.test(datos.uid)) return { ok: false, mensaje: 'Falta el identificador del evento. Recargue la pantalla.' };
  if (!/^[0-9]{4,6}$/.test(datos.pin)) return { ok: false, mensaje: 'Escriba el PIN del jefe de turno (4 a 6 números).' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('envasar_turno', { p_turno: turnoId, p_datos: datos });
  if (error) return sinMigracionEnvasado(error);
  const r = data as RespuestaPin & { codigo?: string };
  const aviso = mensajePin(r);
  if (aviso) return { ok: false, mensaje: aviso };
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath('/produccion/turnos');
  revalidatePath('/lotes');
  return { ok: true, mensaje: 'Envasado registrado.', codigo: r.codigo };
}

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: pasa subproducto de la línea a un silo (lote de clase subproducto). */
export async function transferir(turnoId: string, datos: TransferenciaNueva): Promise<ResultadoLote> {
  if (!/^[0-9a-f-]{36}$/i.test(datos.uid)) return { ok: false, mensaje: 'Falta el identificador del evento. Recargue la pantalla.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('transferir_subproducto', { p_turno: turnoId, p_datos: datos });
  if (error) return sinMigracionEnvasado(error);
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath('/produccion/turnos');
  return { ok: true, mensaje: 'Transferencia registrada.', codigo: (data as { codigo?: string })?.codigo };
}
