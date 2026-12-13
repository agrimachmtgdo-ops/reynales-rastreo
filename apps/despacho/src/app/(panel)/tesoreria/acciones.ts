'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerMonto } from '@/lib/tesoreria';

const RUTA = '/tesoreria';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración del ERP (20280201000100_erp_e1_base.sql).';
  }
  return error.message;
}

async function rpc(nombre: string, args: Record<string, unknown>, ok: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(nombre, args);
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath(RUTA);
  return { ok: true, mensaje: ok };
}

/** Banco o caja nuevo, o cambio de uno existente (solo los 4 últimos dígitos de un banco). */
export async function guardarCuentaDinero(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const clase = texto(f, 'clase') ?? 'banco';
  const nombre = texto(f, 'nombre');
  if (!nombre) return { ok: false, mensaje: clase === 'caja' ? 'Escriba el nombre de la caja.' : 'Escriba el nombre del banco.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  const fondo = texto(f, 'fondo_fijo');
  return rpc('guardar_cuenta_dinero', {
    p_id: id,
    p_datos: {
      empresa_id: texto(f, 'empresa_id'), clase, nombre, moneda: texto(f, 'moneda'), tipo: texto(f, 'tipo'),
      ultimos4: texto(f, 'ultimos4'), titular: texto(f, 'titular'), uso: texto(f, 'uso'),
      unidad_id: texto(f, 'unidad_id'), custodio_id: texto(f, 'custodio_id'),
      fondo_fijo: fondo ? leerMonto(fondo) : null,
      ...(id ? { activa: f.get('activa') !== 'off' } : {}),
    },
  }, id ? 'Cuenta guardada.' : clase === 'caja' ? 'Caja agregada.' : 'Cuenta agregada.');
}

/** Saldo inicial al corte de la empresa (o su corrección, con motivo). */
export async function cargarSaldoApertura(cuenta: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const monto = leerMonto(texto(f, 'monto'));
  if (monto === null) return { ok: false, mensaje: 'Escriba el saldo.', campo: 'monto', errorCampo: 'Dato obligatorio.' };
  return rpc('cargar_saldo_apertura', {
    p_cuenta: cuenta, p_monto: monto, p_soporte: texto(f, 'soporte') ?? '', p_motivo: texto(f, 'motivo'),
  }, 'Saldo inicial guardado. Falta que otra persona lo revise contra su soporte.');
}

export async function revisarSaldoApertura(id: string, _: Resultado | null): Promise<Resultado> {
  return rpc('revisar_saldo_apertura', { p_id: id }, 'Saldo revisado.');
}

/** Datos de dinero del tercero: documento, condición tributaria y pago habitual. */
export async function guardarTercero(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('guardar_tercero', {
    p_id: id,
    p_datos: {
      tipo_persona: texto(f, 'tipo_persona'), pais: texto(f, 'pais'), tipo_documento: texto(f, 'tipo_documento'),
      documento: texto(f, 'documento'), condicion_tributaria: texto(f, 'condicion_tributaria'),
      pago_medio: texto(f, 'pago_medio'), pago_moneda: texto(f, 'pago_moneda'), notas: texto(f, 'notas'),
    },
  }, 'Datos del tercero guardados.');
}

export async function unirTerceros(queda: string, sale: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('unir_terceros', { p_queda: queda, p_sale: sale, p_motivo: texto(f, 'motivo') ?? '' }, 'Terceros unidos en una sola ficha.');
}

export async function marcarDistintos(a: string, b: string, _: Resultado | null): Promise<Resultado> {
  return rpc('marcar_terceros_distintos', { p_a: a, p_b: b }, 'Listo: no se volverá a sugerir.');
}

export async function guardarEmpresa(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('guardar_empresa_grupo', {
    p_id: id,
    p_datos: { nombre: texto(f, 'nombre'), razon_social: texto(f, 'razon_social'), nit: texto(f, 'nit'), fecha_corte: texto(f, 'fecha_corte') },
  }, 'Empresa guardada.');
}

export async function guardarUnidad(empresa: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('guardar_unidad', { p_id: null, p_datos: { empresa_id: empresa, nombre: texto(f, 'nombre') } }, 'Planta agregada.');
}

export async function asignarEmpresa(empresa: string, dar: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const usuario = texto(f, 'usuario_id');
  if (!usuario) return { ok: false, mensaje: 'Elija a la persona.', campo: 'usuario_id', errorCampo: 'Dato obligatorio.' };
  return rpc('asignar_empresa_usuario', { p_empresa: empresa, p_usuario: usuario, p_dar: dar }, dar ? 'Acceso dado.' : 'Acceso quitado.');
}

export async function guardarCentro(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('guardar_centro_costo', {
    p_id: id,
    p_datos: {
      codigo: texto(f, 'codigo'), nombre: texto(f, 'nombre'), empresa_id: texto(f, 'empresa_id'), unidad_id: texto(f, 'unidad_id'),
      responsable_id: texto(f, 'responsable_id'), ...(id ? { activo: f.get('activo') !== 'off' } : {}),
    },
  }, id ? 'Centro guardado.' : 'Centro agregado.');
}

export async function guardarConcepto(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpc('guardar_concepto', {
    p_id: id,
    p_datos: { nombre: texto(f, 'nombre'), tipo: texto(f, 'tipo'), grupo: texto(f, 'grupo'), ...(id ? { activo: f.get('activo') !== 'off' } : {}) },
  }, id ? 'Concepto guardado.' : 'Concepto agregado.');
}
