/**
 * Panel gerencial · Reparto del producto terminado (01.03-C). Una sola cuenta para el Resumen, Terminados y Compromisos: qué porción de cada lote le toca a cada entrega.
 * Es una lectura: no crea reservas ni cambia el reparto del módulo de existencias. Se diferencia de él en una cosa: un pedido que no dice clase o presentación no le quita producto a uno que sí la dice.
 * Orden: cada kilo se usa una vez; primero las entregas definidas, por fecha, prioridad y documento; después, sobre lo que queda, lo que podrían tomar las que no están definidas.
 */
import type { Compromiso, Existencia } from '../existencias.ts';

const k = (v: unknown) => Math.max(0, Number(v) || 0), T = 0.0005;
/** Los decimales de la base son exactos; los de la máquina no. */
const limpio = (x: number) => Math.round(x * 1e6) / 1e6 || 0;
const total = (xs: { kg: number }[]) => limpio(xs.reduce((s, x) => s + x.kg, 0));

/** Qué le falta definir a un pedido para saber si un saco sirve. Un producto que se vende por clases no se da por compatible con cualquiera. */
export function porValidar(c: Pick<Compromiso, 'producto_id' | 'presentacion'>, bases: Map<string, string>): string[] {
  return [...(!c.producto_id ? ['el producto'] : [...bases].some(([id, base]) => base === c.producto_id && id !== c.producto_id) ? ['la clase'] : []), ...(!c.presentacion ? ['la presentación'] : [])];
}

export interface Porcion { lote: string; kg: number }
/** Una parte de un pedido con su propia fecha. Sin cronograma, el pedido entero es una sola entrega. */
export interface Tramo { fecha: string | null; kg: number; /** Número de la entrega en el cronograma. */ numero?: number; /** Carga planificada. */ carga?: string | null }
export interface Parcial extends Tramo {
  /** Reserva formal con producto que la respalda. */ reserva: number; /** Reserva sobre un lote que hoy no se puede entregar. */ riesgo: number;
  /** En su presentación, liberado y sin otra entrega antes. */ listo: Porcion[]; /** Liberado a granel, por envasar. */ granel: Porcion[]; /** Existe y espera un dictamen. */ espera: Porcion[]; /** No está en planta. */ producir: number;
}
/** Un pedido con sus entregas. En uno sin definir, todo lo que no es reserva es una posibilidad, no una asignación. */
export interface Repartido { clave: string; c: Compromiso; definido: boolean; tramos: Parcial[] }
export interface Sobrante { lote: string; producto_id: string; presentacion: string; /** Liberado, después de lo definido. */ libre: number; /** Lo más que podrían tomar los pedidos sin definir. */ posible: number; /** Espera dictamen y nadie definido cuenta con él. */ espera: number }
export interface Reparto { pedidos: Repartido[]; sobra: Sobrante[] }

export const claveDe = (c: Pick<Compromiso, 'tipo' | 'id' | 'linea_id'>) => `${c.tipo}|${c.id}|${c.linea_id ?? ''}`;
const PRIORIDAD: Record<string, number> = { urgente: 0, alta: 1 };
/** Lo que Calidad ya descartó no se cuenta como producto que espera un dictamen. */
const descartado = (e: Existencia) => e.impedimento === 'Rechazado' || e.impedimento === 'Vencido';
const GRANEL = 'granel';

/** `riesgo` es cuánto de la reserva de cada pedido está sobre un lote detenido; `cuotas`, sus entregas pendientes con fecha. */
export function repartir(ex: Existencia[], cs: Compromiso[], bases: Map<string, string>, x: { riesgo?: Map<string, number>; cuotas?: Map<string, Tramo[]> } = {}): Reparto {
  const base = (id: string) => bases.get(id) ?? id, orden = [...ex].sort((a, b) => (a.vence ?? '9').localeCompare(b.vence ?? '9') || a.lote_id.localeCompare(b.lote_id));
  const libre = new Map(orden.map((e) => [e.lote_id, k(e.disponible_kg)])), espera = new Map(orden.map((e) => [e.lote_id, descartado(e) ? 0 : Math.max(0, k(e.retenido_kg) - k(e.sin_respaldo_kg))]));
  // Un pedido por clase solo toma de su clase. Uno que pide el producto base podría tomar de cualquiera, y por eso no está definido si hay clases.
  const sirve = (c: Compromiso, e: Existencia) => !!c.producto_id && (e.producto_id === c.producto_id || base(e.producto_id) === c.producto_id), igual = (c: Compromiso, e: Existencia) => sirve(c, e) && (!c.presentacion ? e.presentacion !== GRANEL : e.presentacion === c.presentacion), aEnvasar = (c: Compromiso, e: Existencia) => sirve(c, e) && c.presentacion !== GRANEL && e.presentacion === GRANEL;
  const tomar = (de: Map<string, number>, hasta: number, cual: (e: Existencia) => boolean): Porcion[] => {
    const xs: Porcion[] = []; let falta = hasta;
    for (const e of orden) { if (falta <= T) break; if (!cual(e)) continue; const hay = de.get(e.lote_id)!, usa = limpio(Math.min(falta, hay)); if (usa > 0) { de.set(e.lote_id, limpio(hay - usa)); falta = limpio(falta - usa); xs.push({ lote: e.lote_id, kg: usa }); } }
    return xs;
  };
  const pedidos = cs.filter((c) => k(c.reservado_kg) + k(c.por_reservar_kg) > T).map((c): Repartido => {
    const clave = claveDe(c), pide = limpio(k(c.reservado_kg) + k(c.por_reservar_kg)), cuotas = x.cuotas?.get(clave), malo = Math.min(k(c.reservado_kg), x.riesgo?.get(clave) ?? 0), ts: Tramo[] = [];
    // Las cuotas cubren lo pendiente en orden. Lo que pasa de ellas no tiene fecha: queda por calendarizar.
    if (cuotas?.length) { let queda = pide; for (const q of cuotas) { const kg = limpio(Math.min(queda, q.kg)); if (kg > T) ts.push({ ...q, kg }); queda = limpio(queda - kg); } if (queda > T) ts.push({ fecha: null, kg: queda }); } else ts.push({ fecha: c.fecha, kg: pide });
    let buena = limpio(k(c.reservado_kg) - malo), mala = malo;
    return { clave, c, definido: !porValidar(c, bases).length, tramos: ts.map((t): Parcial => { const reserva = limpio(Math.min(t.kg, buena)); buena = limpio(buena - reserva); const riesgo = limpio(Math.min(t.kg - reserva, mala)); mala = limpio(mala - riesgo); return { ...t, reserva, riesgo, listo: [], granel: [], espera: [], producir: limpio(t.kg - reserva - riesgo) }; }) };
  });
  const cola = pedidos.flatMap((p) => p.tramos.map((t) => ({ p, t }))).sort((a, b) => Number(b.p.definido) - Number(a.p.definido) || (a.t.fecha ?? '9').localeCompare(b.t.fecha ?? '9') || (PRIORIDAD[a.p.c.prioridad] ?? 2) - (PRIORIDAD[b.p.c.prioridad] ?? 2) || a.p.c.venta.localeCompare(b.p.c.venta) || a.p.clave.localeCompare(b.p.clave));
  const preparado = ({ p, t }: (typeof cola)[number]) => { t.listo = tomar(libre, t.producir, (e) => igual(p.c, e)); t.producir = limpio(t.producir - total(t.listo)); }, aGranel = ({ p, t }: (typeof cola)[number]) => { t.granel = tomar(libre, t.producir, (e) => aEnvasar(p.c, e)); t.producir = limpio(t.producir - total(t.granel)); };
  for (const y of cola) if (y.p.definido) { preparado(y); aGranel(y); }
  // Lo que espera a Calidad se reparte después de lo liberado, en el mismo orden.
  const pendiente = (y: (typeof cola)[number]) => { y.t.espera = tomar(espera, y.t.producir, (e) => igual(y.p.c, e) || aEnvasar(y.p.c, e)); y.t.producir = limpio(y.t.producir - total(y.t.espera)); };
  for (const y of cola) if (y.p.definido) pendiente(y);
  const previo = new Map(libre), resto = new Map(espera);
  const sueltos = cola.filter((y) => !y.p.definido), por = new Map(orden.map((e) => [e.lote_id, e]));
  for (const y of sueltos) preparado(y);
  // Lo más que se puede absorber entre todos: si a uno le faltó y otro usa un lote que le servía, se corre. Sin esto el mínimo libre saldría de más.
  for (const y of sueltos) for (;;) {
    if (y.t.producir <= T) break;
    const camino = buscar(y); if (!camino) break;
    const kg = limpio(Math.min(y.t.producir, libre.get(camino.at(-1)!.a)!, ...camino.slice(1).map((s) => s.de!.kg)));
    for (const s of camino) { const suya = s.y.t.listo.find((q) => q.lote === s.a); if (suya) suya.kg = limpio(suya.kg + kg); else s.y.t.listo.push({ lote: s.a, kg }); if (s.de) s.de.kg = limpio(s.de.kg - kg); }
    const fin = camino.at(-1)!.a; libre.set(fin, limpio(libre.get(fin)! - kg)); y.t.producir = limpio(y.t.producir - kg); for (const q of sueltos) q.t.listo = q.t.listo.filter((s) => s.kg > 0);
  }
  for (const y of sueltos) aGranel(y);
  for (const y of sueltos) pendiente(y);
  return { pedidos, sobra: orden.map((e) => ({ lote: e.lote_id, producto_id: e.producto_id, presentacion: e.presentacion, libre: previo.get(e.lote_id)!, posible: limpio(previo.get(e.lote_id)! - libre.get(e.lote_id)!), espera: resto.get(e.lote_id)! })) };

  /** Un lote con saldo al que se llega corriendo a otros pedidos sin definir. `de` es la porción que se suelta. */
  function buscar(desde: (typeof cola)[number]): { y: (typeof cola)[number]; a: string; de: Porcion | null }[] | null {
    const vistos = new Set<string>(), fila: { y: (typeof cola)[number]; a: string; de: Porcion | null; antes: number }[] = [];
    const abrir = (y: (typeof cola)[number], de: Porcion | null, antes: number) => { for (const e of orden) if (!vistos.has(e.lote_id) && e.presentacion !== GRANEL && igual(y.p.c, por.get(e.lote_id)!)) { vistos.add(e.lote_id); fila.push({ y, a: e.lote_id, de, antes }); } };
    abrir(desde, null, -1);
    for (let i = 0; i < fila.length; i++) {
      const s = fila[i]!;
      if (libre.get(s.a)! > T) { const camino: typeof fila = []; for (let j = i; j >= 0; j = fila[j]!.antes) camino.unshift(fila[j]!); return camino; }
      for (const y of sueltos) { const suya = y.t.listo.find((q) => q.lote === s.a && q.kg > T); if (suya) abrir(y, suya, i); }
    }
    return null;
  }
}
export const kgDe = total;

/** Lo que falta de cada entrega del cronograma: lo ya cargado cubre las primeras. */
export function cuotasPendientes(cuotas: { numero: number; kg: number; carga: string | null; entrega: string }[], cargado: number): Required<Tramo>[] {
  let queda = cargado;
  return cuotas.flatMap((q) => { const usa = Math.min(queda, q.kg), kg = limpio(q.kg - usa); queda = limpio(queda - usa); return kg > T ? [{ numero: q.numero, kg, carga: q.carga, fecha: q.entrega }] : []; }).sort((a, b) => a.fecha.localeCompare(b.fecha) || a.numero - b.numero);
}
/**
 * El módulo de existencias pone una sola fecha por pedido: la primera carga pendiente o, si no hay ninguna planificada, el fin del plazo.
 * Con la primera, el contrato entero parecería vencer ese día, así que se reparte por el cronograma. Con el fin del plazo se deja, y las entregas que el cronograma pide antes se avisan aparte.
 */
export const usaCronograma = (fecha: string, final: string, pendientes: Tramo[]) => fecha !== final && pendientes.length > 0;
