/**
 * Reparto automático de la carga entre lotes del inventario (Almacén, ficha del camión).
 * Se escribe cuánto sube del producto y se descuenta de los lotes en orden FEFO:
 * primero el liberado que vence antes. Solo usa lotes liberados y sin vencer, de la misma
 * presentación que el primero (no se mezclan sacos con big bags o granel).
 * Sirve para la vista previa en pantalla y para la acción del servidor (misma cuenta en los dos lados).
 */
export interface LoteReparto {
  id: string;
  codigo: string;
  vence: string | null;
  fecha_produccion: string;
  presentacion: string;
  estado: string;
  saldo_unidades: number | null;
  saldo_kg: number;
}

export interface LineaReparto { id: string; codigo: string; cantidad: number; saldo: number }

export interface Reparto {
  lineas: LineaReparto[];
  /** Lo que no alcanzó a cubrirse con lotes liberados (0 si alcanza). */
  falta: number;
  /** Total disponible para repartir (lotes liberados y sin vencer). */
  disponible: number;
  presentacion: string | null;
}

/** Saldo del lote en la unidad en que se carga: sacos o big bags, o kg si es granel. */
export const saldoEnUnidad = (l: Pick<LoteReparto, 'presentacion' | 'saldo_unidades' | 'saldo_kg'>) =>
  l.presentacion === 'granel' ? Number(l.saldo_kg) || 0 : Number(l.saldo_unidades) || 0;

export const usableEnAuto = (l: LoteReparto, hoy: string) => l.estado === 'liberado' && !(l.vence && l.vence < hoy) && saldoEnUnidad(l) > 0;

/** Orden FEFO: vence antes, luego producción más antigua, luego código. */
export function ordenFefo<T extends Pick<LoteReparto, 'vence' | 'fecha_produccion' | 'codigo'>>(lotes: T[]): T[] {
  return [...lotes].sort((a, b) =>
    (a.vence ?? '9999-12-31').localeCompare(b.vence ?? '9999-12-31')
    || a.fecha_produccion.localeCompare(b.fecha_produccion)
    || a.codigo.localeCompare(b.codigo));
}

export function repartir(lotes: LoteReparto[], cantidad: number, hoy: string): Reparto {
  const usables = ordenFefo(lotes.filter((l) => usableEnAuto(l, hoy)));
  const presentacion = usables[0]?.presentacion ?? null;
  const misma = usables.filter((l) => l.presentacion === presentacion);
  const disponible = misma.reduce((s, l) => s + saldoEnUnidad(l), 0);
  const lineas: LineaReparto[] = [];
  let resto = Number.isFinite(cantidad) && cantidad > 0 ? cantidad : 0;
  for (const l of misma) {
    if (resto <= 0) break;
    const saldo = saldoEnUnidad(l);
    const toma = Math.min(saldo, resto);
    lineas.push({ id: l.id, codigo: l.codigo, cantidad: toma, saldo });
    resto = Math.round((resto - toma) * 1000) / 1000;
  }
  return { lineas, falta: resto, disponible, presentacion };
}
