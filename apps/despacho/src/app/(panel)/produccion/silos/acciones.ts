'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerKg } from '@/lib/pesos';
import { leerAltura, leerMedidoEn, type TurnoPendiente } from '@/lib/conteoSilos';
import { mensajePin, type RespuestaPin } from '@/lib/turnos';
import { mensajeError } from '@/lib/errores';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const FALTA_MIGRACION = 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
const limpio = (m: string) => mensajeError(m);

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: registra el conteo de los silos escritos, con la firma del jefe de turno. */
export async function registrarConteos(_: Resultado | null, f: FormData): Promise<Resultado> {
  const jefe = texto(f, 'jefe_id');
  if (!jefe) return { ok: false, mensaje: 'Elija el jefe de turno.', campo: 'jefe_id', errorCampo: 'Dato obligatorio.' };
  const pin = texto(f, 'pin');
  if (!pin || !/^[0-9]{4,8}$/.test(pin)) return { ok: false, mensaje: 'Escriba el PIN del jefe de turno (4 a 8 números).', campo: 'pin', errorCampo: 'De 4 a 8 números.' };
  const nota = texto(f, 'nota');
  // Solo cuenta para los silos de harina: la base compara con el saldo a esa hora.
  const medido = leerMedidoEn(texto(f, 'medido_en'));
  if (medido === 'mal') return { ok: false, mensaje: 'Revise la hora en que se midió.', campo: 'medido_en', errorCampo: 'Fecha y hora no válidas.' };
  const silos = f.getAll('silo').filter((x): x is string => typeof x === 'string' && /^[0-9a-f-]{36}$/i.test(x));
  // El conteo que atiende una diferencia de Inventario físico lo dice de forma expresa; sin caso es el conteo semanal.
  const casoDe = (s: string) => { const v = texto(f, `caso_${s}`); return v && /^[0-9a-f-]{36}$/i.test(v) ? v : null; };
  const datos: { silo: string; p: Record<string, unknown> }[] = [];
  for (const s of silos) {
    // E2: con altura, los kg salen de la tabla del silo (la base interpola); la altura manda sobre los kg.
    const alt = texto(f, `alt_${s}`);
    if (alt != null) {
      const altura = leerAltura(alt);
      if (altura == null || altura < 0 || altura > 60) return { ok: false, mensaje: 'Revise la altura: escriba los metros, como 4,85.', campo: `alt_${s}`, errorCampo: 'Altura no válida.' };
      datos.push({ silo: s, p: { altura_m: altura, solo_anotar: f.get(`anotar_${s}`) === 'on' } });
      continue;
    }
    const crudo = texto(f, `kg_${s}`);
    if (crudo == null) continue;
    const kg = leerKg(crudo);
    if (kg == null || !Number.isFinite(kg) || kg < 0) return { ok: false, mensaje: 'Revise los kg contados: escriba solo números, como 45.000.', campo: `kg_${s}`, errorCampo: 'Número no válido.' };
    datos.push({ silo: s, p: { kg } });
  }
  if (!datos.length) return { ok: false, mensaje: 'Escriba los kg contados o la altura de al menos un silo.' };

  const supabase = await crearClienteServidor();
  let alDia = 0;
  const anotados: string[] = [];
  const porAprobar: string[] = [];
  let turno: TurnoPendiente | null = null;
  for (const d of datos) {
    const p = { p_silo: d.silo, p_datos: { ...d.p, jefe_id: jefe, pin, nota, ...(medido ? { medido_en: medido } : {}) } }, caso = casoDe(d.silo);
    const { data, error } = caso ? await supabase.rpc('alm_caso_silo_contar', { p_fila: caso, ...p }) : await supabase.rpc('registrar_conteo_silo', p);
    if (error) {
      if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: FALTA_MIGRACION };
      revalidatePath('/produccion/silos');
      return { ok: false, mensaje: limpio(error.message), campo: `${'altura_m' in d.p ? 'alt' : 'kg'}_${d.silo}`, errorCampo: 'Revise este conteo.' };
    }
    const r = data as RespuestaPin & { silo?: string; solo_anotar?: boolean; diferencia_pct?: number | null; tolerancia_pct?: number; turno_pendiente?: TurnoPendiente | null };
    const m = mensajePin(r);
    if (m) return { ok: false, mensaje: m, campo: r.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: r.estado === 'jefe_inactivo' ? 'Jefe inactivo.' : 'Revise el PIN.' };
    turno = r.turno_pendiente ?? turno;
    if ((r.estado as string) === 'por_aprobar') porAprobar.push(r.silo ?? '');
    else if (r.solo_anotar && r.diferencia_pct != null && Math.abs(Number(r.diferencia_pct)) > Number(r.tolerancia_pct ?? 0.5)) anotados.push(r.silo ?? '');
    else alDia += 1;
  }
  revalidatePath('/produccion/silos');
  revalidatePath('/produccion/turnos');
  revalidatePath('/almacen/inventario');
  const partes = [alDia ? `${alDia === 1 ? '1 silo al día' : `${alDia} silos al día`}` : '',
    anotados.length ? `${anotados.join(', ')} anotado por altura (aproximado, sin ajuste; se corrige en el cierre de lote)` : '',
    porAprobar.length ? `${porAprobar.join(', ')} fuera de su margen: queda por aprobar` : '',
    turno ? `Harina: ${turno.texto}; la diferencia se vuelve a calcular al cargarlo` : ''].filter(Boolean);
  return { ok: true, mensaje: `Conteo registrado. ${partes.join('. ')}.` };
}

/** PRODUCCIÓN O ADMINISTRADOR (en harina, GERENCIA O ADMINISTRADOR): aprueba el ajuste de un conteo, con motivo. */
export async function aprobarAjuste(conteoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 3) return { ok: false, mensaje: 'Escriba el motivo del ajuste.', campo: 'motivo', errorCampo: 'Ej. humedad perdida, error de tara, derrame.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('aprobar_ajuste_silo', { p_conteo: conteoId, p_motivo: motivo });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' || error.code === '42883' ? FALTA_MIGRACION : limpio(error.message) };
  revalidatePath('/produccion/silos');
  revalidatePath('/produccion/balance');
  revalidatePath('/lotes');
  if ((data as { estado?: string } | null)?.estado === 'ok') return { ok: true, mensaje: 'Con los turnos ya cargados, el conteo quedó dentro del margen: no hizo falta ningún ajuste.' };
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

const FALTA_E2 = 'Esta función todavía no está habilitada. Avise al administrador del sistema.';

/** E2 · PRODUCCIÓN O ADMINISTRADOR: cierre de lote = el silo quedó vacío; sus lotes quedan en 0. */
export async function registrarCierreLote(_: Resultado | null, f: FormData): Promise<Resultado> {
  const silo = texto(f, 'silo');
  if (!silo || !/^[0-9a-f-]{36}$/i.test(silo)) return { ok: false, mensaje: 'Elija el silo que quedó vacío.', campo: 'silo', errorCampo: 'Dato obligatorio.' };
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 3) return { ok: false, mensaje: 'Escriba una nota del cierre de lote.', campo: 'motivo', errorCampo: 'Ej. silo vaciado para limpieza.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_cierre_lote_silo', { p_silo: silo, p_motivo: motivo });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' || error.code === '42883' ? FALTA_E2 : limpio(error.message) };
  const r = data as { silo: string; diferencia_kg: number; diferencia_pct: number | null };
  revalidatePath('/produccion/silos');
  revalidatePath('/produccion/balance');
  revalidatePath('/lotes');
  const kg = Math.round(Math.abs(Number(r.diferencia_kg))).toLocaleString('es-BO');
  return { ok: true, mensaje: Number(r.diferencia_kg) === 0
    ? `Cierre de lote de ${r.silo} registrado: el sistema ya estaba en 0, sin merma no registrada.`
    : `Cierre de lote de ${r.silo} registrado: merma no registrada de ${kg} kg${r.diferencia_pct != null ? ` (${Math.abs(Number(r.diferencia_pct)).toLocaleString('es-BO')} % de lo recibido)` : ''}. Los lotes del silo quedaron en 0.` };
}

/** E2 · ADMINISTRADOR: anula el último cierre de lote de un silo; el saldo vuelve a los mismos lotes. */
export async function anularCierreLote(cierreId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo_anular');
  if (!motivo || motivo.length < 3) return { ok: false, mensaje: 'Escriba el motivo de la anulación.', campo: 'motivo_anular', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_cierre_lote_silo', { p_cierre: cierreId, p_motivo: motivo });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' || error.code === '42883' ? FALTA_E2 : limpio(error.message) };
  revalidatePath('/produccion/silos');
  revalidatePath('/produccion/balance');
  revalidatePath('/lotes');
  return { ok: true, mensaje: 'Cierre de lote anulado: los lotes recuperaron su saldo.' };
}
