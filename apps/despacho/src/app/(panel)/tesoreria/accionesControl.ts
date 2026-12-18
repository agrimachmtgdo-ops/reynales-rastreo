'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerMonto } from '@/lib/tesoreria';
import { mensajeError } from '@/lib/errores';

/**
 * ERP · E3 · arqueo de caja, conciliación de banco, partidas y plazos de control.
 * Las reglas viven en la base: 20280204000100_erp_e3_arqueo_conciliacion.sql.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de arqueo y conciliación (20280204000100_erp_e3_arqueo_conciliacion.sql).';
  }
  return mensajeError(error);
}

function refrescar() {
  revalidatePath('/tesoreria/arqueo');
  revalidatePath('/tesoreria/conciliar');
  revalidatePath('/tesoreria/revisar');
  revalidatePath('/tesoreria/libro');
}

async function rpc(nombre: string, args: Record<string, unknown>, ok: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(nombre, args);
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: ok };
}

export type RespuestaControl = { ok: true; mensaje: string } | { ok: false; mensaje: string };

export interface DatosArqueo {
  cuenta_id: string; fecha: string; motivo: string; custodio_id: string | null;
  denominaciones: Record<string, number>; explicacion: string | null; responsable_id: string | null; vence: string | null;
  evidencia_ruta: string | null;
}

export async function registrarArqueo(datos: DatosArqueo): Promise<RespuestaControl> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_arqueo', { p_datos: datos });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Arqueo guardado.' };
}

export async function resolverArqueo(id: string, accion: 'sin_ajuste' | 'ajustar', _prev: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('resolver_arqueo', { p_id: id, p_accion: accion, p_nota: texto(f, 'nota') },
    accion === 'ajustar' ? 'Ajuste enviado: lo aprueba otra persona en Por revisar.' : 'Diferencia resuelta sin ajuste.');
}

export async function agregarPartida(cuenta: string, _prev: Resultado | null, f: FormData): Promise<Resultado> {
  const valor = leerMonto(texto(f, 'monto'));
  if (valor === null || valor <= 0) return { ok: false, mensaje: 'Escriba el monto.' };
  return rpc('agregar_partida_banco', {
    p_datos: {
      cuenta_id: cuenta, fecha: texto(f, 'fecha'), descripcion: texto(f, 'descripcion'), direccion: texto(f, 'direccion'),
      monto: valor, responsable_id: texto(f, 'responsable_id'), vence: texto(f, 'vence'),
    },
  }, 'Partida agregada.');
}

export async function registrarPartida(partida: string, _prev: Resultado | null, f: FormData): Promise<Resultado> {
  const concepto = texto(f, 'concepto_id');
  if (!concepto) return { ok: false, mensaje: 'Elija el concepto.' };
  return rpc('registrar_partida_libro', { p_partida: partida, p_concepto: concepto, p_centro: texto(f, 'centro_id') },
    'Registrada en el libro: otra persona la revisa en Por revisar.');
}

export async function cerrarPartida(partida: string, _prev: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('cerrar_partida_banco', { p_partida: partida, p_motivo: texto(f, 'motivo') }, 'Partida cerrada.');
}

export interface DatosConciliacion { cuenta_id: string; fecha: string; saldo_extracto: number; marcados: string[]; extracto_ruta: string | null }

export async function guardarConciliacion(datos: DatosConciliacion): Promise<RespuestaControl> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_conciliacion', { p_datos: datos });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Conciliación guardada: queda por revisar hasta que la mire otra persona.' };
}

export async function revisarConciliacion(id: string, _prev: Resultado | null): Promise<Resultado> {
  return rpc('revisar_conciliacion', { p_id: id }, 'Conciliación revisada.');
}

export async function anularConciliacion(id: string, _prev: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('anular_conciliacion', { p_id: id, p_motivo: texto(f, 'motivo') ?? '' }, 'Conciliación anulada: sus líneas vuelven a pendientes.');
}

export async function guardarPlazos(_prev: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('guardar_plazos_tesoreria', {
    p_dias_conciliacion: Number(texto(f, 'dias_conciliacion')), p_dias_arqueo: Number(texto(f, 'dias_arqueo')),
  }, 'Plazos guardados.');
}
