'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerKg } from '@/lib/pesos';
import { leerAltura } from '@/lib/conteoSilos';
import { mensajePin, type RespuestaPin } from '@/lib/turnos';
import { mensajeError } from '@/lib/errores';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const FALTA = 'Falta aplicar en Supabase la migración del corte quincenal (20271216000100_harina_corte_quincenal_e4.sql).';
const limpio = (m: string) => mensajeError(m);
const kg = (n: number) => `${Math.round(Number(n)).toLocaleString('es-BO')} kg`;

function refrescar() {
  revalidatePath('/produccion/balance/corte');
  revalidatePath('/produccion/silos');
  revalidatePath('/lotes');
}

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: mide los silos del corte y firma con el PIN del jefe de turno. */
export async function registrarCorte(lineaId: string, fecha: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const jefe = texto(f, 'jefe_id');
  if (!jefe) return { ok: false, mensaje: 'Elija el jefe de turno.', campo: 'jefe_id', errorCampo: 'Dato obligatorio.' };
  const pin = texto(f, 'pin');
  if (!pin || !/^[0-9]{4,8}$/.test(pin)) return { ok: false, mensaje: 'Escriba el PIN del jefe de turno (4 a 8 números).', campo: 'pin', errorCampo: 'De 4 a 8 números.' };
  const silos = f.getAll('silo').filter((x): x is string => typeof x === 'string' && /^[0-9a-f-]{36}$/i.test(x));
  const medidas: Record<string, unknown>[] = [];
  for (const s of silos) {
    const motivo = texto(f, `motivo_${s}`);
    if (f.get(`vacio_${s}`) === 'on') { medidas.push({ silo_id: s, vacio: true, motivo }); continue; }
    const alt = texto(f, `alt_${s}`);
    if (alt != null) {
      const altura = leerAltura(alt);
      if (altura == null || altura < 0 || altura > 60) return { ok: false, mensaje: 'Revise la altura: escriba los metros, como 4,85.', campo: `alt_${s}`, errorCampo: 'Altura no válida.' };
      medidas.push({ silo_id: s, altura_m: altura, motivo });
      continue;
    }
    const crudo = texto(f, `kg_${s}`);
    if (crudo == null) return { ok: false, mensaje: 'Mida todos los silos: escriba los kg, la altura o marque «Vacío».', campo: `kg_${s}`, errorCampo: 'Falta la medida.' };
    const n = leerKg(crudo);
    if (n == null || !Number.isFinite(n) || n < 0) return { ok: false, mensaje: 'Revise los kg: escriba solo números, como 12.500.', campo: `kg_${s}`, errorCampo: 'Número no válido.' };
    medidas.push({ silo_id: s, kg: n, motivo });
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_corte_quincena', {
    p_linea: lineaId, p_datos: { fecha, jefe_id: jefe, pin, nota: texto(f, 'nota'), silos: medidas },
  });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: FALTA };
    return { ok: false, mensaje: limpio(error.message) };
  }
  const r = data as RespuestaPin & { real_kg?: number; estimado_kg?: number; diferencia_kg?: number; factor_propuesto?: number | null; ajustes?: number };
  const mp = mensajePin(r);
  if (mp) return { ok: false, mensaje: mp, campo: r.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: r.estado === 'jefe_inactivo' ? 'Jefe inactivo.' : 'Revise el PIN.' };
  refrescar();
  return { ok: true, mensaje: `Corte registrado: real ${kg(r.real_kg ?? 0)} frente a ${kg(r.estimado_kg ?? 0)} estimados. ${r.ajustes ? `${r.ajustes} silo${r.ajustes === 1 ? '' : 's'} con ajuste. ` : ''}Queda para que producción lo apruebe.` };
}

/** PRODUCCIÓN O ADMINISTRADOR: aprueba el corte (hace los ajustes) y aplica o no el factor propuesto. */
export async function aprobarCorte(corteId: string, usarFactor: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('aprobar_corte_quincena', { p_corte: corteId, p_usar_factor: usarFactor, p_motivo: texto(f, 'motivo') });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: FALTA };
    const m = limpio(error.message);
    return { ok: false, mensaje: m, ...(/motivo/.test(m) ? { campo: 'motivo', errorCampo: 'Escriba el motivo.' } : {}) };
  }
  const r = data as { factor: number; factor_cambio: boolean; ajustes: { silo: string; kg: number }[] };
  refrescar();
  revalidatePath('/produccion/turnos');
  const f2 = Number(r.factor).toLocaleString('es-BO', { minimumFractionDigits: 2 });
  return { ok: true, mensaje: `Corte aprobado. ${r.ajustes.length ? `Ajustes hechos en ${r.ajustes.map((a) => a.silo).join(', ')}. ` : 'Sin ajustes de stock. '}${r.factor_cambio ? `El factor de capacidad pasa a ${f2} para los turnos que se cierren desde ahora.` : `El factor sigue en ${f2}.`}` };
}
