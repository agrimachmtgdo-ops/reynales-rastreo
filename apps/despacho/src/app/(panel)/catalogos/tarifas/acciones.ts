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
/** «1.500», «1500,50» o «1500.5» → número. */
function numero(f: FormData, k: string): number | null {
  const t = texto(f, k);
  if (t === null) return null;
  return Number(/,\d{1,2}$/.test(t) ? t.replace(/\./g, '').replace(',', '.') : t.replace(/,/g, ''));
}
function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01' || error.message.includes('tipos_tarifa') && error.message.includes('does not exist')) {
    return 'Falta aplicar en Supabase la migración de tarifas (20270112000100_tipos_tarifa.sql).';
  }
  if (error.code === '23505') return 'Ya existe una forma de cobro con ese nombre y esos kg.';
  if (error.code === '42501') return 'Solo el administrador o logística cambian las tarifas.';
  return mensajeError(error);
}
function refrescar() {
  revalidatePath('/catalogos/tarifas');
  revalidatePath('/programa', 'layout');
}

/** Crea o corrige una forma de cobro: por camión (viaje) o por peso con los kg de cada unidad. */
export async function guardarTipoTarifa(clave: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nombre = texto(f, 'nombre');
  const porPeso = texto(f, 'calculo') === 'peso';
  const kg = porPeso ? numero(f, 'kg') : null;
  if (!nombre) return { ok: false, mensaje: 'Escriba el nombre (por ejemplo «bolsa»).', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  if (porPeso && (kg === null || !Number.isFinite(kg) || kg <= 0)) {
    return { ok: false, mensaje: 'Escriba cuántos kg tiene cada unidad (por ejemplo 50).', campo: 'kg', errorCampo: 'Kg no válidos.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_tipo_tarifa', {
    p_clave: clave, p_nombre: nombre, p_kg: kg, p_activo: clave === null ? true : f.get('activo') === 'on',
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: clave ? 'Forma de cobro guardada.' : 'Forma de cobro agregada.' };
}

/** Agrega o corrige una tarifa del tarifario por ruta. */
export async function guardarTarifaRuta(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const hasta = texto(f, 'hasta_id');
  const tarifa = numero(f, 'tarifa');
  const desde = texto(f, 'vigente_desde');
  const hastaFecha = texto(f, 'vigente_hasta');
  if (!hasta) return { ok: false, mensaje: 'Elija el destino o punto de transbordo.', campo: 'hasta_id', errorCampo: 'Dato obligatorio.' };
  if (tarifa === null || !Number.isFinite(tarifa) || tarifa <= 0) {
    return { ok: false, mensaje: 'Escriba la tarifa (mayor que cero).', campo: 'tarifa', errorCampo: 'Tarifa no válida.' };
  }
  if (desde && hastaFecha && hastaFecha < desde) {
    return { ok: false, mensaje: 'La vigencia termina antes de empezar.', campo: 'vigente_hasta', errorCampo: 'Fecha anterior al inicio.' };
  }
  const fila = {
    transportista_id: texto(f, 'transportista_id'), origen_id: texto(f, 'origen_id'), hasta_id: hasta, tarifa,
    tarifa_tipo: texto(f, 'tarifa_tipo') ?? 'viaje', moneda: texto(f, 'moneda') === 'USD' ? 'USD' : 'BOB',
    vigente_hasta: hastaFecha, nota: texto(f, 'nota'), ...(desde ? { vigente_desde: desde } : {}),
  };
  if (fila.origen_id && fila.origen_id === hasta) {
    return { ok: false, mensaje: 'El origen y el destino son el mismo lugar.', campo: 'origen_id', errorCampo: 'Elija otro origen.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = id
    ? await supabase.from('tarifas_ruta').update(fila).eq('id', id)
    : await supabase.from('tarifas_ruta').insert(fila);
  if (error) return { ok: false, mensaje: mensaje(error) };

  // Renovación: la tarifa anterior de la misma ruta se cierra el día antes de que empiece la nueva.
  const anterior = id ? null : texto(f, 'cerrar_anterior');
  let cerrada = false;
  if (anterior) {
    const inicio = desde ?? new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
    const dia = new Date(`${inicio}T12:00:00Z`);
    dia.setUTCDate(dia.getUTCDate() - 1);
    const fin = dia.toISOString().slice(0, 10);
    const { data, error: e2 } = await supabase.from('tarifas_ruta').update({ vigente_hasta: fin })
      .eq('id', anterior).lt('vigente_desde', inicio).or(`vigente_hasta.is.null,vigente_hasta.gte.${inicio}`)
      .select('id');
    if (e2) return { ok: false, mensaje: `La tarifa nueva se guardó, pero no se pudo cerrar la anterior: ${mensaje(e2)}` };
    cerrada = (data ?? []).length > 0;
  }
  refrescar();
  // Edición y renovación se abren desde la lista: al guardar se vuelve a ella.
  if (id || f.get('volver') === '1') redirect(`/catalogos/tarifas?guardado=${id ? 'corregida' : cerrada ? 'renovada' : 'agregada'}`);
  return { ok: true, mensaje: cerrada ? 'Tarifa agregada; la anterior quedó cerrada.' : 'Tarifa agregada al tarifario.' };
}

export async function borrarTarifaRuta(id: string, _: Resultado | null): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.from('tarifas_ruta').delete().eq('id', id);
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  redirect('/catalogos/tarifas?guardado=quitada');
}

/** Porcentaje sobre el tarifario desde el que «Pedir camiones» avisa. */
export async function fijarAlertaTarifa(_: Resultado | null, f: FormData): Promise<Resultado> {
  const pct = numero(f, 'pct');
  if (pct === null || !Number.isFinite(pct) || pct < 0 || pct > 200) {
    return { ok: false, mensaje: 'Escriba un porcentaje entre 0 y 200.', campo: 'pct', errorCampo: 'Entre 0 y 200.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_tarifa_alerta_pct', { p_pct: pct });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: `Aviso guardado: se avisará cuando la tarifa supere en más de ${pct} % la del tarifario.` };
}
