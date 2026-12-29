import { limpio } from './reglasInv.ts';
import type { DatosPanel } from './vistas.ts';

/**
 * Rotación del producto terminado (01.03-C), por producto y por clase, con lo que de verdad salió: lo cargado menos lo devuelto. No cuenta envasados, traslados ni ajustes.
 * El período empieza cuando hay con qué comparar: al día siguiente del último inventario inicial o, sin él, el día de su primer registro. Antes de eso el saldo de cada día no es real.
 */
export interface RotacionPT { base: string; /** null: todo el producto. */ clase: string | null; desde: string; hasta: string; dias: number; /** Días con alguna salida. En los demás no figura ninguna: el ERP no guarda que alguien lo haya comprobado. */ conSalida: number; despachado: number; medio: number; /** Veces que salió el inventario medio. null: sin base. */ rotacion: number | null; diario: number; apto: number; /** Días que alcanza lo liberado a ese ritmo. null: no salió nada o son pocos días. */ cobertura: number | null; /** Kilos facturados en el mismo período. null: no se pudo leer o su cargo no lo ve. Solo por producto: una factura no siempre dice la clase. */ facturado: number | null }
const DIA = 86_400_000, dia = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10), mas = (f: string, n: number) => new Date(Date.parse(f) + n * DIA).toISOString().slice(0, 10);
/** Con menos días que estos no hay un promedio que sirva para decidir. */
export const MIN_ROTACION = 7;

export function rotacionDe(d: DatosPanel, lotes: { base: string; producto_id: string; clase: string; kg: number; restringido: number }[]): RotacionPT[] | null {
  const x = d.almacen?.terminados, inv = d.inventario; if (!x?.movimientos || !inv) return null;
  const base = (id: string) => inv.bases.get(id) ?? id, ms = x.movimientos.map((m) => ({ ...m, dia: dia(m.en) })), primero = ms.map((m) => m.dia).sort()[0]; if (!primero) return [];
  const ayer = mas(d.hoy, -1), claseDe = new Map(lotes.map((l) => [l.producto_id, l.clase])), nombre = (id: string) => claseDe.get(id) ?? inv.nombres.get(id) ?? 'Sin nombre';
  // Se parte de lo que hoy dicen los libros de todos sus lotes, también lo negativo, y se camina hacia atrás.
  const todos = d.almacen!.lotes?.filter((l) => l.clase === 'terminado') ?? [], de = (b: string, clase: string | null, ids: Set<string>): RotacionPT => {
    const suyos = ms.filter((m) => ids.has(m.producto_id)), inicial = suyos.filter((m) => m.tipo === 'inventario_inicial').map((m) => m.dia).sort().at(-1), ahora = todos.filter((l) => ids.has(l.producto_id)).reduce((s, l) => s + l.kg, 0), antes = ahora - suyos.reduce((s, m) => s + m.kg, 0), desde = inicial ? mas(inicial, 1) : suyos.length && Math.abs(antes) < 0.05 ? suyos.map((m) => m.dia).sort()[0]! : primero, dias = Math.max(0, Math.round((Date.parse(ayer) - Date.parse(desde)) / DIA) + 1), porDia = new Map<string, number>(), sale = new Map<string, number>();
    for (const m of suyos) { porDia.set(m.dia, (porDia.get(m.dia) ?? 0) + m.kg); if ((m.tipo === 'carga' || m.tipo === 'devolucion') && m.dia >= desde && m.dia <= ayer) sale.set(m.dia, (sale.get(m.dia) ?? 0) - m.kg); }
    let saldo = ahora - (porDia.get(d.hoy) ?? 0), total = 0;
    for (let i = 0; i < dias; i++) { total += saldo; saldo -= porDia.get(mas(ayer, -i)) ?? 0; }
    const despachado = limpio([...sale.values()].reduce((s, k) => s + k, 0)), medio = dias ? limpio(total / dias) : 0, diario = dias ? despachado / dias : 0, apto = limpio(lotes.filter((l) => ids.has(l.producto_id)).reduce((s, l) => s + l.kg - l.restringido, 0)), sirve = dias >= MIN_ROTACION;
    return { base: b, clase, desde, hasta: ayer, dias, conSalida: [...sale.values()].filter((k) => k > 0).length, despachado, medio, rotacion: sirve && medio > 0 ? despachado / medio : null, diario, apto, cobertura: sirve && diario > 0 ? apto / diario : null, facturado: clase === null && x.facturado ? limpio(x.facturado.filter((q) => ids.has(base(q.producto_id)) || ids.has(q.producto_id)).filter((q) => q.fecha >= desde && q.fecha <= ayer).reduce((s, q) => s + q.kg, 0)) : null };
  };
  const ids = new Set([...ms.map((m) => m.producto_id), ...lotes.map((l) => l.producto_id)]), bases = [...new Set([...ids].map(base))];
  return bases.flatMap((b) => { const suyos = [...ids].filter((q) => base(q) === b); return [de(b, null, new Set([b, ...suyos])), ...(suyos.length > 1 || suyos[0] !== b ? suyos.map((q) => de(b, nombre(q), new Set([q]))).sort((p, q) => p.clase!.localeCompare(q.clase!, 'es', { numeric: true })) : [])]; });
}
