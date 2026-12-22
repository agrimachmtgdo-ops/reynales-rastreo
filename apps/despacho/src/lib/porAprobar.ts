/**
 * Auditoría de producción · fase 3 (aprobada por Ronald el 19-dic-2026): bandeja «Por aprobar».
 * Junta en una sola pantalla lo que espera a Producción: turnos cerrados sin aprobar, cierres del día por aprobar
 * (o que faltan registrar) y lotes en análisis con más de su plazo de liberación. No aprueba nada: cada fila lleva
 * a la pantalla donde ya se aprueba (Revisar turno, Cierre del día, Lotes). Cuentas puras, sin base.
 */
import { diasAtraso } from './inventarioLotes.ts';

export interface LineaBandeja { id: string; nombre: string; registro_consumo?: string | null; cierre_dia_desde?: string | null }
export interface TurnoBandeja {
  id: string; linea_id: string; fecha: string; estado: string; correccion_hasta?: string | null;
  nombre?: string | null; registro_tardio?: boolean | null;
}
export interface CierreBandeja { id: string; linea_id: string; fecha: string; estado: string }
export interface LoteBandeja { id: string; codigo: string; producto_id: string; producto?: string | null; estado: string; fecha_produccion: string; saldo_kg: number | string | null }

export interface FilaTurno { id: string; linea: string; fecha: string; nombre: string; dias: number; tardio: boolean }
export interface FilaCierre { lineaId: string; linea: string; fecha: string; dias: number; falta: boolean; cierreId: string | null; turnos: number }
export interface FilaLote { id: string; codigo: string; producto: string; fecha: string; atraso: number; kg: number }
export interface Bandeja { turnos: FilaTurno[]; cierres: FilaCierre[]; lotes: FilaLote[]; total: number }

const dias = (desde: string, hasta: string) =>
  Math.max(0, Math.round((Date.parse(`${hasta.slice(0, 10)}T12:00:00Z`) - Date.parse(`${desde.slice(0, 10)}T12:00:00Z`)) / 86_400_000));

/** ¿La fecha de esa línea se aprueba por el cierre del día? (misma regla que cierraPorDia). */
const porDia = (l: LineaBandeja | undefined, fecha: string) =>
  !!l && l.registro_consumo === 'dia' && !!l.cierre_dia_desde && fecha >= l.cierre_dia_desde;

/** Turno cerrado que no está en corrección: espera la aprobación. */
const esperaAprobacion = (t: TurnoBandeja, ahora: number) =>
  t.estado === 'cerrado' && !(t.correccion_hasta && Date.parse(t.correccion_hasta) > ahora);

export function armarBandeja(
  x: { lineas: LineaBandeja[]; turnos: TurnoBandeja[]; cierres: CierreBandeja[]; lotes: LoteBandeja[]; diasLiberacion: (productoId: string) => number },
  hoy: string, ahora = Date.now(),
): Bandeja {
  const linea = new Map(x.lineas.map((l) => [l.id, l]));
  const nombreLinea = (id: string) => linea.get(id)?.nombre ?? 'Línea';
  const ordenLinea = (id: string) => x.lineas.findIndex((l) => l.id === id);
  const pendientes = x.turnos.filter((t) => esperaAprobacion(t, ahora));

  // 1) Turnos de las líneas que se aprueban turno por turno.
  const turnos: FilaTurno[] = pendientes
    .filter((t) => !porDia(linea.get(t.linea_id), t.fecha))
    .map((t) => ({ id: t.id, linea: nombreLinea(t.linea_id), fecha: t.fecha, nombre: t.nombre ?? 'Turno', dias: dias(t.fecha, hoy), tardio: !!t.registro_tardio }))
    .sort((a, b) => a.fecha.localeCompare(b.fecha) || a.linea.localeCompare(b.linea) || a.nombre.localeCompare(b.nombre));

  // 2) Días de las líneas «por día»: el cierre registrado espera aprobación; sin cierre, falta registrarlo.
  const cierreDe = new Map(x.cierres.filter((c) => c.estado !== 'anulado').map((c) => [`${c.linea_id}|${c.fecha}`, c]));
  const diasPorDia = new Map<string, { lineaId: string; fecha: string; turnos: number }>();
  for (const t of pendientes) {
    if (!porDia(linea.get(t.linea_id), t.fecha)) continue;
    const k = `${t.linea_id}|${t.fecha}`;
    const d = diasPorDia.get(k) ?? { lineaId: t.linea_id, fecha: t.fecha, turnos: 0 };
    d.turnos += 1;
    diasPorDia.set(k, d);
  }
  for (const c of x.cierres) {
    const k = `${c.linea_id}|${c.fecha}`;
    if (c.estado === 'registrado' && !diasPorDia.has(k)) diasPorDia.set(k, { lineaId: c.linea_id, fecha: c.fecha, turnos: 0 });
  }
  const cierres: FilaCierre[] = [...diasPorDia.entries()]
    .map(([k, d]) => {
      const c = cierreDe.get(k);
      if (c?.estado === 'aprobado') return null;
      return { lineaId: d.lineaId, linea: nombreLinea(d.lineaId), fecha: d.fecha, dias: dias(d.fecha, hoy), falta: !c, cierreId: c?.id ?? null, turnos: d.turnos };
    })
    // El cierre de hoy todavía no se espera: solo se avisa que falta desde el día siguiente.
    .filter((c): c is FilaCierre => c !== null && (!c.falta || c.fecha < hoy))
    .sort((a, b) => a.fecha.localeCompare(b.fecha) || ordenLinea(a.lineaId) - ordenLinea(b.lineaId));

  // 3) Lotes en análisis pasados de su plazo (con 0 o sin dato, al día siguiente de producidos).
  const lotes: FilaLote[] = x.lotes
    .map((l) => ({ l, atraso: diasAtraso(l, hoy, x.diasLiberacion(l.producto_id)) }))
    .filter(({ l, atraso }) => atraso > 0 && Number(l.saldo_kg ?? 0) > 0)
    .map(({ l, atraso }) => ({ id: l.id, codigo: l.codigo, producto: l.producto ?? '', fecha: l.fecha_produccion.slice(0, 10), atraso, kg: Number(l.saldo_kg) }))
    .sort((a, b) => a.fecha.localeCompare(b.fecha) || a.codigo.localeCompare(b.codigo));

  return { turnos, cierres, lotes, total: turnos.length + cierres.length + lotes.length };
}

/** «hoy», «ayer», «hace 3 días». */
export const haceDias = (n: number) => (n <= 0 ? 'hoy' : n === 1 ? 'ayer' : `hace ${n} días`);

/** «18/12». */
export const diaCorto = (f: string) => `${f.slice(8, 10)}/${f.slice(5, 7)}/${f.slice(0, 4)}`;
