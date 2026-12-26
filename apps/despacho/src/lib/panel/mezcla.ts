/**
 * Panel gerencial · de qué se hizo la harina (01.02). Las dos extrusoras reciben la misma mezcla, así que se cuenta una sola vez. Un ingrediente se nombra por el
 * lote del que salió cada registro: ese es el producto que había ese día, aunque el silo hoy guarde otra cosa o no tenga producto asignado. Lo que no tiene lote ni silo con
 * producto queda «sin identificar» y nunca se reparte en proporción.
 */
import { formaConsumo, type EventoBalance } from './balance.ts';
import { certezaDe, CERTEZA, cifra, kgExacto, suma, type CeldaTabla, type Tabla } from './modelo.ts';

export interface SiloMaterial { codigo: string; producto_id: string | null; producto: string | null }
/** Fórmula aprobada y vigente de la línea. */
export interface Formula { codigo: string; version: number; desde: string; tolerancia: number; pct: Map<string, number> }
/** De qué lote salió un consumo, según su movimiento. Un registro puede tomar de más de un lote. */
export interface Salida { producto_id: string; producto: string; lote: string; kg: number }
export interface Ingrediente { clave: string; nombre: string; producto_id: string | null; clase: string; silos: string[]; kg: number; pct: number; estimado: number; sinLote: number; registros: number; metodo: string; /** Lotes de los que salió. */ lotes: string[]; /** Kilos cuyo nombre sale de lo que el silo tiene asignado hoy, sin un lote que lo pruebe. */ porSilo: number }

const CLASE: Record<string, string> = { materia_prima: 'Soya', aditivo: 'Adición manual', subproducto: 'HIS-EXT que vuelve' };
const CERTEZAS = { pesado: 'medido', turno: 'declarado', receta: 'estimado', aproximado: 'estimado', repartido: 'estimado' } as const;
/** `salidas`: por registro, los lotes de los que salió. Si no suman lo que dice el registro no se usan: el nombre quedaría en duda. */
export function ingredientes(eventos: EventoBalance[], turnos: Set<string>, silos: Map<string, SiloMaterial>, salidas: Map<string, Salida[]> = new Map()): Ingrediente[] {
  type Parte = { e: EventoBalance; kg: number; producto_id: string | null; producto: string | null; lote: string | null; porSilo: boolean };
  const partes = eventos.filter((e) => e.tipo === 'consumo' && turnos.has(e.turno_id)).flatMap((e): Parte[] => {
    const kg = Number(e.kg) || 0, ls = (e.id && salidas.get(e.id)) || [], s = e.silo_id ? silos.get(e.silo_id) : undefined;
    if (ls.length && Math.abs(suma(ls.map((x) => x.kg)) - kg) < 0.5) return ls.map((x) => ({ e, kg: x.kg, producto_id: x.producto_id, producto: x.producto, lote: x.lote, porSilo: false }));
    return [{ e, kg, producto_id: s?.producto_id ?? null, producto: s?.producto ?? null, lote: null, porSilo: !!s?.producto_id }];
  });
  const total = suma(partes.map((x) => x.kg)), g = new Map<string, Parte[]>();
  for (const x of partes) { const k = x.e.clase === 'aditivo' ? `aditivo|${x.producto_id ?? x.e.silo_id ?? ''}` : x.e.clase ?? 'otro'; g.set(k, [...(g.get(k) ?? []), x]); }
  return [...g].map(([clave, xs]): Ingrediente => {
    const clase = xs[0]!.e.clase ?? 'otro', aditivo = clase === 'aditivo', kg = suma(xs.map((x) => x.kg)), codigos = [...new Set(xs.map((x) => (x.e.silo_id && silos.get(x.e.silo_id)?.codigo) || 'sin silo anotado'))].sort(), registros = new Set(xs.map((x) => x.e));
    const metodo = certezaDe(xs.map((x) => ({ certeza: CERTEZAS[formaConsumo(x.e)], valor: x.kg, como: '' })));
    return { clave, clase, nombre: aditivo ? xs[0]!.producto ?? `Sin identificar, silo ${codigos[0]}` : CLASE[clase] ?? 'Otro consumo', producto_id: aditivo ? xs[0]!.producto_id : null, silos: codigos, kg, pct: total ? (kg / total) * 100 : 0, estimado: suma(xs.filter((x) => CERTEZAS[formaConsumo(x.e)] === 'estimado').map((x) => x.kg)),
      sinLote: [...registros].filter((e) => !e.lote_id && !xs.some((x) => x.e === e && x.lote)).length, registros: registros.size, metodo: CERTEZA[metodo], lotes: [...new Set(xs.flatMap((x) => (x.lote ? [x.lote] : [])))].sort(), porSilo: aditivo ? suma(xs.filter((x) => x.porSilo).map((x) => x.kg)) : 0 };
  }).sort((a, b) => (a.clase === 'aditivo' ? 1 : 0) - (b.clase === 'aditivo' ? 1 : 0) || b.kg - a.kg);
}

/** `formula` undefined: no se pudo leer; null: no hay ninguna aprobada. */
export function tablaMezcla(xs: Ingrediente[], formula: Formula | null | undefined): Tabla {
  const sin = xs.filter((x) => x.clase === 'aditivo' && !x.producto_id), dudosos = suma(xs.map((x) => x.porSilo)), desvio = (x: Ingrediente): CeldaTabla => {
    const meta = x.producto_id ? formula?.pct.get(x.producto_id) : undefined;
    if (!formula || meta === undefined) return { t: 'Sin base', v: null };
    const d = Math.round((x.pct - meta) * 10) / 10; return { t: `${d > 0 ? '+' : ''}${d.toLocaleString('es-BO')} puntos`, v: d, tono: Math.abs(d) > formula.tolerancia ? 'atencion' : 'bien' };
  };
  return {
    id: 'mezcla', titulo: 'Mezcla común de las dos extrusoras', columnas: [{ t: 'Ingrediente' }, { t: 'De dónde salió' }, { t: 'Kilos', der: true }, { t: 'Parte de la mezcla', der: true }, { t: 'Cómo se obtuvo' }, { t: 'Con lote anotado', der: true }, { t: 'Contra la fórmula', der: true }],
    nota: `${formula ? `Fórmula ${formula.codigo}, versión ${formula.version}.` : formula === null ? 'No hay una fórmula aprobada y vigente en el ERP: no se puede medir la desviación.' : 'No se pudo leer la fórmula.'} ${sin.length ? `${cifra(suma(sin.map((x) => x.kg)), 'kg')} de adiciones no se pueden nombrar: no tienen lote y su silo no tiene producto asignado. ` : ''}El nombre de cada adición es el del lote que se descontó ese día, no el que el silo tenga ahora. ${dudosos ? `${cifra(dudosos, 'kg')} no tienen lote: su nombre es el del producto que el silo tiene asignado hoy y falta comprobarlo. ` : ''}Es una sola mezcla: no se reparte por máquina.`,
    filas: xs.map((x) => [{ t: x.nombre, tono: x.clase === 'aditivo' && !x.producto_id ? 'atencion' as const : undefined }, { t: x.silos.join(', ') }, kgExacto(x.kg), { t: cifra(x.pct, '%'), v: Math.round(x.pct * 10) / 10 }, { t: x.metodo }, { t: x.lotes.length ? `${x.registros - x.sinLote} de ${x.registros}: ${x.lotes.length > 3 ? `${x.lotes.slice(0, 3).join(', ')} y ${x.lotes.length - 3} más` : x.lotes.join(', ')}` : `${x.registros - x.sinLote} de ${x.registros}`, v: null, tono: x.porSilo ? 'atencion' as const : undefined }, desvio(x)]), vacio: 'Ningún turno del período anotó consumos.', enlace: { t: 'Abrir mezcla', href: '/produccion/mezcla' },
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
