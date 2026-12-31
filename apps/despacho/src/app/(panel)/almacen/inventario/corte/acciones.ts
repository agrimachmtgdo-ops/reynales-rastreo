'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { NO_HABILITADA, mensajeError } from '@/lib/errores';
import { leerCorte } from '@/lib/inventarioCorte';
import { notaApertura, type PendienteCorte } from '@/lib/inventarioFisico';
import { leerPesos } from '@/lib/almacenes';

const texto = (f: FormData, c: string) => String(f.get(c) ?? '').trim();
const falla = (e: { code?: string; message: string }): Resultado => ({ ok: false, mensaje: e.code === 'PGRST202' || e.code === '42883' ? NO_HABILITADA : mensajeError(e) });
const refrescar = () => { for (const r of ['/almacen/inventario', '/almacen/inventario/corte', '/almacen/existencias', '/almacen/movimientos', '/produccion/confiabilidad/conteo', '/lotes', '/existencias']) revalidatePath(r); };

export async function abrirInventario(_: Resultado | null, f: FormData): Promise<Resultado> {
  const corte = leerCorte(texto(f, 'corte'));
  if (!corte) return { ok: false, mensaje: 'Elija la fecha y la hora de corte.', campo: 'corte', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  // Se cuentan de nuevo: algo pudo empezar mientras se llenaba el formulario.
  const p = await supabase.rpc('alm_pendientes_corte');
  if (p.error) return falla(p.error);
  const n = notaApertura({ alcance: texto(f, 'alcance'), contadores: texto(f, 'contadores'), pendientes: ((p.data ?? []) as PendienteCorte[]).length, tratamiento: texto(f, 'tratamiento') });
  if ('error' in n) return { ok: false, mensaje: n.error, campo: n.campo, errorCampo: 'Dato obligatorio.' };
  const { error } = await supabase.rpc('conteo_corte_abrir', { p_corte: corte.toISOString(), p_nota: n.nota });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: 'Conteo abierto. Quien cuenta ya no ve saldos.' };
}

/** Anota un lote en un sector. Volver a anotar el mismo sector reemplaza lo anterior, que queda guardado. */
export async function anotarSector(conteo: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const metodo = texto(f, 'metodo'), sector = texto(f, 'sector_id'), lote = texto(f, 'lote_id');
  if (!lote) return { ok: false, mensaje: 'Elija el lote.', campo: 'lote_id', errorCampo: 'Dato obligatorio.' };
  if (!sector) return { ok: false, mensaje: 'Elija dónde lo contó.', campo: 'sector_id', errorCampo: 'Dato obligatorio.' };
  if (!metodo) return { ok: false, mensaje: 'Elija cómo se contó.', campo: 'metodo', errorCampo: 'Dato obligatorio.' };
  const completos = texto(f, 'completos').replace(/\./g, ''), parciales = leerPesos(texto(f, 'parciales')), kgTotal = leerPesos(texto(f, 'kg_total').replace(/\.(?=\d{3}(\D|$))/g, '')), muestra = leerPesos(texto(f, 'muestra_kg'));
  if (metodo !== 'vacio' && completos && !/^\d+$/.test(completos)) return { ok: false, mensaje: 'Los envases completos van en números enteros.', campo: 'completos', errorCampo: 'Número entero.' };
  if (!parciales || !kgTotal || !muestra) return { ok: false, mensaje: 'Revise los pesos: use solo números, separados por un espacio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('alm_conteo_anotar', { p_conteo: conteo, p_datos: {
    lote_id: lote, ...(sector === 'sin' ? { sin_sector: 'true' } : { sector_id: sector }), metodo, completos, parciales, responsable: texto(f, 'responsable'), nota: texto(f, 'nota') || null,
    ...(metodo === 'individual' ? { kg_total: kgTotal[0] ?? null, comprobante: texto(f, 'comprobante') || null } : {}), ...(metodo === 'muestreo' ? { muestra_n: texto(f, 'muestra_n'), muestra_kg: muestra[0] ?? null } : {}),
  } });
  if (error) return falla(error);
  refrescar();
  return { ok: true, mensaje: metodo === 'vacio' ? 'Anotado: vacío, comprobado.' : 'Conteo anotado.' };
}
