'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerDecimal, numeroTexto, repartirMicrolotes, type ParteTexto } from '@/lib/acopioCalidad';
import { leerKg } from '@/lib/pesos';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

/**
 * Fase 1 · B · Acciones de la calidad, los microlotes y la aflatoxina del acopio. Todo pasa por las funciones de la
 * base, que revisan permisos y datos otra vez (y se niegan con el módulo apagado).
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

/** Mensaje claro para el operador: los de la base ya vienen en español; nunca detalles técnicos. */
function mensaje(error: { code?: string; message?: string }): string {
  const m = (error.message ?? '').replace(/^.*?ERROR:\s*/, '');
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01' || error.code === '42703') {
    return 'La calidad y los microlotes del acopio no están disponibles en esta base. Avise al administrador del sistema.';
  }
  if (/row-level security|permission denied/i.test(m)) return 'No tiene permiso para esta acción.';
  if (/violates|constraint|syntax|invalid input/i.test(m)) return 'No se pudo guardar. Revise los datos y vuelva a intentar.';
  return m || 'No se pudo guardar.';
}

const falta = (campo: string, m: string): Resultado => ({ ok: false, mensaje: m, campo, errorCampo: 'Revise este dato.' });

/** Número escrito con coma decimal → texto con punto para la base (que redondea); vacío → null. */
const decimalBase = (t: string | null): string | null | typeof NaN => {
  const v = leerDecimal(t);
  return v === null ? null : Number.isNaN(v) ? NaN : (t ?? '').trim().replace(/\s*(%|ppb)$/i, '').replace(/\s+/g, '').replace(',', '.');
};

const rutasMicrolote = (id: string | null, boleta: string | null) => {
  revalidatePath('/acopio/microlotes');
  revalidatePath('/acopio/calidad');
  if (id) revalidatePath(`/acopio/microlotes/${id}`);
  if (boleta) revalidatePath(`/acopio/${boleta}`);
};

/** Muestra de calidad de una boleta o de un microlote (tableta de recepción). Vuelve al detalle con el aviso. */
export async function registrarCalidad(_: Resultado | null, f: FormData): Promise<Resultado> {
  const boleta = texto(f, 'boleta_id');
  const microlote = texto(f, 'microlote_id');
  if (!boleta) return { ok: false, mensaje: 'Falta la boleta. Recargue la página.' };
  let valores: Record<string, string>;
  let calibres: { clase_id: string; pct: string }[];
  try {
    valores = JSON.parse(texto(f, 'valores') ?? '{}') as Record<string, string>;
    calibres = JSON.parse(texto(f, 'calibres') ?? '[]') as { clase_id: string; pct: string }[];
  } catch {
    return { ok: false, mensaje: 'No se pudo leer la muestra. Recargue la página.' };
  }
  const v: Record<string, string> = {};
  for (const [rubro, t] of Object.entries(valores)) {
    const n = decimalBase(String(t ?? ''));
    if (n === null) continue;
    if (Number.isNaN(n)) return falta(`valor_${rubro}`, 'Hay un resultado que no es un número.');
    v[rubro] = n as string;
  }
  const c: { clase_id: string; pct: string }[] = [];
  for (const x of calibres) {
    const n = decimalBase(String(x.pct ?? ''));
    if (n === null) continue;
    if (Number.isNaN(n)) return falta(`calibre_${x.clase_id}`, 'Hay un porcentaje de calibre que no es un número.');
    c.push({ clase_id: x.clase_id, pct: n as string });
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_calidad_acopio', {
    p_datos: { id: texto(f, 'uid'), boleta_id: boleta, microlote_id: microlote, valores: v, calibres: c, observaciones: texto(f, 'observaciones') },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutasMicrolote(microlote, boleta);
  const aviso = (data as { fuera_aceptacion?: boolean } | null)?.fuera_aceptacion ? '2' : '1';
  redirect(microlote ? `/acopio/microlotes/${microlote}?calidad=${aviso}` : `/acopio/${boleta}?calidad=${aviso}`);
}

/** Divide la boleta en microlotes (uno sin kg lleva lo que queda). La base redondea a 0,01 kg. */
export async function crearMicrolotes(_: Resultado | null, f: FormData): Promise<Resultado> {
  const boleta = texto(f, 'boleta_id');
  if (!boleta) return { ok: false, mensaje: 'Falta la boleta. Recargue la página.' };
  let partes: (ParteTexto & { clase_id?: string; ubicacion?: string; destino_id?: string })[];
  try {
    partes = JSON.parse(texto(f, 'partes') ?? '[]');
  } catch {
    return { ok: false, mensaje: 'No se pudieron leer los microlotes. Recargue la página.' };
  }
  // Las mismas cuentas que la base, para avisar antes; la base vuelve a revisar con el neto y los microlotes de ahora.
  const r = repartirMicrolotes(Number(texto(f, 'neto_kg') ?? 0), Number(texto(f, 'ya_kg') ?? 0), partes);
  if (r.error) return { ok: false, mensaje: r.error };
  const uid = texto(f, 'uid');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('crear_microlotes_acopio', {
    p_datos: {
      boleta_id: boleta,
      partes: partes.map((p, i) => {
        const kg = p.kg.trim() === '' ? null : leerKg(p.kg);
        return {
          // El primero lleva el identificador de la pantalla: si se envía dos veces, la base devuelve los mismos.
          ...(i === 0 && uid ? { id: uid } : {}),
          kg: kg === null ? null : String(kg),
          clase_id: p.clase_id || null, ubicacion: p.ubicacion?.trim() || null, destino_id: p.destino_id || null,
        };
      }),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutasMicrolote(null, boleta);
  redirect(`/acopio/${boleta}?microlotes=1`);
}

/**
 * Resultado de laboratorio de aflatoxina de un microlote, contra el límite de SU destino (el destino no se cambia
 * aquí: lo cambian gerencia o el administrador, con motivo). Cada resultado queda guardado; manda el peor de la muestra.
 */
export async function registrarAflatoxina(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'microlote_id');
  if (!id) return { ok: false, mensaje: 'Falta el microlote. Recargue la página.' };
  const ppb = decimalBase(texto(f, 'ppb'));
  if (ppb === null) return falta('ppb', 'Escriba el resultado de aflatoxina (ppb).');
  if (Number.isNaN(ppb)) return falta('ppb', 'El resultado debe ser un número (por ejemplo 4,5).');
  const b1 = decimalBase(texto(f, 'b1_ppb'));
  if (b1 !== null && Number.isNaN(b1)) return falta('b1_ppb', 'La aflatoxina B1 debe ser un número (por ejemplo 1,2).');
  if (!texto(f, 'metodo')) return falta('metodo', 'Escriba el método del análisis.');
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_aflatoxina_acopio', {
    p_datos: {
      id: texto(f, 'uid'), microlote_id: id, ppb, b1_ppb: b1, metodo: texto(f, 'metodo'), laboratorio: texto(f, 'laboratorio'),
      codigo_muestra: texto(f, 'codigo_muestra'), certificado: texto(f, 'certificado'), fecha: texto(f, 'fecha'),
      ubicacion: texto(f, 'ubicacion'),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutasMicrolote(id, texto(f, 'boleta_id'));
  const r = data as { estado?: string; dictamen_resultado?: string; dictamen?: string; contramuestra_pct?: number | string | null; contramuestra?: boolean } | null;
  const contra = r?.contramuestra ? 'Contramuestra registrada (muestra nueva). ' : '';
  return {
    ok: true,
    mensaje: r?.estado === 'retenido' && r.contramuestra_pct != null
      ? `${contra}Dentro del límite, pero a menos de ${numeroTexto(Number(r.contramuestra_pct))} % de él: el microlote queda retenido para contramuestra. El próximo resultado que se registre es la contramuestra.`
      : r?.estado === 'liberado' && r.contramuestra
        ? 'Contramuestra registrada (muestra nueva): dentro del límite, el microlote queda liberado.'
      : r?.estado === 'liberado'
      ? (r.dictamen === 'fuera_limite' ? 'Resultado registrado. El microlote sigue liberado por decisión del administrador.'
        : 'Resultado registrado: dentro del límite, el microlote queda liberado.')
      : r?.dictamen_resultado === 'dentro_limite'
        ? 'Resultado registrado dentro del límite, pero manda el peor resultado de la muestra: el microlote sigue retenido hasta que gerencia decida.'
        : 'Resultado registrado: el microlote queda retenido hasta que gerencia decida.',
  };
}

/** Retener a la espera de laboratorio (un liberado vuelve a «pendiente de laboratorio»). */
export async function retenerMicrolote(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  const motivo = texto(f, 'motivo');
  if (!id) return { ok: false, mensaje: 'Falta el microlote.' };
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo de la retención (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('retener_microlote_acopio', { p_id: id, p_motivo: motivo, p_ubicacion: texto(f, 'ubicacion') });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutasMicrolote(id, texto(f, 'boleta_id'));
  return { ok: true, mensaje: 'Microlote retenido: queda pendiente de laboratorio.' };
}

/** Decisión de gerencia o del administrador: liberar, cambiar de destino, tomar otra muestra o rechazar, con motivo. */
export async function decidirMicrolote(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  const decision = texto(f, 'decision');
  const motivo = texto(f, 'motivo');
  if (!id) return { ok: false, mensaje: 'Falta el microlote.' };
  if (!decision) return falta('decision', 'Elija la decisión.');
  if (decision === 'cambiar_destino' && !texto(f, 'destino_id')) return falta('destino_id', 'Elija el destino nuevo.');
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo de la decisión (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('decidir_microlote_acopio', {
    p_id: id, p_decision: decision, p_motivo: motivo, p_destino: decision === 'cambiar_destino' ? texto(f, 'destino_id') : null,
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutasMicrolote(id, texto(f, 'boleta_id'));
  const estado = (data as { estado?: string } | null)?.estado;
  return {
    ok: true,
    mensaje: estado === 'liberado' ? 'Decisión guardada: el microlote queda liberado.'
      : estado === 'rechazado' ? 'Decisión guardada: el microlote queda rechazado.'
        : estado === 'pendiente_laboratorio' ? 'Decisión guardada: el microlote queda pendiente de laboratorio.'
          : 'Decisión guardada: el microlote queda retenido hasta que gerencia decida.',
  };
}

/** Anula un microlote con su motivo (gerencia o administrador): sus kg vuelven a quedar libres en la boleta. */
export async function anularMicrolote(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  const motivo = texto(f, 'motivo');
  if (!id) return { ok: false, mensaje: 'Falta el microlote.' };
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo de la anulación (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_microlote_acopio', { p_id: id, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutasMicrolote(id, texto(f, 'boleta_id'));
  return { ok: true, mensaje: 'Microlote anulado. Sus kg vuelven a quedar libres en la boleta.' };
}

/**
 * Configuración de la calidad (solo el administrador): aflatoxina obligatoria, tolerancia de la suma de calibres y
 * margen para contramuestra (vacío = no se retiene para contramuestra; solo si el formulario lo trae).
 */
export async function guardarConfiguracionCalidad(_: Resultado | null, f: FormData): Promise<Resultado> {
  const tol = decimalBase(texto(f, 'calibres_tolerancia_pct') ?? '0');
  if (tol === null || Number.isNaN(tol)) return falta('calibres_tolerancia_pct', 'La tolerancia debe ser un número (por ejemplo 0,5).');
  const datos: Record<string, unknown> = { aflatoxina_obligatoria: f.get('aflatoxina_obligatoria') === 'on', calibres_tolerancia_pct: tol, motivo: texto(f, 'motivo') };
  if (f.has('aflatoxina_margen_contramuestra_pct')) {
    const t = texto(f, 'aflatoxina_margen_contramuestra_pct');
    const v = leerDecimal(t);
    if (v !== null && (Number.isNaN(v) || v < 0 || v > 50)) {
      return falta('aflatoxina_margen_contramuestra_pct', 'El margen para contramuestra va de 0 a 50 % (vacío o 0 = no se retiene).');
    }
    datos.aflatoxina_margen_contramuestra_pct = decimalBase(t);
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('guardar_configuracion_calidad_acopio', { p_datos: datos });
  if (error) {
    const campo = /motivo/i.test(error.message ?? '') ? 'motivo' : /contramuestra/i.test(error.message ?? '') ? 'aflatoxina_margen_contramuestra_pct' : null;
    return { ok: false, mensaje: mensaje(error), ...(campo ? { campo, errorCampo: 'Revise este dato.' } : {}) };
  }
  revalidatePath('/acopio/configuracion');
  return { ok: true, mensaje: data === false ? 'No había cambios que guardar.' : 'Configuración de la calidad guardada (queda en la historia con su motivo).' };
}

/** Destino con su límite de aflatoxina y la acción fuera de límite (solo el administrador). */
export async function guardarDestino(_: Resultado | null, f: FormData): Promise<Resultado> {
  const limite = decimalBase(texto(f, 'limite_ppb'));
  if (!texto(f, 'nombre')) return falta('nombre', 'Escriba el destino.');
  if (limite === null || Number.isNaN(limite)) return falta('limite_ppb', 'Escriba el límite en ppb (por ejemplo 4 o 10,5).');
  const limiteB1 = decimalBase(texto(f, 'limite_b1_ppb'));
  if (limiteB1 !== null && Number.isNaN(limiteB1)) return falta('limite_b1_ppb', 'El límite de B1 debe ser un número (por ejemplo 2).');
  if (!texto(f, 'accion')) return falta('accion', 'Elija qué corresponde fuera de límite.');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_destino_aflatoxina', {
    p_id: texto(f, 'id'),
    p_datos: {
      nombre: texto(f, 'nombre'), limite_ppb: limite, limite_b1_ppb: limiteB1, accion: texto(f, 'accion'), activo: f.get('activo') === 'on',
      motivo: texto(f, 'motivo'),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath('/acopio/configuracion');
  return { ok: true, mensaje: 'Destino guardado.' };
}
