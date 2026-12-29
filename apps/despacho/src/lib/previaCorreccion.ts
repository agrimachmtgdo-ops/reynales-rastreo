/** Vista previa de una corrección de turno (turno_correccion_previa): qué cambiaría en materia prima, harina, lotes, envasado y despachos. */
import { kg1 } from './revisionHise.ts';

/** Tiempo posible de una extrusora (turno_horas_maximas): su tramo menos la unión de sus paradas y las de la línea. */
export interface HorasMaximas { equipo_id: string; nombre: string; con_reloj: boolean; tramo_h: number; paradas_min: number; sin_hora_min: number; /** Paradas sin su inicio o su fin: el tiempo posible es provisional. */ incompletas: number; definitivo: boolean; maximo_h: number; horas: number | null; exceso_h: number; exceso_kg: number; sin_explicar_h: number }
export interface ParadaIncompleta { id: string; motivo: string | null; equipo: string | null; desde: string | null; falta: 'fin' | 'inicio y fin' }
export interface MaximosTurno { equipos: HorasMaximas[]; incompletas: ParadaIncompleta[]; tolerancia_min: number; rige: boolean }
export interface FotoImpacto {
  produccion_kg: number; materia_prima_kg: number; soya_kg: number; his_ext_kg: number; pendiente_kg: number; faltante_kg: number;
  consumos: { silo: string; clase: 'materia_prima' | 'subproducto'; turno_kg: number; saldo_kg: number }[];
  harina: { lote: string; silo: string | null; estado: string; turno_kg: number; saldo_kg: number; silo_saldo_kg: number | null; capacidad_kg: number | null; envasado_kg: number }[];
  envasados: { lote: string; estado: string; kg: number; saldo_kg: number }[]; despachos: { lote: string; destino: string; kg: number }[];
}
export type PreviaCorreccion = { estado: 'ok'; antes: FotoImpacto; despues: FotoImpacto; horas: HorasMaximas[]; huella: string; devolver?: boolean } | { estado: 'no_se_puede'; motivo: string };
export type PreviaLista = Extract<PreviaCorreccion, { estado: 'ok' }>;
export interface LineaImpacto { grupo: 'Materia prima' | 'Harina' | 'Envasado' | 'Despachos'; concepto: string; antes: number | null; despues: number | null }

const h = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 2 })} h`;
/** «Hasta 10,5 h: 12 h menos 90 min de paradas». Si a una parada le falta una hora, se dice que es provisional. */
export const textoMaximo = (x: HorasMaximas) => `${x.definitivo ? 'Hasta' : 'Provisional, hasta'} ${h(x.maximo_h)}: ${h(x.tramo_h)}${Number(x.paradas_min) > 0 ? ` menos ${x.paradas_min} min de paradas` : ' sin paradas'}`;
export function avisoHoras(x: HorasMaximas): { tono: 'rojo' | 'ambar'; texto: string } | null {
  if (!x.definitivo) return { tono: 'ambar', texto: `Horas por comprobar: a ${x.incompletas === 1 ? 'una parada le' : `${x.incompletas} paradas les`} falta su inicio o su fin.` };
  if (Number(x.exceso_h) > 0) return { tono: 'rojo', texto: `Anotó ${h(x.exceso_h)} más de las posibles: unos ${kg1(x.exceso_kg)} de harina de más. Corrija las horas o la parada.` };
  if (x.horas != null && Number(x.sin_explicar_h) > 0) return { tono: 'ambar', texto: `Quedan ${h(x.sin_explicar_h)} sin marcha ni parada anotada.` };
  return null;
}

/** Cada cantidad con su antes y su después. Un silo o lote que solo está en uno de los dos lados figura igual, con «—» en el otro. */
export function lineasImpacto(p: PreviaLista): LineaImpacto[] {
  const { antes: a, despues: d } = p, r: LineaImpacto[] = [];
  const par = <T,>(xs: T[], ys: T[], clave: (x: T) => string) => [...new Set([...xs, ...ys].map(clave))].map((k) => ({ k, x: xs.find((y) => clave(y) === k), y: ys.find((y) => clave(y) === k) }));
  for (const { k, x, y } of par(a.consumos, d.consumos, (c) => c.silo)) {
    r.push({ grupo: 'Materia prima', concepto: `Usado de ${k}`, antes: x?.turno_kg ?? null, despues: y?.turno_kg ?? null }, { grupo: 'Materia prima', concepto: `Saldo de ${k}`, antes: x?.saldo_kg ?? null, despues: y?.saldo_kg ?? null });
  }
  r.push({ grupo: 'Materia prima', concepto: 'HIS-EXT por declarar', antes: a.pendiente_kg, despues: d.pendiente_kg }, { grupo: 'Materia prima', concepto: 'Soya sin saldo que la respalde', antes: a.faltante_kg, despues: d.faltante_kg });
  r.push({ grupo: 'Harina', concepto: 'Producción del turno', antes: a.produccion_kg, despues: d.produccion_kg });
  for (const { k, x, y } of par(a.harina, d.harina, (c) => `${c.lote}, ${c.silo ?? 'sin silo'}`)) {
    r.push({ grupo: 'Harina', concepto: `Lote ${k}: entró por el turno`, antes: x?.turno_kg ?? null, despues: y?.turno_kg ?? null }, { grupo: 'Harina', concepto: `Lote ${k}: queda a granel`, antes: x?.saldo_kg ?? null, despues: y?.saldo_kg ?? null });
  }
  for (const { k, x, y } of par(a.envasados, d.envasados, (c) => c.lote)) r.push({ grupo: 'Envasado', concepto: `Lote ${k}`, antes: x?.kg ?? null, despues: y?.kg ?? null });
  for (const { k, x, y } of par(a.despachos, d.despachos, (c) => `${c.destino}, lote ${c.lote}`)) r.push({ grupo: 'Despachos', concepto: k, antes: x?.kg ?? null, despues: y?.kg ?? null });
  return r;
}
export const cambia = (l: LineaImpacto) => l.antes !== l.despues && Math.abs(Number(l.antes ?? 0) - Number(l.despues ?? 0)) > 0.04;
/** En una frase por tema, también lo que NO cambia: es lo primero que se pregunta quien ya envasó o despachó. */
export function resumenImpacto(p: PreviaLista): string[] {
  const { antes: a, despues: d } = p, dif = (x: number, y: number) => Math.round((Number(y) - Number(x)) * 10) / 10, ls = lineasImpacto(p), quieto = (g: LineaImpacto['grupo']) => !ls.some((l) => l.grupo === g && cambia(l));
  const harina = dif(a.produccion_kg, d.produccion_kg), r: string[] = [harina ? `La harina del turno ${harina < 0 ? 'baja' : 'sube'} ${kg1(Math.abs(harina))}.` : 'La harina y sus lotes no cambian.'];
  for (const y of d.consumos) { const n = dif(a.consumos.find((x) => x.silo === y.silo)?.turno_kg ?? 0, y.turno_kg); if (n) r.push(n < 0 ? `Vuelven ${kg1(-n)} a ${y.silo}.` : `Salen ${kg1(n)} más de ${y.silo}.`); }
  r.push(!a.envasados.length && !d.envasados.length ? 'Todavía no se envasó nada de sus lotes.' : quieto('Envasado') ? 'Lo envasado queda igual.' : 'Cambia lo envasado: revíselo antes de seguir.');
  r.push(!a.despachos.length && !d.despachos.length ? 'Nada de este turno se despachó.' : quieto('Despachos') ? 'Lo despachado queda igual.' : 'Cambian los despachos: revíselos antes de seguir.');
  const llenos = d.harina.filter((x) => x.capacidad_kg != null && Number(x.silo_saldo_kg) > Number(x.capacidad_kg)); if (llenos.length) r.push(`${llenos.map((x) => x.silo).join(' y ')} sigue por encima de su capacidad en libros.`);
  return r;
}
