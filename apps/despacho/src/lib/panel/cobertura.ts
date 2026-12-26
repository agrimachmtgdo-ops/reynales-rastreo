/**
 * Panel gerencial · con qué se cubre cada pedido. Junta los compromisos (F05), que ya reparten cada lote una sola vez por orden de fecha,
 * con el plan de producción aprobado. Son cuatro situaciones distintas: disponible inmediatamente (liberado y en su presentación), requiere envasado
 * (liberado a granel), pendiente de Calidad y producción futura.
 * F05 deja dos casos sin resolver y aquí se leen juntos, sin tocar pedidos ni reservas: un pedido sin presentación toma lo que haya, sacos o granel, y uno en
 * big bags no mira la harina de los silos. En los dos se elige la lectura prudente: solo es inmediato lo que con seguridad está envasado.
 * Lo que sale del plan es una proyección: vale si el plan se cumple y Calidad libera a tiempo.
 */
import { fechaBo } from '../fechas.ts';
import type { Compromiso } from '../existencias.ts';
import type { PlanAprobado } from '../planAprobado.ts';
import { sumarDias } from '../planProduccion.ts';
import { PRESENTACIONES } from '../lotes.ts';
import { cifra, kgCelda, suma, type CeldaTabla, type Tabla } from './modelo.ts';

export interface PlanPanel { aprobado: Pick<PlanAprobado, 'version' | 'congelado_hasta' | 'dias'> | null; diasLiberacion: Map<string, number>; producidoHoy: Map<string, number>; /** Día de planta de lo producido hoy: hasta las 03:00 sigue siendo el de ayer. */ dia?: string; bases: Map<string, string>; /** Demanda por fecha, tal como la lee el plan. */ demanda: { base: string; producto: string; fecha: string; kg: number }[];
  /** Último día del horizonte: ahí se junta lo que vence después y lo que no tiene plazo. */ ultimo?: string | null; /** Productos con pedidos que nadie marcó para planificar. */ sinPlanificar?: { nombre: string; kg: number }[];
  /** Plazos de cada pedido y sus entregas parciales. */ plazos?: Map<string, PlazoPedido> }
export interface PlazoPedido { contratoKg: number; final: string; envios: { fecha: string; kg: number }[]; /** Quien lleva la venta. */ encargado?: string | null }
export interface Entregas { cargado: number; /** Lo que ya debía estar cargado y no lo está. */ atrasado: number; /** Primera entrega parcial sin cubrir. */ proxima: string | null; final: string }
/**
 * Entregas parciales contra lo cargado, acumuladas: los camiones cubren las entregas en orden de fecha. La fecha de carga del primer camión
 * pendiente no es el plazo de todo el saldo: el contrato vence en su propia fecha.
 */
export function entregas(z: PlazoPedido, pendienteKg: number, hoy: string): Entregas {
  const cargado = Math.max(0, z.contratoKg - pendienteKg), en = [...z.envios].sort((a, b) => a.fecha.localeCompare(b.fecha));
  let acum = 0, proxima: string | null = null, debia = z.final < hoy ? z.contratoKg : 0;
  for (const e of en) { acum += e.kg; if (e.fecha < hoy) debia = Math.max(debia, acum); if (!proxima && acum > cargado + 0.5) proxima = e.fecha; }
  return { cargado, atrasado: Math.min(pendienteKg, Math.max(0, debia - cargado)), proxima, final: z.final };
}
export type Nivel = 'alto' | 'medio' | 'bajo';
export const NIVEL: Record<Nivel, string> = { alto: 'Alto', medio: 'Medio', bajo: 'Bajo' };
export interface Cubierto {
  c: Compromiso; pide: number;
  /** Reservado sobre un lote que Calidad detuvo después: no está listo. */ sinRespaldo: number;
  /** Nadie dijo en qué presentación va: lo asignado es provisional. */ sinPresentacion: boolean;
  /** En sacos, reservado o asignado. */ sacos: number; /** Liberado a granel: falta envasar. */ envasar: number; /** Producido, sin decisión de Calidad. */ liberar: number;
  /** Por producir que el plan aprobado llega a cubrir. */ plan: number; /** Primer día en que lo planificado para este pedido está completo y liberado. */ planListo: string | null;
  /** Por producir que ningún día aprobado cubre. */ sinPlan: number;
  /** false: el plan no se pudo leer. */ planLeido?: boolean;
  entregas?: Entregas;
  nivel: Nivel; motivo: string;
}
const k = (v: unknown) => Math.max(0, Number(v) || 0);

export const sinPresentacion = (c: Pick<Compromiso, 'presentacion' | 'reservado_kg' | 'por_reservar_kg'>) => !c.presentacion && k(c.por_reservar_kg) > 0;
export const esBigBag = (c: Pick<Compromiso, 'presentacion'>) => !!c.presentacion?.startsWith('big_bag');
/** Por envasar según F05: lo pedido menos lo asignado en su presentación, lo que espera a Calidad y lo que falta producir. */
const envasarF05 = (c: Compromiso) => Math.max(0, k(c.por_reservar_kg) - k(c.disponible_kg) - k(c.por_liberar_kg) - k(c.por_producir_kg));
/** Granel que F05 no le asignó a nadie, por producto base: primero lo toman las ventas a granel y en sacos, después los pedidos sin presentación. */
function granelSuelto(cs: Compromiso[], ex: Map<string, Existe> | undefined, base: (c: Compromiso) => string) {
  const m = new Map([...(ex ?? [])].map(([b, x]) => [b, { listo: x.granelListo ?? 0, espera: x.granelEspera ?? 0 }]));
  for (const c of cs) { const x = m.get(base(c)); if (!x) continue; if (c.presentacion) x.listo -= c.presentacion === 'granel' ? k(c.disponible_kg) : envasarF05(c); x.espera -= k(c.por_liberar_kg); }
  for (const x of m.values()) { x.listo = Math.max(0, x.listo); x.espera = Math.max(0, x.espera); }
  return m;
}

/** Kilos aprobados de cada producto desde hoy, con el día en que quedan liberados. Lo ya producido hoy está en existencias: se resta. */
export function planLiberado(plan: PlanPanel, hoy: string): Map<string, { listo: string; kg: number }[]> {
  const m = new Map<string, Map<string, number>>();
  for (const d of plan.aprobado?.dias ?? []) {
    if (!d.producto_id || d.fecha < hoy || !(Number(d.kg) > 0)) continue;
    const base = plan.bases.get(d.producto_id) ?? d.producto_id, x = m.get(base) ?? new Map<string, number>();
    m.set(base, x.set(d.fecha, (x.get(d.fecha) ?? 0) + Number(d.kg)));
  }
  // Lo producido hoy solo se resta de hoy: haber hecho de más no le quita kilos al plan de mañana.
  return new Map([...m].map(([base, dias]) => [base, [...dias].sort(([a], [b]) => a.localeCompare(b)).map(([fecha, kg]) => ({ listo: sumarDias(fecha, plan.diasLiberacion.get(base) ?? 0), kg: Math.max(0, kg - (fecha === (plan.dia ?? hoy) ? plan.producidoHoy.get(base) ?? 0 : 0)) }))]));
}

const PRIORIDAD: Record<string, number> = { urgente: 0, alta: 1 };
export function coberturaPedidos(cs: Compromiso[], plan: PlanPanel, hoy: string, sinRespaldo: Map<string, number> = new Map(), planLeido = true, existencias?: Map<string, Existe>): Cubierto[] {
  const baseDe = (c: Compromiso) => (c.producto_id ? plan.bases.get(c.producto_id) ?? c.producto_id : ''), libre = planLiberado(plan, hoy), detenido = new Map(sinRespaldo), granel = granelSuelto(cs, existencias, baseDe);
  return cs.filter((c) => k(c.reservado_kg) + k(c.por_reservar_kg) > 0).sort((a, b) => a.fecha.localeCompare(b.fecha) || (PRIORIDAD[a.prioridad] ?? 2) - (PRIORIDAD[b.prioridad] ?? 2)).map((c): Cubierto => {
    const pide = k(c.reservado_kg) + k(c.por_reservar_kg), malas = Math.min(k(c.reservado_kg), detenido.get(c.id) ?? 0), asignado = Math.min(pide, k(c.reservado_kg) - malas + k(c.disponible_kg)), base = baseDe(c), suelto = granel.get(base), tomar = (cual: 'listo' | 'espera', kg: number) => { const usa = Math.min(kg, suelto?.[cual] ?? 0); if (suelto) suelto[cual] -= usa; return usa; };
    // Sin presentación, F05 puede haber asignado granel: esa parte no está lista. En big bags, F05 no cuenta el granel que sí hay.
    const dudoso = sinPresentacion(c) ? tomar('listo', k(c.disponible_kg)) : 0, sacos = asignado - dudoso, big = esBigBag(c), deSilo = big ? tomar('listo', k(c.por_producir_kg)) : 0, enEspera = big ? tomar('espera', k(c.por_producir_kg) - deSilo) : 0;
    const liberar = k(c.por_liberar_kg) + malas + enEspera, producir = k(c.por_producir_kg) - deSilo - enEspera, envasar = Math.max(0, pide - sacos - liberar - producir);
    detenido.set(c.id, (detenido.get(c.id) ?? 0) - malas);
    let falta = producir, planListo: string | null = null;
    for (const d of libre.get(base) ?? []) { if (falta <= 0) break; const usa = Math.min(falta, d.kg); if (usa > 0) { d.kg -= usa; falta -= usa; planListo = d.listo; } }
    const z = c.tipo === 'pedido' ? plan.plazos?.get(c.id) : undefined;
    const cub = { c, pide, sinPresentacion: sinPresentacion(c), sinRespaldo: malas, sacos, envasar, liberar, plan: producir - falta, planListo, sinPlan: falta, planLeido, entregas: z && entregas(z, pide, hoy) };
    return { ...cub, ...riesgo(cub, hoy) };
  });
}
/** Regla fija: primero lo que ya venció, después lo que nadie planificó y al final lo que llega tarde aun cumpliendo el plan. */
function riesgo(x: Omit<Cubierto, 'nivel' | 'motivo'>, hoy: string): { nivel: Nivel; motivo: string } {
  const e = x.entregas, f = e ? e.proxima ?? e.final : x.c.fecha, pronto = f <= sumarDias(hoy, 7);
  if (e && e.atrasado > 0 && !e.proxima) return { nivel: 'alto', motivo: 'Venció sin ningún envío programado. Confirme si ya se entregó por otra vía, como una venta local' };
  if (e && e.atrasado > 0) return { nivel: 'alto', motivo: `${cifra(e.atrasado, 'kg')} atrasados de ${cifra(x.pide, 'kg')}. El pedido termina el ${fechaBo(e.final)}` };
  if (!e && f < hoy) return { nivel: 'alto', motivo: x.sacos >= x.pide ? 'Venció con el producto listo en sacos' : `Venció y faltan ${cifra(x.pide - x.sacos, 'kg')} en sacos` };
  if (x.sinRespaldo > 0) return { nivel: 'alto', motivo: `${cifra(x.sinRespaldo, 'kg')} reservados están detenidos por Calidad` };
  if (x.sinPlan > 0 && x.planLeido === false) return { nivel: 'alto', motivo: `${cifra(x.sinPlan, 'kg')} por producir y no se pudo leer el plan` };
  if (x.sinPlan > 0) return { nivel: 'alto', motivo: `${cifra(x.sinPlan, 'kg')} no están en el plan aprobado` };
  if (x.planListo && x.planListo >= f) return { nivel: 'alto', motivo: `Cumpliendo el plan, estaría liberado recién el ${fechaBo(x.planListo)}` };
  if (x.envasar + x.liberar > 0 && f <= sumarDias(hoy, 2)) return { nivel: 'alto', motivo: `Entrega inmediata y faltan ${cifra(x.envasar + x.liberar, 'kg')} por liberar o envasar` };
  if (x.plan > 0) return { nivel: 'medio', motivo: 'Depende de cumplir el plan aprobado' };
  if (x.envasar + x.liberar > 0) return { nivel: pronto ? 'medio' : 'bajo', motivo: x.liberar > 0 ? 'Espera a Calidad' : 'Falta envasar' };
  return { nivel: 'bajo', motivo: 'Producto listo en sacos' };
}
export interface TotalCobertura { pide: number; sacos: number; envasar: number; liberar: number; plan: number; sinPlan: number; alto: number; pedidos: number; /** Pedidos sin presentación definida. */ sinPresentacion: number }
export const totalCobertura = (xs: Cubierto[]): TotalCobertura => ({ pide: suma(xs.map((x) => x.pide)), sacos: suma(xs.map((x) => x.sacos)), envasar: suma(xs.map((x) => x.envasar)), liberar: suma(xs.map((x) => x.liberar)), plan: suma(xs.map((x) => x.plan)), sinPlan: suma(xs.map((x) => x.sinPlan)), alto: xs.filter((x) => x.nivel === 'alto').length, pedidos: xs.length, sinPresentacion: xs.filter((x) => x.sinPresentacion).length });

const presentacion = (p: string | null) => (p ? PRESENTACIONES.find((x) => x.id === p)?.nombre ?? p : 'sin presentación definida');
const TONO = { alto: 'alerta', medio: 'atencion', bajo: 'bien' } as const;
/** Con el conteo a ciegas solo se muestra lo que se pidió: cualquier otra columna revela saldos. */
export function tablaPedidos(xs: Cubierto[], oculto: boolean): Tabla {
  const big = !oculto && xs.some((x) => esBigBag(x.c)), sinPres = xs.filter((x) => x.sinPresentacion).length;
  return {
    id: 'compromisos', titulo: 'Pedidos por cargar: con qué se cubren', nota: oculto ? 'La parte de existencias está oculta mientras dure el conteo.' : 'Cada lote está asignado una sola vez, por orden de fecha. La producción futura es una proyección: vale si el plan aprobado se cumple.' + (big ? ' En los pedidos en big bags, la harina de silo sin pedido figura como «requiere envasado»: Compromisos (F05) la muestra por producir.' : '') + (sinPres ? ` ${sinPres === 1 ? 'Un pedido no tiene' : `${sinPres} pedidos no tienen`} presentación definida: lo que figura disponible para ${sinPres === 1 ? 'él' : 'ellos'} es provisional.` : ''),
    columnas: [{ t: 'Pedido' }, { t: 'Cliente' }, { t: 'Producto y presentación' }, { t: 'Próxima entrega' }, { t: 'Por cargar', der: true }, ...(oculto ? [] : [{ t: 'Disponible inmediatamente', der: true }, { t: 'Requiere envasado', der: true }, { t: 'Pendiente de Calidad', der: true }, { t: 'Producción futura, en el plan', der: true }, { t: 'Producción futura, sin plan', der: true }, { t: 'Riesgo' }])],
    filas: xs.map((x): CeldaTabla[] => [
      { t: x.c.venta, enlace: x.c.tipo === 'pedido' ? `/pedidos/${x.c.id}` : undefined }, { t: x.c.cliente ?? 'Sin cliente' }, { t: `${x.c.producto}, ${presentacion(x.c.presentacion).toLowerCase()}`, tono: x.sinPresentacion ? 'atencion' as const : undefined }, { t: fechaBo(x.entregas?.proxima ?? x.entregas?.final ?? x.c.fecha) }, kgCelda(x.pide),
      ...(oculto ? [] : [{ ...kgCelda(x.sacos), t: `${kgCelda(x.sacos).t}${x.sinPresentacion && x.sacos > 0 ? ', provisional' : ''}` }, kgCelda(x.envasar), kgCelda(x.liberar), ...(x.planLeido === false && x.sinPlan > 0 ? [kgCelda(null, 'lectura'), kgCelda(null, 'lectura')] : [kgCelda(x.plan), { ...kgCelda(x.sinPlan), tono: x.sinPlan > 0 ? 'alerta' as const : undefined }]), { t: `${NIVEL[x.nivel]}. ${x.motivo}`, tono: TONO[x.nivel] }]),
    ]), vacio: 'No hay ventas con producto por cargar.', enlace: { t: 'Abrir compromisos', href: '/existencias/compromisos' },
  };
}

/** Contrato, entregas parciales y saldo: tres plazos que no se deben confundir. No revela existencias. */
export function tablaPlazos(xs: Cubierto[], plazos: Map<string, PlazoPedido>): Tabla {
  return {
    id: 'plazos', titulo: 'Plazos de cada pedido', nota: 'El plazo final es el del pedido completo. La próxima entrega es la primera parcial que falta cubrir. Atrasado es solo lo que ya debía estar cargado, no todo el saldo.',
    columnas: [{ t: 'Pedido' }, { t: 'Cliente' }, { t: 'Contratado', der: true }, { t: 'Cargado', der: true }, { t: 'Pendiente', der: true }, { t: 'Atrasado', der: true }, { t: 'Próxima entrega' }, { t: 'Plazo final' }],
    filas: xs.flatMap((x): CeldaTabla[][] => { const z = plazos.get(x.c.id), e = x.entregas; return z && e ? [[{ t: x.c.venta, enlace: `/pedidos/${x.c.id}` }, { t: x.c.cliente ?? 'Sin cliente' }, kgCelda(z.contratoKg), kgCelda(e.cargado), kgCelda(x.pide), { ...kgCelda(e.atrasado), tono: e.atrasado > 0 ? 'alerta' as const : undefined }, { t: e.proxima ? fechaBo(e.proxima) : 'Sin envío programado', tono: e.proxima ? undefined : 'atencion' as const }, { t: fechaBo(e.final) }]] : []; }),
    vacio: 'No hay pedidos con producto por cargar.', enlace: { t: 'Abrir pedidos', href: '/pedidos' },
  };
}

/** Existencia de un producto separada por lo que le falta para cargarse. */
export interface Existe { sacos: number; granel: number; espera: number; /** Granel liberado y sin reserva. */ granelListo?: number; /** Granel que espera a Calidad. */ granelEspera?: number }
/** Faltante en cada escenario: cada uno supone cumplido lo del anterior. */
export interface Corte { fecha: string; base: string; producto: string; pide: number; existencias: number; plan: number; hoySacos: number; siEnvasa: number; siLibera: number; falta: number; /** Primer día en que existencias y plan alcanzan para lo pedido; null si no alcanzan. */ cubre: string | null }
/** Lo que se pide acumulado hasta cada fecha contra lo que habrá: existencias (sacos, granel y por liberar) y plan aprobado ya liberado ese día. */
export function faltantePorFecha(plan: PlanPanel, existencias: Map<string, Existe>, hoy: string): Corte[] {
  const libre = planLiberado(plan, hoy), bases = [...new Set(plan.demanda.map((d) => d.base))];
  return bases.flatMap((base) => {
    const ds = plan.demanda.filter((d) => d.base === base), fechas = [...new Set(ds.map((d) => (d.fecha < hoy ? hoy : d.fecha)))].sort();
    return fechas.map((fecha) => {
      const pide = suma(ds.filter((d) => d.fecha <= fecha).map((d) => d.kg)), x = existencias.get(base) ?? { sacos: 0, granel: 0, espera: 0 }, ex = x.sacos + x.granel + x.espera, pl = suma((libre.get(base) ?? []).filter((d) => d.listo <= fecha).map((d) => d.kg));
      let junto = ex; const cubre = ex >= pide ? hoy : (libre.get(base) ?? []).find((d) => (junto += d.kg) >= pide)?.listo ?? null;
      return { cubre, fecha, base, producto: ds[0]!.producto, pide, existencias: ex, plan: pl, hoySacos: Math.max(0, pide - x.sacos), siEnvasa: Math.max(0, pide - x.sacos - x.granel), siLibera: Math.max(0, pide - ex), falta: Math.max(0, pide - ex - pl) };
    });
  }).sort((a, b) => a.fecha.localeCompare(b.fecha) || a.producto.localeCompare(b.producto, 'es'));
}
export function tablaFaltantes(cs: Corte[], plan: PlanPanel): Tabla {
  const fin = plan.aprobado?.dias.filter((d) => Number(d.kg) > 0).map((d) => d.fecha).sort().at(-1);
  return {
    id: 'faltantes', titulo: 'Faltante por fecha, según lo que se cumpla', nota: `Acumulado: lo que se debe cargar hasta ese día. Cada columna supone cumplido lo anterior: primero solo los sacos liberados, después envasar el granel, después que Calidad libere y al final que se cumpla el plan. «Alcanza el» es el primer día en que habría para todo lo pedido hasta esa fecha. Lo atrasado se cuenta hoy. ${fin ? `El plan aprobado llega hasta el ${fechaBo(fin)}: después de esa fecha no hay producción comprometida.` : 'No hay plan aprobado.'}${plan.sinPlanificar?.length ? ` No incluye ${plan.sinPlanificar.map((x) => `${x.nombre} (${cifra(x.kg, 'kg')})`).join(', ')}: nadie los marcó para planificar.` : ''}`,
    columnas: [{ t: 'Carga hasta' }, { t: 'Producto' }, { t: 'Pedido acumulado', der: true }, { t: 'Falta con lo que está en sacos', der: true }, { t: 'Falta si se envasa el granel', der: true }, { t: 'Falta si además libera Calidad', der: true }, { t: 'Falta si además se cumple el plan', der: true }, { t: 'Alcanza el' }],
    filas: cs.map((x) => [{ t: x.fecha === plan.ultimo ? 'Más adelante o sin plazo' : fechaBo(x.fecha) }, { t: x.producto }, kgCelda(x.pide), kgCelda(x.hoySacos), kgCelda(x.siEnvasa), kgCelda(x.siLibera), { ...kgCelda(x.falta), tono: x.falta > 0 ? 'alerta' as const : 'bien' as const }, x.cubre ? { t: x.falta > 0 ? fechaBo(x.cubre) : 'A tiempo' } : { t: 'Ningún día del plan', tono: 'alerta' as const }]),
    vacio: 'No hay pedidos con fecha.', enlace: { t: 'Abrir plan de producción', href: '/produccion' },
  };
}

/** Día que manda para una entrega: la primera parcial sin cubrir y, si no hay parciales, la fecha del pedido. */
const vence = (x: Cubierto) => x.entregas?.proxima ?? x.entregas?.final ?? x.c.fecha;
/** Entregas de las próximas 72 horas y los cinco compromisos siguientes. Lo vencido se cuenta aparte, para no confundirlo con lo que viene. */
export function proximas(xs: Cubierto[], hoy: string): { vencidas: Cubierto[]; en72h: Cubierto[]; cinco: Cubierto[] } {
  const o = [...xs].sort((a, b) => vence(a).localeCompare(vence(b)) || a.c.venta.localeCompare(b.c.venta)), quedan = o.filter((x) => vence(x) >= hoy);
  return { vencidas: o.filter((x) => vence(x) < hoy), en72h: quedan.filter((x) => vence(x) <= sumarDias(hoy, 3)), cinco: quedan.slice(0, 5) };
}
export function tablaProximas(xs: Cubierto[], hoy: string, oculto: boolean, plazos?: Map<string, PlazoPedido>): Tabla {
  const p = proximas(xs, hoy), filas = [...new Set([...p.en72h, ...p.cinco])];
  return {
    id: 'proximas', titulo: 'Próximas 72 horas y próximos cinco compromisos', nota: `${p.en72h.length ? `${p.en72h.length} ${p.en72h.length === 1 ? 'entrega vence' : 'entregas vencen'} en 72 horas.` : 'Ninguna entrega con fecha vence en 72 horas.'}${p.vencidas.length ? ` Aparte, ${p.vencidas.length} ${p.vencidas.length === 1 ? 'pedido ya venció' : 'pedidos ya vencieron'}: están en Pedidos por cargar.` : ''} Los pedidos guardan el día, no la hora.`,
    columnas: [{ t: 'Entrega' }, { t: 'Cuándo' }, { t: 'Pedido' }, { t: 'Cliente' }, { t: 'Producto y presentación' }, { t: 'Por cargar', der: true }, ...(oculto ? [] : [{ t: 'Falta en sacos', der: true }]), { t: 'Encargado' }],
    filas: filas.map((x): CeldaTabla[] => [{ t: fechaBo(vence(x)) }, { t: vence(x) === hoy ? 'Hoy' : vence(x) <= sumarDias(hoy, 3) ? 'En 72 horas' : 'Después', tono: vence(x) <= sumarDias(hoy, 3) ? 'atencion' : undefined }, { t: x.c.venta, enlace: x.c.tipo === 'pedido' ? `/pedidos/${x.c.id}` : undefined }, { t: x.c.cliente ?? 'Sin cliente' }, { t: `${x.c.producto}, ${presentacion(x.c.presentacion).toLowerCase()}` }, kgCelda(x.pide),
      ...(oculto ? [] : [{ ...kgCelda(Math.max(0, x.pide - x.sacos)), tono: x.pide > x.sacos ? 'alerta' as const : 'bien' as const }]), { t: plazos?.get(x.c.id)?.encargado ?? 'Sin encargado registrado' }]),
    vacio: 'No hay entregas pendientes con fecha.', enlace: { t: 'Abrir pedidos', href: '/pedidos' },
  };
}
/** Con qué se cubre lo pedido, por clase de producto, presentación y vencimiento. Suma los mismos renglones de «Pedidos por cargar»: nada se cuenta dos veces. */
export function tablaCobertura(xs: Cubierto[], hoy: string): Tabla {
  const tramo = (x: Cubierto) => (vence(x) < hoy ? '1Vencido' : vence(x) <= sumarDias(hoy, 3) ? '272 horas' : vence(x) <= sumarDias(hoy, 30) ? '330 días' : '4Después'), g = new Map<string, Cubierto[]>();
  for (const x of xs) { const k2 = [x.c.producto, presentacion(x.c.presentacion).toLowerCase(), tramo(x)].join('|'); g.set(k2, [...(g.get(k2) ?? []), x]); }
  return {
    id: 'cobertura-clase', titulo: 'Cobertura por clase, presentación y vencimiento', nota: 'Una clase no cubre a otra: solo se cuenta producto compatible con cada pedido. Lo reservado ya está dentro de «en sacos» y no se resta otra vez.',
    columnas: [{ t: 'Producto y clase' }, { t: 'Presentación' }, { t: 'Vence' }, { t: 'Pedidos', der: true }, { t: 'Por cargar', der: true }, { t: 'En sacos', der: true }, { t: 'Requiere envasado', der: true }, { t: 'Pendiente de Calidad', der: true }, { t: 'Por producir', der: true }, { t: 'Cubierto hoy', der: true }],
    filas: [...g].sort(([a], [b]) => a.localeCompare(b, 'es')).map(([k2, ys]) => { const [prod, pres, cuando] = k2.split('|') as [string, string, string], t = totalCobertura(ys), pct = t.pide ? (t.sacos / t.pide) * 100 : 0; return [{ t: prod }, { t: pres, tono: t.sinPresentacion ? 'atencion' as const : undefined }, { t: cuando.slice(1), tono: cuando.startsWith('1') ? 'alerta' as const : undefined }, { t: String(ys.length), v: ys.length }, kgCelda(t.pide), kgCelda(t.sacos), kgCelda(t.envasar), kgCelda(t.liberar), kgCelda(t.plan + t.sinPlan), { t: cifra(pct, '%'), v: Math.round(pct * 10) / 10, tono: pct >= 99.5 ? 'bien' as const : pct >= 80 ? 'atencion' as const : 'alerta' as const }]; }),
    vacio: 'No hay ventas con producto por cargar.', enlace: { t: 'Abrir compromisos', href: '/existencias/compromisos' },
  };
}
