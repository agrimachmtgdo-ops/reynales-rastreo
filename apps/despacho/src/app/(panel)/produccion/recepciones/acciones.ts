'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerKg } from '@/lib/pesos';
import { limitesRecepcion } from '@/lib/recepciones';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const decimal = (f: FormData, k: string) => {
  const t = texto(f, k);
  return t === null ? null : Number(t.replace(',', '.'));
};
const malo = (n: number | null) => n === null || !Number.isFinite(n);

/** Mensaje claro para el operador: nunca detalles técnicos de la base de datos. */
function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01' || error.code === '42703') {
    return 'La recepción no está disponible en este momento. Avise al administrador del sistema.';
  }
  if (error.code === '23505') return error.message.startsWith('Ya existe') ? error.message : 'Ese número de lote ya existe. Deje el número vacío para que el sistema lo asigne.';
  if (error.code === '42501') return error.message;
  if (/violates|constraint|syntax|invalid input/i.test(error.message)) return 'No se pudo guardar. Revise los datos y vuelva a intentar.';
  return error.message;
}

/** 1ª pesada: el camión llega lleno. Queda «En planta» esperando la tara (todavía sin lote). */
export async function registrarEntrada(_: Resultado | null, f: FormData): Promise<Resultado> {
  const tipo = texto(f, 'tipo') === 'aditivo' ? 'aditivo' : 'soya';
  const bruto = leerKg(texto(f, 'bruto_kg') ?? '');
  const humedad = decimal(f, 'humedad_pct');
  const impurezas = decimal(f, 'impurezas_pct');
  const danado = decimal(f, 'danado_pct');
  const falta = (campo: string, m: string): Resultado => ({ ok: false, mensaje: m, campo, errorCampo: 'Revise este dato.' });
  if (!texto(f, 'producto_id')) return falta('producto_id', 'Elija el tipo de producto.');
  if (!texto(f, 'proveedor_id')) return falta('proveedor_id', 'Elija el proveedor.');
  if (!texto(f, 'guia')) return falta('guia', 'Escriba el número de guía.');
  if (!texto(f, 'placa')) return falta('placa', 'Escriba la placa del camión.');
  const lim = limitesRecepcion(tipo);
  if (malo(bruto) || bruto! < lim.brutoMin || bruto! > lim.brutoMax) return falta('bruto_kg', `El peso bruto va de ${lim.brutoMin.toLocaleString('es-BO')} a ${lim.brutoMax.toLocaleString('es-BO')} kg.`);
  if (!texto(f, 'ticket')) return falta('ticket', 'Escriba el número de ticket de la balanza.');
  if (malo(humedad) || humedad! < lim.humedadMin || humedad! > 30) return falta('humedad_pct', `La humedad va de ${lim.humedadMin} a 30 %.`);
  if ((tipo === 'soya' || impurezas !== null) && (malo(impurezas) || impurezas! < 0 || impurezas! > 20)) return falta('impurezas_pct', 'Las impurezas van de 0 a 20 %.');
  if (danado !== null && (!Number.isFinite(danado) || danado < 0 || danado > 100)) return falta('danado_pct', 'El grano dañado va de 0 a 100 %.');
  if (!texto(f, 'silo_id')) return falta('silo_id', 'Elija el silo de destino.');

  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_entrada_recepcion', {
    p_datos: {
      uid: texto(f, 'uid'), tipo, proveedor_id: texto(f, 'proveedor_id'), producto_id: texto(f, 'producto_id'),
      guia: texto(f, 'guia'), placa: texto(f, 'placa'), chofer: texto(f, 'chofer'), ticket: texto(f, 'ticket'), bruto_kg: bruto,
      humedad_pct: humedad, impurezas_pct: impurezas, danado_pct: danado, silo_id: texto(f, 'silo_id'), observaciones: texto(f, 'observaciones'),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/recepciones');
  redirect(`/produccion/recepciones?entrada=${data}`);
}

/** 2ª pesada: tara y ticket de salida. Si hay alertas, el operador las confirma. Crea el lote con el neto. */
export async function registrarSalida(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const tara = leerKg(texto(f, 'tara_kg') ?? '');
  if (malo(tara) || tara! <= 0) return { ok: false, mensaje: 'Escriba la tara (camión vacío).', campo: 'tara_kg', errorCampo: 'Revise este dato.' };
  if (!texto(f, 'ticket')) return { ok: false, mensaje: 'Escriba el número de ticket de la balanza.', campo: 'ticket', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_salida_recepcion', {
    p_id: id, p_datos: { tara_kg: tara, ticket: texto(f, 'ticket'), confirmar_alertas: f.get('confirmar_alertas') === 'on' },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/recepciones');
  redirect(`/produccion/recepciones/${id}?nueva=1`);
}

/** Anula una recepción con motivo: el lote queda en 0. */
export async function anularRecepcion(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 3) return { ok: false, mensaje: 'Escriba el motivo de la anulación.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_recepcion', { p_id: id, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/recepciones');
  revalidatePath(`/produccion/recepciones/${id}`);
  return { ok: true, mensaje: f.get('en_planta') === '1' ? 'Entrada anulada: el camión ya no figura en planta.' : 'Recepción anulada: el lote quedó en 0.' };
}

/** Rechaza un aditivo en cuarentena (no apto): el lote queda «Rechazado» y no se puede usar. */
export async function rechazarAditivo(recepcionId: string, loteId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba por qué se rechaza el aditivo.', campo: 'motivo', errorCampo: 'Mínimo 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('rechazar_aditivo', { p_lote: loteId, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/recepciones');
  revalidatePath(`/produccion/recepciones/${recepcionId}`);
  return { ok: true, mensaje: 'Aditivo rechazado: su saldo quedó en 0. Devuélvalo al proveedor y deje constancia.' };
}

/** Lote de apertura: inventario físico de soya o aditivo que ya estaba en planta al arrancar. */
export async function registrarLoteApertura(_: Resultado | null, f: FormData): Promise<Resultado> {
  const cantidad = leerKg(texto(f, 'kg') ?? '');
  if (!texto(f, 'producto_id')) return { ok: false, mensaje: 'Elija el producto.', campo: 'producto_id', errorCampo: 'Dato obligatorio.' };
  if (!texto(f, 'silo_id')) return { ok: false, mensaje: 'Elija el silo o almacén.', campo: 'silo_id', errorCampo: 'Dato obligatorio.' };
  if (malo(cantidad) || cantidad! <= 0) return { ok: false, mensaje: 'Escriba los kilos contados.', campo: 'kg', errorCampo: 'Revise este dato.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_lote_apertura', {
    p_datos: { producto_id: texto(f, 'producto_id'), silo_id: texto(f, 'silo_id'), kg: cantidad, fecha: texto(f, 'fecha'),
      codigo: texto(f, 'codigo'), observaciones: texto(f, 'observaciones') },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/produccion/materia-prima');
  revalidatePath('/produccion/recepciones');
  return { ok: true, mensaje: `Lote de apertura registrado con ${cantidad!.toLocaleString('es-BO')} kg.` };
}
