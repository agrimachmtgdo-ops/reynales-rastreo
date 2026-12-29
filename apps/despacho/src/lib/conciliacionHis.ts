import { dictamenHis, type LoteHis } from './dictamenHis.ts';
import type { ExcepcionHis } from './hisExt.ts';

/** his_ext_conciliacion en la base: lo que falta asignar, aparte de lo que hay en los silos. */
export interface TurnoConciliacion {
  turno_id: string; fecha: string; turno: string | null; responsable: string | null; cerrado_en: string | null; pendiente_kg: number; /** Tope de HIS-EXT que hoy podría declarar. */ his_max_kg: number; rechaza: string | null;
  /** De qué silo saldría su soya, según lo que confirmó el operador. Silo vacío: ese rato no tiene silo confirmado. */ soya?: { silo: string | null; kg: number }[] | null; excepcion?: ExcepcionHis | null;
}
export interface SaldosDeclaracion { silo_his: string | null; his_kg: number; silo_soya: string | null; soya_kg: number | null }
/** Lo que falta descontar de un silo de soya y con cuánto quedaría. */
export interface SiloConciliacion { silo: string; saldo_kg: number; falta_kg: number; min_kg: number; max_kg: number }
export interface Movido { silo?: string; lote: string; kg: number; dictamen?: LoteHis['dictamen'] }
export interface ConciliacionHisExt {
  his: { silo: string | null; saldo_kg: number }; soya: { silo: string | null; saldo_kg: number }; conteo_his: { kg: number; en: string } | null;
  turnos: TurnoConciliacion[]; total_kg: number; /** Lo que alcanza: el saldo existe una sola vez aunque lo pidan varios turnos. */ his_max_kg: number; /** Suma de lo que cada turno podría declarar. */ piden_kg?: number;
  silos?: SiloConciliacion[]; sin_silo_kg?: number; fondo?: LoteHis[]; /** Turnos en curso: todavía no deben nada. */ abiertos?: Pick<TurnoConciliacion, 'turno_id' | 'fecha' | 'turno' | 'responsable'>[];
  proyeccion: { his_min: number; his_max: number; soya_min: number; soya_max: number; suma: number };
  regularizados: { turno_id: string; fecha: string; turno: string | null; por: string | null; en: string; silos_soya?: string | null; datos: { metodo: string; kg: number; antes: SaldosDeclaracion; despues: SaldosDeclaracion; movidos?: Movido[] } }[];
}
const kg = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
export const rangoKg = (a: number, b: number) => (Math.abs(Number(a) - Number(b)) < 0.05 ? kg(a) : `Entre ${kg(a).replace(' kg', '')} y ${kg(b)}`);

/** Dónde los saldos no alcanzan para lo que esperan los turnos. */
export function conflictosHis(c: ConciliacionHisExt): string[] {
  const n = c.turnos.length, his = c.his.silo ?? 'HIS-EXT', soya = c.soya.silo ?? 'soya', r: string[] = [];
  const piden = c.turnos.reduce((s, t) => s + Number(t.his_max_kg), 0);
  if (n > 1 && piden > Number(c.his.saldo_kg) + 0.05) r.push(`${n} turnos comparten el mismo saldo de ${his}: hay ${kg(c.his.saldo_kg)} para los ${kg(c.total_kg)} que falta asignar. Lo que declare uno deja de estar disponible para los otros.`);
  else if (n > 0 && Number(c.his_max_kg) <= 0.05) r.push(`Ya no queda HIS-EXT en ${his} para ${n === 1 ? 'el turno pendiente' : 'los turnos pendientes'}. Lo que falta asignar no pasa solo a soya: cada turno lo confirma.`);
  if (Number(c.sin_silo_kg ?? 0) > 0.05) r.push(`${kg(Number(c.sin_silo_kg))} no tienen silo de soya confirmado: no se cargan a ninguno hasta que el turno lo registre.`);
  // Con varios silos, cada uno se mira por separado: lo que sobra en uno no cubre lo que falta en otro.
  if (c.silos?.length) {
    for (const s of c.silos) {
      if (Number(s.max_kg) < -0.05) r.push(`${s.silo} no alcanza: aun usando todo el HIS-EXT faltarían ${kg(-Number(s.max_kg))} de soya en libros.`);
      else if (Number(s.min_kg) < -0.05) r.push(`Si no se usó HIS-EXT, a ${s.silo} le faltarían ${kg(-Number(s.min_kg))} en libros.`);
    }
  } else if (n > 0 && Number(c.proyeccion.soya_max) < -0.05) r.push(`${soya} no alcanza: aun usando todo el HIS-EXT faltarían ${kg(-Number(c.proyeccion.soya_max))} de soya en libros.`);
  else if (n > 0 && Number(c.proyeccion.soya_min) < -0.05) r.push(`Si no se usó HIS-EXT, a ${soya} le faltarían ${kg(-Number(c.proyeccion.soya_min))} en libros.`);
  return r;
}
export const detalleTurnoHis = (t: Pick<TurnoConciliacion, 'responsable' | 'rechaza'>) =>
  [t.responsable, t.rechaza ? 'hay que devolverlo para que declare' : 'puede declarar ahora'].filter(Boolean).join(' · ');
/** Silos de los que saldría la soya de un turno: «S-4» o «S-3 (2.450 kg) y S-4 (2.450 kg)». Vacío si no se sabe. */
export function silosDelTurno(t: Pick<TurnoConciliacion, 'soya'>): string {
  const xs = t.soya ?? [];
  return xs.length === 1 ? xs[0]!.silo ?? 'sin silo confirmado' : xs.map((x) => `${x.silo ?? 'sin silo'} (${kg(x.kg)})`).join(' y ');
}
/** Qué movió una declaración. Una constancia anterior a esta mejora guardó el silo fijo de la línea: se dice, no se corrige. */
export function rastroDeclaracion(r: ConciliacionHisExt['regularizados'][number]): { texto: string; nota: string | null } {
  const m = r.datos.movidos;
  if (m) return { texto: m.length ? m.map((x) => `${x.silo ?? 'Sin silo'} ${x.lote}: ${Number(x.kg) > 0 ? '+' : '−'}${kg(Math.abs(Number(x.kg)))}${x.dictamen ? `, ${dictamenHis({ dictamen: x.dictamen }).corto}` : ''}`).join(' · ') : 'No movió existencias', nota: null };
  const a = r.datos.antes, d = r.datos.despues, otro = !!a.silo_soya && !!r.silos_soya && !r.silos_soya.split(', ').includes(a.silo_soya);
  return { texto: `${a.silo_his ?? 'HIS-EXT'} de ${kg(a.his_kg)} a ${kg(d.his_kg)}${a.silo_soya && !otro ? ` · ${a.silo_soya} de ${kg(Number(a.soya_kg))} a ${kg(Number(d.soya_kg))}` : ''}`,
    nota: otro ? `La constancia anotó el saldo de ${a.silo_soya}, pero la soya de ese turno sale de ${r.silos_soya}.` : null };
}
