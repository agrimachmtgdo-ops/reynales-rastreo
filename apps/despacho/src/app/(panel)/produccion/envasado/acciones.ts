'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { kgTexto, mensajePin, type RespuestaPin } from '@/lib/turnos';
import { leerKg } from '@/lib/pesos';
import { leerUltimo } from '@/lib/ultimoSaco';
import { mensajeError } from '@/lib/errores';
import { leerCantidad, notaConteo, resultadoEnvasado } from '@/lib/envasadoSilo';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const PRESENTACIONES_SILO = ['saco_50', 'saco_40', 'big_bag_1200'] as const;
const FALTA = 'Esta función todavía no está habilitada. Avise al administrador del sistema.';

function errorBase(error: { code?: string; message: string }): Resultado {
  if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: FALTA };
  const sinPermisoGenerico = error.code === '42501' && /^permission denied/i.test(error.message);
  if (sinPermisoGenerico || error.code === 'PGRST301' || error.code === 'PGRST303' || /jwt/i.test(error.message)) {
    return { ok: false, mensaje: 'La sesión venció o no tiene permiso: inicie sesión de nuevo.' };
  }
  return { ok: false, mensaje: mensajeError(error) };
}

function revalidar() {
  for (const r of ['/produccion/envasado', '/planta/envasar-silo', '/produccion/silos', '/produccion/turnos', '/lotes']) revalidatePath(r);
}

/** datetime-local en hora de La Paz (UTC−4, sin horario de verano) → texto con zona, o null. */
const horaBo = (f: FormData, k: string) => { const v = texto(f, k); return v && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(v) ? `${v}:00-04:00` : null; };

/** Empieza un envasado: anota el silo y la hora. No descuenta nada. */
async function iniciarEnvasado(f: FormData): Promise<Resultado> {
  if (!texto(f, 'silo_id')) return { ok: false, mensaje: 'Elija el silo del que va a envasar.', campo: 'silo_id', errorCampo: 'Dato obligatorio.' };
  if (!texto(f, 'producto_id')) return { ok: false, mensaje: 'Elija el producto.', campo: 'producto_id', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('iniciar_envasado_silo', { p_datos: { id: texto(f, 'uid'), silo_id: texto(f, 'silo_id'), producto_id: texto(f, 'producto_id'), presentacion: texto(f, 'presentacion') } });
  if (error) return errorBase(error);
  revalidar();
  return { ok: true, mensaje: `Empezó el envasado desde ${(data as { silo?: string }).silo ?? 'el silo'}. Todavía no se descontó nada.` };
}

/** Guarda lo contado hasta ahora, anota el fin o descarta un envasado empezado. No descuenta nada. */
export async function avanzarEnvasado(id: string, paso: 'avance' | 'terminar' | 'descartar', _: Resultado | null, f: FormData): Promise<Resultado> {
  const unidades = (texto(f, 'unidades') ?? '').replace(/\./g, '');
  if (paso === 'avance' && !/^[1-9]\d{0,3}$/.test(unidades)) return { ok: false, mensaje: 'Escriba cuántos van hasta ahora.', campo: 'unidades', errorCampo: 'Número entero mayor que cero.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('avanzar_envasado_silo', { p_id: id, p_datos: paso === 'descartar' ? { descartar: true, motivo: texto(f, 'motivo') } : { unidades: unidades || null, ...(paso === 'terminar' ? { terminado_en: new Date().toISOString() } : {}) } });
  if (error) return errorBase(error);
  revalidar();
  return { ok: true, mensaje: paso === 'avance' ? 'Avance guardado. Todavía no se descontó nada.' : paso === 'terminar' ? 'Terminado. Falta contar, firmar y registrar.' : 'Envasado descartado.' };
}

/**
 * Obs. 44 y 48 · PLANTA, PRODUCCIÓN O ADMINISTRADOR: envasa harina de un silo de producto con la firma del encargado.
 * La base pone el tope (saldo del silo + tolerancia; más, solo con un conteo firmado) y guarda la nave.
 */
export async function envasarDesdeSilo(_: Resultado | null, f: FormData): Promise<Resultado> {
  if (f.get('modo') === 'empezar') return iniciarEnvasado(f);
  const uid = texto(f, 'uid');
  if (!uid || !/^[0-9a-f-]{36}$/i.test(uid)) return { ok: false, mensaje: 'Recargue la página e inténtelo de nuevo.' };
  const silo = texto(f, 'silo_id');
  if (!silo) return { ok: false, mensaje: 'Elija el silo del que sale lo envasado.', campo: 'silo_id', errorCampo: 'Dato obligatorio.' };
  const producto = texto(f, 'producto_id');
  if (!producto) return { ok: false, mensaje: 'Elija el producto.', campo: 'producto_id', errorCampo: 'Dato obligatorio.' };
  const pres = texto(f, 'presentacion');
  if (!pres || !(PRESENTACIONES_SILO as readonly string[]).includes(pres)) return { ok: false, mensaje: 'Elija la presentación.', campo: 'presentacion', errorCampo: 'Dato obligatorio.' };
  const unidades = Number((texto(f, 'unidades') ?? '').replace(/\./g, ''));
  if (!Number.isInteger(unidades) || unidades < 1) return { ok: false, mensaje: 'Escriba cuántos sacos o big bags se envasaron.', campo: 'unidades', errorCampo: 'Número entero mayor que cero.' };
  const balanzaTxt = texto(f, 'kg_balanza');
  const balanza = balanzaTxt ? leerKg(balanzaTxt) : null;
  if (balanza != null && (Number.isNaN(balanza) || balanza <= 0)) return { ok: false, mensaje: 'Revise el peso de balanza.', campo: 'kg_balanza', errorCampo: 'Número no válido.' };
  const ultimo = leerUltimo((k) => f.get(k));
  if (!ultimo.ok) return { ok: false, mensaje: ultimo.error, campo: ultimo.campo, errorCampo: ultimo.error };
  const iniciadoEn = horaBo(f, 'iniciado_en'), envasadoEn = horaBo(f, 'envasado_en');
  if (!iniciadoEn) return { ok: false, mensaje: 'Escriba cuándo empezó el envasado.', campo: 'iniciado_en', errorCampo: 'Dato obligatorio.' };
  if (!envasadoEn) return { ok: false, mensaje: 'Escriba cuándo terminó el envasado.', campo: 'envasado_en', errorCampo: 'Dato obligatorio.' };
  if (envasadoEn <= iniciadoEn) return { ok: false, mensaje: 'La hora de fin tiene que ser posterior a la de inicio.', campo: 'envasado_en', errorCampo: 'Anterior al inicio.' };
  const vacio = f.get('silo_vacio') === '1';
  const comprobacion = { en: horaBo(f, 'vacio_en'), metodo: texto(f, 'vacio_metodo'), flujo: texto(f, 'vacio_flujo'), nota: (texto(f, 'vacio_nota') ?? '').slice(0, 300) || null };
  if (vacio && (!comprobacion.en || !comprobacion.metodo || !comprobacion.flujo)) {
    return { ok: false, mensaje: 'Para dar el silo por vacío, indique cuándo se comprobó, cómo y si entraba harina.', campo: !comprobacion.metodo ? 'vacio_metodo' : 'vacio_en', errorCampo: 'Falta la comprobación.' };
  }
  const jefe = texto(f, 'jefe_id');
  if (!jefe) return { ok: false, mensaje: 'Elija el encargado que firma.', campo: 'jefe_id', errorCampo: 'Dato obligatorio.' };
  const pin = texto(f, 'pin');
  if (!pin || !/^[0-9]{4,8}$/.test(pin)) return { ok: false, mensaje: 'Escriba el PIN del encargado (4 a 8 números).', campo: 'pin', errorCampo: 'De 4 a 8 números.' };
  const nave = (texto(f, 'nave') ?? '').slice(0, 40) || null;
  // Conteo a ciegas: el número se confirma sin ver el saldo; si se volvió a contar, el primer conteo queda en la nota y,
  // aparte, en el envasado (la base avisa a gerencia si cambió).
  const conteo = notaConteo({ confirmado: f.get('conteo_confirmado') === '1', recuentos: f.get('recuentos'), primero: f.get('primer_conteo') }, unidades);
  if (!conteo.confirmado) {
    return { ok: false, mensaje: 'Confirme el conteo de sacos antes de registrar.', campo: 'unidades', errorCampo: 'Falta confirmar el conteo.' };
  }
  const notaUsuario = texto(f, 'nota');
  const motivoRecuento = (texto(f, 'motivo_recuento') ?? '').slice(0, 120);
  if (conteo.nota && motivoRecuento.length < 5) return { ok: false, mensaje: 'Escriba por qué se volvió a contar.', campo: 'motivo_recuento', errorCampo: 'Al menos 5 letras.' };
  const nota = [conteo.nota, motivoRecuento && conteo.nota ? `Motivo: ${motivoRecuento}` : null, notaUsuario].filter(Boolean).join(' · ').slice(0, 500) || null;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('confirmar_envasado_silo', { p_datos: {
    uid, abierto_id: texto(f, 'abierto_id'), silo_id: silo, producto_id: producto, presentacion: pres, unidades, kg_balanza: balanza, iniciado_en: iniciadoEn, envasado_en: envasadoEn,
    destino: (texto(f, 'destino') ?? '').slice(0, 120) || null, nota,
    nave, jefe_id: jefe, pin,
    primer_conteo: leerCantidad(texto(f, 'primer_conteo') ?? '') || unidades, recuentos: Number(texto(f, 'recuentos') ?? 0) || 0,
    silo_vacio: vacio, ...(vacio ? { comprobacion } : {}), ...ultimo.datos,
  } });
  if (error) {
    const r = errorBase(error);
    return /^(El silo .* tiene .* kg en el sistema|Lo contado .* pasa lo que el sistema tiene)/.test(r.mensaje ?? '') ? { ...r, campo: 'unidades', errorCampo: 'Pasa el saldo del silo.' } : r;
  }
  const r = data as RespuestaPin & { silo?: string; partes?: { codigo: string; kg: number; unidades: number }[]; ajuste_kg?: number; saldo_silo_kg?: number; propone_cierre_lote?: boolean;
    saldo_sistema_kg?: number; diferencia_kg?: number | null; aviso?: string | null; cierre?: { diferencia_kg?: number }; cerrado?: boolean };
  const m = mensajePin(r);
  if (m) return { ok: false, mensaje: m, campo: r.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: r.estado === 'jefe_inactivo' ? 'Encargado inactivo.' : 'Revise el PIN.' };
  if ((r.estado as string) === 'repetido') return { ok: true, mensaje: 'Este envasado ya estaba registrado.' };
  // El cierre del lote va en la misma operación: si algo falla, no queda registrado a medias. El detalle, solo para quien supervisa.
  const d = Number(r.cierre?.diferencia_kg ?? 0);
  const cierre = !vacio ? '' : !r.cierre ? 'El lote del silo quedó cerrado, con la comprobación del vacío.'
    : `Lote del silo cerrado con lo contado: ${d === 0 ? 'el sistema coincidía.' : d < 0 ? `el sistema tenía ${kgTexto(-d)} más de lo que había.` : `había ${kgTexto(d)} más de lo que tenía el sistema.`}`;
  revalidar();
  const partes = (r.partes ?? []).map((p) => `${p.codigo} (${kgTexto(p.kg)})`).join(', ');
  return { ok: true, mensaje: [
    `Envasado registrado desde ${r.silo ?? 'el silo'}: ${partes}${nave ? ` · ${nave}` : ''}.`,
    r.ajuste_kg ? `Con el conteo firmado, ${kgTexto(r.ajuste_kg)} más que el sistema quedaron como ajuste.` : '',
    cierre,
    // La base manda el saldo solo a quien supervisa: para el operador sería el número esperado del próximo conteo.
    !cierre && r.saldo_silo_kg != null ? `Quedan ${kgTexto(r.saldo_silo_kg)} en el silo, según el sistema.` : '',
    resultadoEnvasado(r, Boolean(cierre)),
    !cierre && r.propone_cierre_lote ? 'El silo quedó vacío: cuente 0 en Conteo de silos y cierre el lote desde su fila.' : '',
  ].filter(Boolean).join(' ') };
}

/** PRODUCCIÓN O ADMINISTRADOR: anula un envasado desde silo (la harina vuelve al silo si los sacos no salieron). */
export async function anularEnvasadoSilo(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba por qué se anula (al menos 5 letras).', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_envasado_silo', { p_id: id, p_motivo: motivo.slice(0, 300) });
  if (error) return errorBase(error);
  revalidar();
  return { ok: true, mensaje: 'Envasado anulado: la harina volvió al silo.' };
}
