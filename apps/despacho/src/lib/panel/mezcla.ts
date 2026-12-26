/**
 * Panel gerencial · de qué se hizo la harina (01.02). Las dos extrusoras reciben la misma mezcla, así que se cuenta una sola vez. Un ingrediente se nombra solo si el silo
 * del que salió lo tiene asignado: lo demás queda «sin identificar» y nunca se reparte en proporción.
 */
import { formaConsumo, type EventoBalance } from './balance.ts';
import { certezaDe, CERTEZA, cifra, kgExacto, suma, type CeldaTabla, type Tabla } from './modelo.ts';

export interface SiloMaterial { codigo: string; producto_id: string | null; producto: string | null }
/** Fórmula aprobada y vigente de la línea. */
export interface Formula { codigo: string; version: number; desde: string; tolerancia: number; pct: Map<string, number> }
export interface Ingrediente { clave: string; nombre: string; producto_id: string | null; clase: string; silos: string[]; kg: number; pct: number; estimado: number; sinLote: number; registros: number; metodo: string }

const CLASE: Record<string, string> = { materia_prima: 'Soya', aditivo: 'Adición manual', subproducto: 'HIS-EXT que vuelve' };
const CERTEZAS = { pesado: 'medido', turno: 'declarado', receta: 'estimado', aproximado: 'estimado', repartido: 'estimado' } as const;
export function ingredientes(eventos: EventoBalance[], turnos: Set<string>, silos: Map<string, SiloMaterial>): Ingrediente[] {
  const es = eventos.filter((e) => e.tipo === 'consumo' && turnos.has(e.turno_id)), total = suma(es.map((e) => Number(e.kg))), g = new Map<string, EventoBalance[]>();
  for (const e of es) { const s = e.silo_id ? silos.get(e.silo_id) : undefined, k = e.clase === 'aditivo' ? `aditivo|${s?.producto_id ?? e.silo_id ?? ''}` : e.clase ?? 'otro'; g.set(k, [...(g.get(k) ?? []), e]); }
  return [...g].map(([clave, xs]): Ingrediente => {
    const s = xs[0]!.silo_id ? silos.get(xs[0]!.silo_id) : undefined, clase = xs[0]!.clase ?? 'otro', kg = suma(xs.map((e) => Number(e.kg))), codigos = [...new Set(xs.map((e) => (e.silo_id && silos.get(e.silo_id)?.codigo) || 'sin silo anotado'))].sort();
    const metodo = certezaDe(xs.map((e) => ({ certeza: CERTEZAS[formaConsumo(e)], valor: Number(e.kg), como: '' })));
    return { clave, clase, nombre: clase === 'aditivo' ? s?.producto ?? `Sin identificar, silo ${codigos[0]}` : CLASE[clase] ?? 'Otro consumo', producto_id: s?.producto_id ?? null, silos: codigos, kg, pct: total ? (kg / total) * 100 : 0, estimado: suma(xs.filter((e) => CERTEZAS[formaConsumo(e)] === 'estimado').map((e) => Number(e.kg))), sinLote: xs.filter((e) => !e.lote_id).length, registros: xs.length, metodo: CERTEZA[metodo] };
  }).sort((a, b) => (a.clase === 'aditivo' ? 1 : 0) - (b.clase === 'aditivo' ? 1 : 0) || b.kg - a.kg);
}

/** `formula` undefined: no se pudo leer; null: no hay ninguna aprobada. */
export function tablaMezcla(xs: Ingrediente[], formula: Formula | null | undefined): Tabla {
  const sin = xs.filter((x) => x.clase === 'aditivo' && !x.producto_id), desvio = (x: Ingrediente): CeldaTabla => {
    const meta = x.producto_id ? formula?.pct.get(x.producto_id) : undefined;
    if (!formula || meta === undefined) return { t: 'Sin base', v: null };
    const d = Math.round((x.pct - meta) * 10) / 10; return { t: `${d > 0 ? '+' : ''}${d.toLocaleString('es-BO')} puntos`, v: d, tono: Math.abs(d) > formula.tolerancia ? 'atencion' : 'bien' };
  };
  return {
    id: 'mezcla', titulo: 'Mezcla común de las dos extrusoras', columnas: [{ t: 'Ingrediente' }, { t: 'De dónde salió' }, { t: 'Kilos', der: true }, { t: 'Parte de la mezcla', der: true }, { t: 'Cómo se obtuvo' }, { t: 'Con lote anotado', der: true }, { t: 'Contra la fórmula', der: true }],
    nota: `${formula ? `Fórmula ${formula.codigo}, versión ${formula.version}.` : formula === null ? 'No hay una fórmula aprobada y vigente en el ERP: no se puede medir la desviación.' : 'No se pudo leer la fórmula.'} ${sin.length ? `${cifra(suma(sin.map((x) => x.kg)), 'kg')} de adiciones no se pueden nombrar porque su silo no tiene producto asignado. ` : ''}Es una sola mezcla: no se reparte por máquina.`,
    filas: xs.map((x) => [{ t: x.nombre, tono: x.clase === 'aditivo' && !x.producto_id ? 'atencion' as const : undefined }, { t: x.silos.join(', ') }, kgExacto(x.kg), { t: cifra(x.pct, '%'), v: Math.round(x.pct * 10) / 10 }, { t: x.metodo }, { t: `${x.registros - x.sinLote} de ${x.registros}`, v: null }, desvio(x)]), vacio: 'Ningún turno del período anotó consumos.', enlace: { t: 'Abrir mezcla', href: '/produccion/mezcla' },
  };
}

/** HIS-EXT de la línea que lo genera a la que lo usa. Pendiente no es cero confirmado: solo dice lo que falta declarar en el período. */
export function tablaHisExt(generado: number, reincorporado: number, leidos: boolean): Tabla {
  const falta = Math.round((generado - reincorporado) * 10) / 10;
  return {
    id: 'his-ext', titulo: 'HIS-EXT generado y reincorporado', nota: 'Solo lo anotado en el período. No incluye lo que ya había al empezar, así que no es el saldo del depósito.', columnas: [{ t: 'Movimiento' }, { t: 'Kilos', der: true }, { t: 'Qué significa' }], vacio: leidos ? 'Sin HIS-EXT anotado en el período.' : 'No se pudieron leer los registros.', enlace: { t: 'Abrir balance', href: '/produccion/balance' },
    filas: !leidos || (!generado && !reincorporado) ? [] : [[{ t: 'Generado en soya para leche' }, kgExacto(generado), { t: 'Grano partido y rechazo que van a la extrusora' }], [{ t: 'Reincorporado a la harina' }, kgExacto(reincorporado), { t: 'Entró a la mezcla' }],
      falta >= 0 ? [{ t: 'Pendiente de declarar' }, { ...kgExacto(falta), tono: falta > 0 ? 'atencion' as const : undefined }, { t: falta > 0 ? 'Falta decir si se usó o si queda en depósito' : 'Todo lo generado se reincorporó, según los registros' }] : [{ t: 'Usado de más sobre lo generado' }, { ...kgExacto(-falta), tono: 'atencion' }, { t: 'Venía de antes o falta anotar lo generado' }]],
  };
}
