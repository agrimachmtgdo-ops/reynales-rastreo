'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de Cobranzas (20270723000100_cobranzas_c1a.sql).';
  }
  if (error.code === '42501') return 'Solo el administrador, gerencia o tesorería cambian las cuentas bancarias.';
  return mensajeError(error);
}

/** Crea o corrige una cuenta bancaria de la empresa. Solo se guardan los 4 últimos dígitos. */
export async function guardarCuentaBancaria(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const banco = texto(f, 'banco');
  const moneda = texto(f, 'moneda');
  const digitos = (texto(f, 'ultimos4') ?? '').replace(/\D/g, '');
  if (!banco) return { ok: false, mensaje: 'Escriba el nombre del banco.', campo: 'banco', errorCampo: 'Dato obligatorio.' };
  if (moneda !== 'USD' && moneda !== 'BOB') return { ok: false, mensaje: 'Elija la moneda de la cuenta.', campo: 'moneda', errorCampo: 'Dato obligatorio.' };
  if (digitos.length < 4) {
    return { ok: false, mensaje: 'Escriba los 4 últimos dígitos de la cuenta.', campo: 'ultimos4', errorCampo: 'Cuatro dígitos.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_cuenta_bancaria', {
    p_id: id,
    p_datos: {
      banco, moneda, ultimos4: digitos.slice(-4), tipo: texto(f, 'tipo') ?? 'corriente', titular: texto(f, 'titular'),
      uso: texto(f, 'uso') ?? 'cobros', ...(id ? { activa: f.get('activa') === 'on' } : {}),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/catalogos/cuentas-bancarias');
  // Vuelve a la lista con el aviso de lo que pasó.
  const guardado = !id ? 'agregada' : f.get('origen') === 'reactivar' ? 'reactivada' : f.get('activa') === 'on' ? 'corregida' : 'desactivada';
  redirect(`/catalogos/cuentas-bancarias?guardado=${guardado}`);
}
