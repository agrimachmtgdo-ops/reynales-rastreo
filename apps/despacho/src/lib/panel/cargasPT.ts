import type { LoteViajePT, OrigenPT, ViajePT } from './almacen.ts';
import { limpio } from './reglasInv.ts';
import { RESPALDO, nombreDoc, respaldoDe, type Respaldo } from './respaldoPT.ts';

/**
 * Lo que subió a un camión (01.03-C). Cargado no es despachado: despachado es lo que tiene una salida registrada. Mientras no salga sigue sujeto a Calidad y a sus documentos.
 * Lee lo que anotaron Almacenes, Portería, Logística y Calidad: no marca salidas, no libera y no descuenta nada. Lo cargado ya salió de los libros y ya se descontó de su pedido: aquí solo se nombra.
 */
const T = 0.05, suma = (xs: number[]) => limpio(xs.reduce((s, x) => s + x, 0)), kg = (x: number) => `${x.toLocaleString('es-BO', { maximumFractionDigits: 3 })} kg`, EN_VIAJE = new Set(['en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado']);
/** Días de salidas que se revisan. Lo que sigue en planta se muestra siempre. */
export const DIAS_DESPACHO = 30;
const ESTADO: Record<string, string> = { liberado: 'Liberado', en_analisis: 'En análisis', retenido: 'Retenido', rechazado: 'Rechazado', en_reproceso: 'En reproceso', en_produccion: 'En producción' };
export const estadoLote = (x: string | null) => (x === null ? 'Sin dato' : ESTADO[x] ?? x);

/** La salida que vale: la que marcó Portería o, si falta, el paso del viaje a «en ruta». La misma regla de Existencias. null: el camión sigue en planta. */
export function salidaDe(a: { etapa: string; salida_porteria?: string | null; /** Cuándo pasó a «en ruta». */ enRuta?: string | null }): ViajePT['salida'] {
  return a.salida_porteria ? { en: a.salida_porteria, por: 'porteria' } : EN_VIAJE.has(a.etapa) || (a.etapa === 'cancelado' && a.enRuta) ? { en: a.enRuta ?? null, por: 'viaje' } : null;
}
/** El viaje dice que salió, pero nadie anotó la hora ni la marca de Portería: no comprueba una salida física. */
export const sinComprobar = (s: ViajePT['salida']): boolean => s?.por === 'viaje' && !s.en;
/** El estado de Calidad en ese momento. Sin cambios anotados, el de hoy; null: no se sabe. */
export function estadoEn(l: Pick<LoteViajePT, 'estado' | 'cambios'>, en: string | null): string | null {
  if (!en) return null;
  const cs = [...l.cambios].sort((a, b) => a.en.localeCompare(b.en)), antes = cs.filter((c) => Date.parse(c.en) <= Date.parse(en)).at(-1);
  return antes ? antes.a : cs[0]?.de ?? l.estado;
}

/** Un lote en un camión. */
export interface CargaPT { id: string; viaje: ViajePT; producto_id: string; presentacion: string; lote: string; lote_id: string | null; kg: number; unidades: number | null; desde: string; /** Quién registró la carga. */ registro: string | null; /** Calidad, hoy. */ hoy: string | null; respaldo: Respaldo }
/** Cargado y sin salida. */
export interface PorSalirPT extends CargaPT { faltan: string[]; quien: string[] }
/** Salió, o figura en viaje, con el lote sin liberar. */
export interface SinLiberarPT extends CargaPT { /** Calidad a la hora de la salida. Si no hay hora, la de hoy. */ alSalir: string; /** Sin hora ni marca: `alSalir` es el estado de hoy. */ sinHora: boolean; /** Cuándo se liberó después. null: sigue sin liberar. */ despues: string | null }
/** Lo que un camión dice distinto según a quién se le pregunte. */
export interface CrucePT { id: string; viaje: ViajePT; producto_id: string; kg: number; /** Lo que no estaba liberado: al salir o, si sigue en planta o no se sabe cuándo salió, hoy. */ sinLiberar: number; lotes: string[]; que: string[]; quien: string[] }
export interface CamionesPT { porSalir: PorSalirPT[]; sinLiberar: SinLiberarPT[]; cruces: CrucePT[]; /** Kilos con salida registrada en el período, por producto. */ salio: Map<string, number>; /** De esos, los que solo dice el viaje: Portería no los marcó. */ soloViaje: Map<string, number>; /** Figuran en viaje sin hora ni marca de Portería. No están en `salio`. */ inciertos: Map<string, number> }

export interface FuentesPT { hoy: string; viajes: ViajePT[]; lotes: Map<string, LoteViajePT>; origenes: Map<string, OrigenPT[]> | null; /** Lo que Calidad retiene y ya no está en el piso: va en un camión. */ retenido: (lote: string) => number }
const enBolivia = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10), sinRepetir = (xs: (string | false | null | undefined)[]) => [...new Set(xs.filter((x): x is string => !!x))];

export function camionesPT(f: FuentesPT): CamionesPT {
  const desde = new Date(Date.parse(f.hoy) - (DIAS_DESPACHO - 1) * 86_400_000).toISOString().slice(0, 10), r: CamionesPT = { porSalir: [], sinLiberar: [], cruces: [], salio: new Map(), soloViaje: new Map(), inciertos: new Map() }, anotar = (m: Map<string, number>, x: CargaPT) => m.set(x.producto_id, limpio((m.get(x.producto_id) ?? 0) + x.kg));
  // Portería empezó a marcar salidas un día: lo que salió antes no se le reclama.
  const inicio = f.viajes.flatMap((v) => (v.salida?.por === 'porteria' && v.salida.en ? [v.salida.en] : [])).sort()[0] ?? null;
  for (const v of f.viajes) {
    const dudosa = sinComprobar(v.salida);
    if (!v.lineas.length || (v.salida?.en && enBolivia(v.salida.en) < desde)) continue;
    // Un lote que subió en dos tandas es una sola carga.
    const cargas = new Map<string, CargaPT>();
    for (const x of v.lineas) { const k = `${v.id}|${x.lote_id ?? x.lote}|${x.producto_id}`, y = cargas.get(k), l = x.lote_id ? f.lotes.get(x.lote_id) : undefined; cargas.set(k, y ? { ...y, kg: limpio(y.kg + x.kg), unidades: y.unidades === null || x.unidades === null ? null : y.unidades + x.unidades, desde: x.en < y.desde ? x.en : y.desde } : { id: k, viaje: v, producto_id: x.producto_id, presentacion: x.presentacion, lote: x.lote, lote_id: x.lote_id, kg: x.kg, unidades: x.unidades, desde: x.en, registro: x.quien, hoy: l?.estado ?? null, respaldo: !l ? 'sin-leer' : respaldoDe({ hayAnalisis: l.analisis !== null, alDia: l.analisis && l.entrada ? Date.parse(l.analisis) >= Date.parse(l.entrada) : null }, f.origenes && (f.origenes.get(l.id) ?? [])) }); }
    const ls = [...cargas.values()].filter((x) => x.kg > T), malos = new Map<string, number>();
    if (!v.salida) for (const x of ls) {
      const l = x.lote_id ? f.lotes.get(x.lote_id) : undefined, exige = v.exige, tiene = new Set(v.documentos), detenido = x.lote_id ? f.retenido(x.lote_id) : 0;
      const calidad = [x.hoy !== 'liberado' && (l ? 'dictamen de Calidad' : 'su lote de inventario'), l && RESPALDO[x.respaldo].falta, detenido > T && `resolver ${kg(Math.min(detenido, x.kg))} que Calidad retiene`, l?.vence && l.vence < f.hoy && 'producto vigente', exige?.includes('certificado_analisis') && !l?.certificado && !tiene.has('certificado_analisis') && 'certificado de análisis, que pide el pedido'], docs = exige?.filter((q) => q !== 'certificado_analisis' && !tiene.has(q)).map(nombreDoc) ?? [], papeles = [!exige && 'saber qué documentos pide su salida', docs.length > 0 && `documentos de salida: ${docs.join(', ')}`], cierre = !v.cerrada && 'cierre de carga';
      if (x.hoy !== 'liberado') malos.set(x.id, x.kg);
      r.porSalir.push({ ...x, faltan: sinRepetir([...calidad, ...papeles, cierre]), quien: sinRepetir([calidad.some(Boolean) && 'Calidad', papeles.some(Boolean) && 'Despacho', cierre && 'Almacenes', 'Portería']) });
    } else for (const x of ls) {
      if (dudosa) anotar(r.inciertos, x); else { anotar(r.salio, x); if (v.salida.por === 'viaje') anotar(r.soloViaje, x); }
      const l = x.lote_id ? f.lotes.get(x.lote_id) : undefined, alSalir = l ? (dudosa ? l.estado : estadoEn(l, v.salida.en)) : null; if (!l || alSalir === null || alSalir === 'liberado') continue;
      malos.set(x.id, x.kg); r.sinLiberar.push({ ...x, alSalir, sinHora: dudosa, despues: !dudosa && l.estado === 'liberado' ? l.cambios.filter((c) => c.a === 'liberado' && Date.parse(c.en) > Date.parse(v.salida!.en!)).map((c) => c.en).sort()[0] ?? null : null });
    }
    // Lo que no coincide es del camión entero; se dice una vez por producto.
    const total = suma(v.lineas.map((x) => x.kg)), menos = v.descontado && suma(v.descontado), s = v.salida, tarde = !!s?.en && v.lineas.some((x) => Date.parse(x.en) > Date.parse(s.en!)), comunes: [string | false, string][] = [
      [dudosa && 'Salida sin comprobar: ni hora ni marca de Portería', 'Portería y Logística'],
      [s?.por === 'viaje' && v.tipo === 'mision' && !!s.en && !!inicio && s.en > inicio && 'El viaje salió y Portería no anotó su salida', 'Portería'],
      [!s && v.etapa === 'cargado' && 'El viaje ya figura cargado: la lista del día de Portería muestra solo los programados', 'Portería y Logística'],
      [s?.por === 'porteria' && !EN_VIAJE.has(v.etapa) && 'Portería marcó la salida y el viaje no figura en ruta', 'Logística'],
      [v.autorizada === false && 'Portería marcó la salida sin autorización', 'Portería'],
      [!s && v.etapa === 'cancelado' && 'El viaje está cancelado y su carga no se descargó', 'Almacenes'],
      [!!s && !v.cerrada && 'Salió sin el cierre de carga', 'Almacenes'],
      [tarde && 'La carga se anotó después de la salida', 'Almacenes y Portería'],
      [menos !== null && Math.abs(menos - total) > T && `Se cargaron ${kg(total)} y de los lotes se descontaron ${kg(menos)}`, 'Almacenes'],
      [v.kgViaje !== null && Math.abs(v.kgViaje - total) > T && `El viaje dice ${kg(v.kgViaje)} y sus lotes suman ${kg(total)}`, 'Almacenes'],
    ];
    for (const p of new Set(ls.map((x) => x.producto_id))) {
      const suyas = ls.filter((x) => x.producto_id === p), sinLote = suyas.some((x) => !x.lote_id), mal = suyas.filter((x) => malos.has(x.id) && x.lote_id), que: [string | false, string][] = [
        [mal.length > 0 && (!s ? 'Se cargó un lote que Calidad no liberó' : dudosa ? 'Figura en viaje un lote que hoy Calidad no tiene liberado' : v.autorizada && s.por === 'porteria' ? 'Portería la marcó autorizada y Calidad no había liberado el lote' : 'Salió un lote que Calidad no había liberado'), !s ? 'Calidad y Almacenes' : 'Calidad y Portería'], [sinLote && 'Hay carga sin su lote de inventario', 'Almacenes'], ...comunes];
      const hay = que.filter((x): x is [string, string] => !!x[0]); if (hay.length) r.cruces.push({ id: `${v.id}|${p}`, viaje: v, producto_id: p, kg: suma(suyas.map((x) => x.kg)), sinLiberar: suma(mal.map((x) => x.kg)), lotes: mal.map((x) => x.lote), que: hay.map((x) => x[0]), quien: [...new Set(hay.flatMap((x) => x[1].split(' y ')))] });
    }
  }
  const cuando = (v: ViajePT) => v.salida?.en ?? '9';
  r.porSalir.sort((a, b) => a.desde.localeCompare(b.desde) || a.lote.localeCompare(b.lote)); r.sinLiberar.sort((a, b) => Number(!!a.despues) - Number(!!b.despues) || cuando(b.viaje).localeCompare(cuando(a.viaje)) || a.lote.localeCompare(b.lote)); r.cruces.sort((a, b) => Number(b.sinLiberar > T) - Number(a.sinLiberar > T) || cuando(b.viaje).localeCompare(cuando(a.viaje)));
  return r;
}
