/** Balance oficial por día y semana (T1b): textos que arma la pantalla con lo que devuelve balance_oficial. */

export interface DiaSemana {
  fecha: string; turnos: number; por_aprobar?: number; semaforo?: string; tolerancia_pct?: number | null;
  diferencia_pct?: number | null; aviso?: string | null;
  /** T2c: kWh por tonelada y OEE del día. */
  kwh_t?: number | null; oee?: import('./oee').Oee | null;
}

const DIAS = ['domingo', 'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado'];
const nombreDia = (f: string) => {
  const d = new Date(`${f}T12:00:00Z`);
  return `${DIAS[d.getUTCDay()]} ${d.getUTCDate()}`;
};
const pct2 = (n: number) => `${n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} %`;

/** «Semana hasta hoy, sin el jueves 3: 0,61 % · dentro (±1 %)». */
export function textoSemana(dias: DiaSemana[], excluidos: string[], diferencia: number | null, tolerancia: number | null): string {
  const conTurnos = dias.filter((d) => d.turnos > 0);
  if (!conTurnos.length) return 'Sin turnos esta semana.';
  const sin = excluidos.length ? `, sin ${excluidos.length === 1 ? 'el' : 'los días'} ${excluidos.map(nombreDia).join(', ')}` : '';
  if (diferencia == null) return `Ningún día se puede calcular${sin ? ` (${excluidos.map(nombreDia).join(', ')})` : ''}.`;
  const tol = Number(tolerancia ?? 1);
  const dentro = Math.abs(diferencia) <= tol ? 'dentro' : 'fuera';
  return `Semana hasta hoy${sin}: ${pct2(diferencia)} · ${dentro} (±${tol.toLocaleString('es-BO')} %)`;
}
