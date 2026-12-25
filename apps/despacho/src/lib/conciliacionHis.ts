/** his_ext_conciliacion en la base: lo que falta asignar, aparte de lo que hay en los silos. */
export interface TurnoConciliacion {
  turno_id: string; fecha: string; turno: string | null; responsable: string | null; cerrado_en: string | null; pendiente_kg: number; /** Tope de HIS-EXT que hoy podría declarar. */ his_max_kg: number; rechaza: string | null;
}
export interface SaldosDeclaracion { silo_his: string | null; his_kg: number; silo_soya: string | null; soya_kg: number | null }
export interface ConciliacionHisExt {
  his: { silo: string | null; saldo_kg: number }; soya: { silo: string | null; saldo_kg: number }; conteo_his: { kg: number; en: string } | null;
  turnos: TurnoConciliacion[]; total_kg: number; his_max_kg: number;
  proyeccion: { his_min: number; his_max: number; soya_min: number; soya_max: number; suma: number };
  regularizados: { turno_id: string; fecha: string; turno: string | null; por: string | null; en: string; datos: { metodo: string; kg: number; antes: SaldosDeclaracion; despues: SaldosDeclaracion } }[];
}
const kg = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
export const rangoKg = (a: number, b: number) => (Math.abs(Number(a) - Number(b)) < 0.05 ? kg(a) : `Entre ${kg(a).replace(' kg', '')} y ${kg(b)}`);

/** Dónde los saldos no alcanzan para lo que esperan los turnos. */
export function conflictosHis(c: ConciliacionHisExt): string[] {
  const n = c.turnos.length, his = c.his.silo ?? 'HIS-EXT', soya = c.soya.silo ?? 'soya', r: string[] = [];
  const piden = c.turnos.reduce((s, t) => s + Number(t.his_max_kg), 0);
  if (n > 1 && piden > Number(c.his.saldo_kg) + 0.05) r.push(`${n} turnos comparten el mismo saldo de ${his}: hay ${kg(c.his.saldo_kg)} para los ${kg(c.total_kg)} que falta asignar. Lo que declare uno deja de estar disponible para los otros.`);
  else if (n > 0 && Number(c.his_max_kg) <= 0.05) r.push(`Ya no queda HIS-EXT en ${his} para ${n === 1 ? 'el turno pendiente' : 'los turnos pendientes'}. Lo que falta asignar no pasa solo a soya: cada turno lo confirma.`);
  if (n > 0 && Number(c.proyeccion.soya_max) < -0.05) r.push(`${soya} no alcanza: aun usando todo el HIS-EXT faltarían ${kg(-Number(c.proyeccion.soya_max))} de soya en libros.`);
  else if (n > 0 && Number(c.proyeccion.soya_min) < -0.05) r.push(`Si no se usó HIS-EXT, a ${soya} le faltarían ${kg(-Number(c.proyeccion.soya_min))} en libros.`);
  return r;
}
export const detalleTurnoHis = (t: Pick<TurnoConciliacion, 'responsable' | 'rechaza'>) =>
  [t.responsable, t.rechaza ? 'hay que devolverlo para que declare' : 'puede declarar ahora'].filter(Boolean).join(' · ');
