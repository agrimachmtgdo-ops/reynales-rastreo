'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cuentaBoleta, leerTaraSaco, MAX_FILAS_PRODUCTORES, type EstadoFila, type FilaProductor, type PesadaTexto } from '@/lib/acopio';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

/** Mensaje claro para el operador: los de la base ya vienen en español; nunca detalles técnicos. */
function mensaje(error: { code?: string; message?: string }): string {
  const m = (error.message ?? '').replace(/^.*?ERROR:\s*/, '');
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01' || error.code === '42703') {
    return 'El acopio no está disponible en esta base. Avise al administrador del sistema.';
  }
  if (/row-level security|permission denied/i.test(m)) return 'No tiene permiso para esta acción.';
  if (/violates|constraint|syntax|invalid input/i.test(m)) return 'No se pudo guardar. Revise los datos y vuelva a intentar.';
  return m || 'No se pudo guardar.';
}

const falta = (campo: string, m: string): Resultado => ({ ok: false, mensaje: m, campo, errorCampo: 'Revise este dato.' });

/** Registra la boleta (tableta de recepción) y abre su detalle, con el PDF listo para imprimir. */
export async function registrarBoleta(_: Resultado | null, f: FormData): Promise<Resultado> {
  if (!texto(f, 'proveedor_id')) return falta('proveedor_id', 'Elija el productor.');
  if (!texto(f, 'fecha')) return falta('fecha', 'Escriba la fecha de la boleta.');
  let filas: PesadaTexto[];
  try {
    const crudo = JSON.parse(texto(f, 'pesadas') ?? '[]') as { bruto?: unknown; sacos?: unknown }[];
    filas = crudo.map((x) => ({ bruto: String(x.bruto ?? ''), sacos: String(x.sacos ?? '') }));
  } catch {
    return { ok: false, mensaje: 'No se pudieron leer las pesadas. Recargue la página.' };
  }
  // El peso de un saco vacío solo llega del formulario del administrador o gerencia; si no llega, la base usa el de
  // la configuración (y rechaza otro valor de quien no puede cambiarlo).
  const conTara = f.has('tara_saco_kg');
  const taraSaco = conTara ? leerTaraSaco(texto(f, 'tara_saco_kg')) : null;
  if (conTara && (taraSaco === null || Number.isNaN(taraSaco))) return falta('tara_saco_kg', 'Escriba el peso de un saco vacío (por ejemplo 0,15).');
  const c = cuentaBoleta(filas, taraSaco, conTara);
  if (c.error) return { ok: false, mensaje: c.error, campo: /saco vacío/.test(c.error) ? 'tara_saco_kg' : undefined };

  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_boleta_acopio', {
    p_datos: {
      id: texto(f, 'uid'),
      proveedor_id: texto(f, 'proveedor_id'),
      producto_id: texto(f, 'producto_id'),
      fecha: texto(f, 'fecha'),
      ...(conTara ? { tara_saco_kg: taraSaco } : {}),
      // Los pesos tal como se escribieron: la base los redondea (a 0,1 kg) y calcula la tara y el neto.
      pesadas: c.pesadas,
      placa: texto(f, 'placa'),
      observaciones: texto(f, 'observaciones'),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  const id = (data as { id?: string } | null)?.id;
  revalidatePath('/acopio');
  if (!id) return { ok: false, mensaje: 'No se pudo confirmar la boleta. Revise la lista antes de volver a registrarla.' };
  redirect(`/acopio/${id}?registrada=1`);
}

/** Anula la boleta con su motivo (gerencia o administrador). El número no se reutiliza. */
export async function anularBoleta(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  const motivo = texto(f, 'motivo');
  if (!id) return { ok: false, mensaje: 'Falta la boleta.' };
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo de la anulación (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_boleta_acopio', { p_id: id, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/acopio');
  revalidatePath(`/acopio/${id}`);
  return { ok: true, mensaje: 'Boleta anulada.' };
}

/** Configuración del acopio (solo el administrador): tipo de los productores, producto, saco vacío y número. */
export async function guardarConfiguracion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const tara = leerTaraSaco(texto(f, 'tara_saco_kg'));
  if (Number.isNaN(tara)) return falta('tara_saco_kg', 'El peso de un saco vacío debe ser un número (por ejemplo 0,15).');
  const siguiente = texto(f, 'siguiente_numero');
  const n = siguiente === null ? null : Number(siguiente.replace(/\./g, ''));
  if (n !== null && !Number.isInteger(n)) return falta('siguiente_numero', 'El siguiente número de boleta debe ser un número entero.');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_configuracion_acopio', {
    p_datos: {
      tipo_proveedor_id: texto(f, 'tipo_proveedor_id'),
      producto_id: texto(f, 'producto_id'),
      tara_saco_kg: tara,
      ...(n === null ? {} : { siguiente_numero: n }),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/acopio');
  return { ok: true, mensaje: 'Configuración guardada.' };
}

export type FilaRevisada = {
  fila: number; codigo: string | null; nombre: string | null; documento: string | null; zona: string | null;
  municipio: string | null; telefono: string | null; estado: EstadoFila; mensaje: string | null;
  /** Su CI o NIT ya es de un proveedor de otro tipo: al confirmar se le agrega el tipo de los productores. */
  agrega_tipo?: boolean;
};
export type Revision =
  | { ok: true; filas: FilaRevisada[]; nuevos: number; existen: number; agregan_tipo: number; repetidos: number; errores: number }
  | { ok: false; mensaje: string };
export type Importacion = { ok: true; creados: number; tiposAgregados: number; filas: FilaRevisada[] } | { ok: false; mensaje: string };

const conFila = (filas: FilaProductor[]) => {
  if (!Array.isArray(filas) || filas.length === 0) return null;
  if (filas.length > MAX_FILAS_PRODUCTORES) return null;
  // Fila de la planilla: la 1 son los encabezados.
  return filas.map((x, k) => ({ ...x, fila: k + 2 }));
};

/** Vista previa de la planilla: qué productores se crearían y cuáles ya están (por su CI o NIT). No guarda nada. */
export async function revisarProductores(filas: FilaProductor[]): Promise<Revision> {
  const p = conFila(filas);
  if (!p) return { ok: false, mensaje: `La planilla debe tener de 1 a ${MAX_FILAS_PRODUCTORES.toLocaleString('es-BO')} productores.` };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('acopio_revisar_productores', { p_filas: p });
  if (error) return { ok: false, mensaje: mensaje(error) };
  const r = data as { filas: FilaRevisada[]; nuevos: number; existen: number; agregan_tipo?: number; repetidos: number; errores: number };
  return { ok: true, ...r, agregan_tipo: r.agregan_tipo ?? 0 };
}

/** Confirma la carga: la base vuelve a revisar y crea solo los nuevos. */
export async function importarProductores(filas: FilaProductor[]): Promise<Importacion> {
  const p = conFila(filas);
  if (!p) return { ok: false, mensaje: `La planilla debe tener de 1 a ${MAX_FILAS_PRODUCTORES.toLocaleString('es-BO')} productores.` };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('acopio_importar_productores', { p_filas: p });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/acopio/productores');
  revalidatePath('/catalogos/planta');
  const r = data as { creados: number; tipos_agregados?: number; filas: FilaRevisada[] };
  return { ok: true, creados: r.creados, tiposAgregados: r.tipos_agregados ?? 0, filas: r.filas };
}
