/**
 * Espacio de los silos de harina y lo que falta para que entre la producción programada. Cuentas de lectura:
 * avisan, no reparten harina ni bloquean el plan.
 */
import type { PlanAprobado } from './planAprobado.ts';
import type { PlanProducto } from './planProduccion.ts';

/** espacio_silos_harina(). Con un conteo abierto, quien puede contar solo recibe `conteo_abierto`. */
export interface EspacioSilos {
  calculado_en?: string; conteo_abierto: string | null; silos: number; capacidad_kg?: number; saldo_kg?: number; libre_kg?: number; exceso_kg?: number;
  sin_capacidad?: string[]; capacidad_sin_medir?: string[]; saldo_sin_medir?: string[]; productos?: string[];
}
export interface DiaPrograma { fecha: string; kg: number }

/** Lo que queda después de reservar lugar para la harina que ya está de más en algún silo. Negativo: no cabe ni lo que hay. */
export const libreNeto = (e: Pick<EspacioSilos, 'libre_kg' | 'exceso_kg'>) => Number(e.libre_kg ?? 0) - Number(e.exceso_kg ?? 0);

/**
 * Harina programada por día: el plan aprobado de sus líneas y, los días sin plan aprobado, lo que sugiere el cálculo.
 * Lo ya producido hoy está en los silos: no se cuenta otra vez.
 */
export function programaHarina(d: { hoy: string; planes: PlanProducto[]; productos: { id: string; base: string }[]; aprobado: PlanAprobado | null }, harinas: string[]): DiaPrograma[] {
  const baseDe = new Map(d.productos.map((p) => [p.id, p.base])), bases = new Set(harinas.map((h) => baseDe.get(h) ?? h));
  const porFecha = new Map<string, number>();
  for (const plan of d.planes) {
    if (!bases.has(plan.producto.producto_id)) continue;
    for (const dia of plan.dias) {
      const suyo = (d.aprobado?.dias ?? []).filter((x) => x.fecha === dia.fecha && x.producto_id && (baseDe.get(x.producto_id) ?? x.producto_id) === plan.producto.producto_id);
      const kg = dia.parada ? 0 : suyo.length ? Math.max(0, suyo.reduce((t, x) => t + Number(x.kg), 0) - (dia.fecha === d.hoy ? plan.producidoHoyKg : 0)) : dia.producirKg;
      porFecha.set(dia.fecha, (porFecha.get(dia.fecha) ?? 0) + kg);
    }
  }
  return [...porFecha].map(([fecha, kg]) => ({ fecha, kg: Math.round(kg) })).sort((a, b) => a.fecha.localeCompare(b.fecha));
}

export interface AvisoEspacio {
  neto_kg: number;
  /** Primer día en que lo programado ya no entra, lo programado hasta ese día y lo que hay que envasar antes de terminarlo. Null si todo cabe. */
  excede: { fecha: string; programado_kg: number; envasar_kg: number } | null;
  programado_kg: number; hasta: string | null;
}
/** Suma lo programado día por día contra el espacio neto, sin contar envasados futuros: nadie los tiene programados. */
export function avisoEspacio(e: EspacioSilos, programa: DiaPrograma[]): AvisoEspacio {
  const neto = libreNeto(e);
  let suma = 0, excede: AvisoEspacio['excede'] = null;
  for (const d of programa) {
    suma += d.kg;
    if (!excede && d.kg > 0 && suma > neto + 0.5) excede = { fecha: d.fecha, programado_kg: suma, envasar_kg: Math.round(suma - neto) };
  }
  return { neto_kg: neto, excede, programado_kg: suma, hasta: programa.filter((d) => d.kg > 0).at(-1)?.fecha ?? null };
}
