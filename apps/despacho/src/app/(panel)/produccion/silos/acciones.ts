'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerKg } from '@/lib/pesos';
import { mensajePin, type RespuestaPin } from '@/lib/turnos';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const FALTA_MIGRACION = 'Falta aplicar en Supabase la migración del conteo de silos (20270501000100_conteo_silos_t3a.sql).';
const limpio = (m: string) => m.replace(/^.*?ERROR:\s*/, '');

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: registra el conteo de los silos escritos, con la firma del jefe de turno. */
export async function registrarConteos(_: Resultado | null, f: FormData): Promise<Resultado> {
  const jefe = texto(f, 'jefe_id');
  if (!jefe) return { ok: false, mensaje: 'Elija el jefe de turno.', campo: 'jefe_id', errorCampo: 'Dato obligatorio.' };
  const pin = texto(f, 'pin');
  if (!pin || !/^[0-9]{4,6}$/.test(pin)) return { ok: false, mensaje: 'Escriba el PIN del jefe de turno (4 a 6 números).', campo: 'pin', errorCampo: 'De 4 a 6 números.' };
  const nota = texto(f, 'nota');
  const silos = f.getAll('silo').filter((x): x is string => typeof x === 'string' && /^[0-9a-f-]{36}$/i.test(x));
  const datos: { silo: string; kg: number }[] = [];
  for (const s of silos) {
    const crudo = texto(f, `kg_${s}`);
    if (crudo == null) continue;
    const kg = leerKg(crudo);
    if (kg == null || !Number.isFinite(kg) || kg < 0) return { ok: false, mensaje: 'Revise los kg contados: escriba solo números, como 45.000.', campo: `kg_${s}`, errorCampo: 'Número no válido.' };
    datos.push({ silo: s, kg });
  }
  if (!datos.length) return { ok: false, mensaje: 'Escriba los kg contados de al menos un silo.' };

  const supabase = await crearClienteServidor();
  let alDia = 0;
  const porAprobar: string[] = [];
  for (const d of datos) {
    const { data, error } = await supabase.rpc('registrar_conteo_silo', { p_silo: d.silo, p_datos: { kg: d.kg, jefe_id: jefe, pin, nota } });
    if (error) {
      if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: FALTA_MIGRACION };
      revalidatePath('/produccion/silos');
      return { ok: false, mensaje: limpio(error.message), campo: `kg_${d.silo}`, errorCampo: 'Revise este conteo.' };
    }
    const r = data as RespuestaPin & { silo?: string };
    const m = mensajePin(r);
    if (m) return { ok: false, mensaje: m, campo: r.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: r.estado === 'jefe_inactivo' ? 'Jefe inactivo.' : 'Revise el PIN.' };
    if ((r.estado as string) === 'por_aprobar') porAprobar.push(r.silo ?? ''); else alDia += 1;
  }
  revalidatePath('/produccion/silos');
  revalidatePath('/produccion/turnos');
  const partes = [alDia ? `${alDia === 1 ? '1 silo al día' : `${alDia} silos al día`}` : '',
    porAprobar.length ? `${porAprobar.join(', ')} fuera de ±0,5 %: queda para que producción apruebe el ajuste` : ''].filter(Boolean);
  return { ok: true, mensaje: `Conteo registrado. ${partes.join('. ')}.` };
}

/** PRODUCCIÓN O ADMINISTRADOR: aprueba el ajuste de un conteo, con motivo. */
export async function aprobarAjuste(conteoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 3) return { ok: false, mensaje: 'Escriba el motivo del ajuste.', campo: 'motivo', errorCampo: 'Ej. humedad perdida, error de tara, derrame.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('aprobar_ajuste_silo', { p_conteo: conteoId, p_motivo: motivo });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' || error.code === '42883' ? FALTA_MIGRACION : limpio(error.message) };
  revalidatePath('/produccion/silos');
  revalidatePath('/produccion/balance');
  revalidatePath('/lotes');
  return { ok: true, mensaje: 'Ajuste aprobado: el saldo de los lotes ya refleja el conteo.' };
}

/** PRODUCCIÓN O ADMINISTRADOR: devuelve el conteo para que se cuente de nuevo. */
export async function pedirRecontar(conteoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('pedir_recontar_silo', { p_conteo: conteoId, p_nota: texto(f, 'nota_recontar') });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' || error.code === '42883' ? FALTA_MIGRACION : limpio(error.message) };
  revalidatePath('/produccion/silos');
  return { ok: true, mensaje: 'Pedido de recontar enviado: el silo vuelve a «Recontar».' };
}
