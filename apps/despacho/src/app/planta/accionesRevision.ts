'use server';
import { randomUUID } from 'node:crypto';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { leerKg } from '@/lib/pesos';
import type { ResultadoFormulario } from '@/componentes/errorCampo';
import type { PreviaCorreccion, PreviaLista } from '@/lib/previaCorreccion';
import type { PreviaHis } from '@/lib/revisionHise';

export type DatosHis = Record<'metodo' | 'kg' | 'unidades' | 'peso_unidad_kg' | 'fundamento' | 'es_total', string>;
type Fallo = { ok: false; mensaje: string; campo?: string };

function refrescar(turnoId: string) {
  for (const r of [`/planta/${turnoId}`, `/planta/${turnoId}/cerrar`, `/produccion/turnos/${turnoId}`, '/produccion/turnos', '/produccion/silos']) revalidatePath(r);
}
const fallo = (e: { code?: string; message: string }): Fallo => ({
  ok: false, mensaje: e.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador.' : mensajeError(e),
});
const texto = (d: FormData, c: string) => String(d.get(c) ?? '').trim();

/** Lee los números como se escriben en planta. Un campo vacío es un dato que falta, nunca un cero. */
function leer(d: DatosHis): { ok: true; datos: Record<string, unknown> } | Fallo {
  const num = (campo: 'kg' | 'unidades' | 'peso_unidad_kg', pide: string) => {
    const n = leerKg(String(d[campo] ?? ''));
    return n == null || !Number.isFinite(n) || n <= 0 ? ({ ok: false, mensaje: pide, campo } as Fallo) : n;
  };
  const datos: Record<string, unknown> = { metodo: d.metodo, fundamento: String(d.fundamento ?? '').trim(), es_total: d.es_total === '1' };
  if (d.metodo === 'big_bags') {
    const u = num('unidades', 'Escriba cuántos big bags fueron.'); if (typeof u !== 'number') return u;
    const p = num('peso_unidad_kg', 'Escriba cuánto pesa cada big bag, en kilos.'); if (typeof p !== 'number') return p;
    datos.unidades = u; datos.peso_unidad_kg = p;
  } else if (d.metodo === 'pesado' || d.metodo === 'estimado') {
    const kg = num('kg', 'Escriba los kilos usados. Si no se usó, elija «No se usó».'); if (typeof kg !== 'number') return kg;
    datos.kg = kg;
  }
  return { ok: true, datos };
}

/** Los movimientos exactos que haría la declaración. No registra nada. */
export async function previaHisExt(turnoId: string, d: DatosHis): Promise<{ ok: true; previa: PreviaHis } | Fallo> {
  const l = leer(d);
  if (!l.ok) return l;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('his_ext_declaracion_previa', { p_turno: turnoId, p_datos: l.datos });
  return error ? fallo(error) : { ok: true, previa: data as PreviaHis };
}

/** Declara lo que mostró la vista previa. El mismo envío dos veces no descuenta dos veces; si algo cambió entre medio, no registra. */
export async function declararHisExt(turnoId: string, uid: string, d: DatosHis, huella: string): Promise<{ ok: true; mensaje: string } | Fallo> {
  const l = leer(d);
  if (!l.ok) return l;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('declarar_his_ext_turno', { p_turno: turnoId, p_uid: uid, p_datos: l.datos, p_huella: huella });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: (data as PreviaHis | null)?.estado === 'repetido' ? 'Ya estaba declarado: no se descontó otra vez.' : 'Declaración registrada. La soya se recalculó una sola vez.' };
}

/** Guarda lo escrito sin tocar inventario, para seguir después. */
export async function guardarBorradorHis(turnoId: string, d: DatosHis): Promise<{ ok: true; mensaje: string } | Fallo> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_avance_revision', { p_turno: turnoId, p_id: randomUUID(), p_datos: { clave: 'his_ext', estado: 'borrador', datos: d } });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Avance guardado. No movió inventario.' };
}

/** Seguimiento de una observación, constancia de un dato sin respaldo o justificación de un silo sobre su capacidad. No mueve inventario. */
export async function guardarAvance(turnoId: string, clave: string, estado: 'en_gestion' | 'sin_respaldo' | 'justificado', _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const nota = texto(d, 'nota');
  const [minimo, pide] = { sin_respaldo: [10, 'Escriba qué se buscó y por qué no hay respaldo (al menos 10 letras).'] as const, justificado: [20, 'Escriba qué se revisó y por qué el silo figura con más de lo que cabe (al menos 20 letras).'] as const, en_gestion: [3, 'Escriba el avance.'] as const }[estado];
  if (nota.length < minimo) return { ok: false, mensaje: pide, campo: 'nota' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_avance_revision', { p_turno: turnoId, p_id: texto(d, 'uid') || randomUUID(), p_datos: { clave, estado, nota, responsable: texto(d, 'responsable') } });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: estado === 'sin_respaldo' ? 'Quedó anotado sin respaldo. El turno sigue sin poder aprobarse.' : estado === 'justificado' ? 'Justificación guardada. Las existencias no cambiaron.' : 'Avance guardado.' };
}

/** Cómo se conoce la cantidad de un consumo ya registrado. No cambia los kilos. */
export async function indicarMetodo(turnoId: string, eventoId: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const metodo = texto(d, 'metodo');
  const datos: Record<string, unknown> = { metodo, fundamento: texto(d, 'fundamento') };
  if (metodo === 'sacos' || metodo === 'big_bags') {
    for (const [campo, pide] of [['unidades', 'Escriba cuántos fueron.'], ['peso_unidad_kg', 'Escriba cuánto pesa cada uno, en kilos.']] as const) {
      const n = leerKg(texto(d, campo));
      if (n == null || !Number.isFinite(n) || n <= 0) return { ok: false, mensaje: pide, campo };
      datos[campo] = n;
    }
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('indicar_metodo_consumo', { p_evento: eventoId, p_datos: datos });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Método guardado. Los kilos no cambiaron.' };
}

export type DatosCorreccion = { horas: Record<string, { horas: string; arranque: string; parada: string }>; his: DatosHis; soya: { fila: string; silo: string; motivo: string } | null };
function datosCorreccion(d: DatosCorreccion): { ok: true; datos: Record<string, unknown> } | Fallo {
  const horas = Object.entries(d.horas).filter(([, x]) => x.horas.trim() || x.arranque || x.parada).map(([equipo_id, x]) => ({ equipo_id, ...x }));
  const datos: Record<string, unknown> = {};
  if (horas.length) datos.horas = horas;
  if (d.his.metodo) { const l = leer(d.his); if (!l.ok) return l; datos.his_ext = l.datos; }
  if (d.soya?.silo) datos.soya = { fila: d.soya.fila, silo: d.soya.silo, motivo: d.soya.motivo.trim() };
  return Object.keys(datos).length ? { ok: true, datos } : { ok: false, mensaje: 'Escriba al menos un dato por corregir.' };
}
/** Qué cambiaría en materia prima, harina, lotes, envasado y despachos. No registra nada ni devuelve el turno. */
export async function previaCorreccion(turnoId: string, d: DatosCorreccion): Promise<{ ok: true; previa: PreviaLista } | Fallo> {
  const l = datosCorreccion(d);
  if (!l.ok) return l;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('turno_correccion_previa', { p_turno: turnoId, p_datos: l.datos });
  if (error) return fallo(error);
  const p = data as PreviaCorreccion;
  return p.estado === 'ok' ? { ok: true, previa: p } : { ok: false, mensaje: p.motivo };
}
/** Registra exactamente lo que se vio. Si algo cambió entre medio, no registra nada. */
export async function aplicarCorreccion(turnoId: string, d: DatosCorreccion, huella: string): Promise<{ ok: true; mensaje: string } | Fallo> {
  const l = datosCorreccion(d);
  if (!l.ok) return l;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('turno_correccion_aplicar', { p_turno: turnoId, p_datos: l.datos, p_huella: huella });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Corrección registrada, igual a la vista previa.' };
}
