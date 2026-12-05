/**
 * Ficha del camión en almacén (rediseño v2): los cinco pasos de la carga, en orden, con su estado y un
 * resumen corto. Funciones puras (sin @reynales/shared) para poder probarlas con node --test.
 */

export type EstadoPaso = 'hecho' | 'actual' | 'pendiente' | 'error' | 'omitido';
export type IdPaso = 'puerta' | 'inspeccion' | 'lotes' | 'balanza' | 'cierre';
export interface PasoFicha { id: IdPaso; numero: number; texto: string; estado: EstadoPaso; detalle?: string }

export interface DatosPasos {
  /** Hora (texto) en que se comprobó placa y chofer; null si nadie lo hizo. */
  puerta: { hora: string; coincide: boolean } | null;
  inspeccion: 'aprobada' | 'liberado' | 'rechazada' | 'pendiente';
  lotes: { n: number; sacos: number | null; kg: number } | null;
  balanza: { ticket: string | null; netoKg: number | null } | null;
  cierre: { hora: string } | null;
}

const num = (n: number, dec = 0) => n.toLocaleString('es-BO', { minimumFractionDigits: dec, maximumFractionDigits: dec });

/**
 * Pasos en el orden del patio: Puerta, Inspección, Lotes, Balanza y Cierre. La comprobación en puerta no
 * bloquea: si se pasó de largo queda «omitido» («Sin comprobar»). El paso actual es el primero que falta.
 */
export function pasosFicha(d: DatosPasos): PasoFicha[] {
  const inspHecha = d.inspeccion === 'aprobada' || d.inspeccion === 'liberado';
  const hechos: Record<IdPaso, boolean> = {
    puerta: Boolean(d.puerta), inspeccion: inspHecha, lotes: Boolean(d.lotes && d.lotes.kg > 0),
    balanza: Boolean(d.balanza), cierre: Boolean(d.cierre),
  };
  const detalles: Record<IdPaso, string | undefined> = {
    puerta: d.puerta ? (d.puerta.coincide ? d.puerta.hora : 'No coinciden') : undefined,
    inspeccion: d.inspeccion === 'aprobada' ? 'Aprobada' : d.inspeccion === 'liberado' ? 'Liberado' : d.inspeccion === 'rechazada' ? 'Rechazada' : undefined,
    lotes: d.lotes && d.lotes.kg > 0
      ? `${d.lotes.n} ${d.lotes.n === 1 ? 'lote' : 'lotes'}${d.lotes.sacos ? ` · ${num(d.lotes.sacos)} sacos` : ''}`
      : undefined,
    balanza: d.balanza ? (d.balanza.ticket ? `Ticket ${d.balanza.ticket}` : 'Pesado') : undefined,
    cierre: d.cierre ? `Cerrada ${d.cierre.hora}` : undefined,
  };
  const textos: [IdPaso, string][] = [['puerta', 'Puerta'], ['inspeccion', 'Inspección'], ['lotes', 'Lotes'], ['balanza', 'Balanza'], ['cierre', 'Cierre']];
  // La puerta no cuenta para «el primero que falta» si ya se avanzó: se marca como omitida.
  const avanzado = (['inspeccion', 'lotes', 'balanza', 'cierre'] as IdPaso[]).some((p) => hechos[p]) || d.inspeccion === 'rechazada';
  const primero = textos.findIndex(([id]) => !hechos[id] && !(id === 'puerta' && avanzado));
  return textos.map(([id, texto], i) => {
    let estado: EstadoPaso;
    if (hechos[id]) estado = id === 'puerta' && !d.puerta?.coincide ? 'error' : id === 'inspeccion' && d.inspeccion === 'liberado' ? 'omitido' : 'hecho';
    else if (id === 'puerta' && avanzado) estado = 'omitido';
    else if (id === 'inspeccion' && d.inspeccion === 'rechazada') estado = 'error';
    else estado = i === primero ? 'actual' : 'pendiente';
    const detalle = detalles[id] ?? (id === 'puerta' && avanzado ? 'Sin comprobar' : i === primero ? 'Ahora' : undefined);
    return { id, numero: i + 1, texto, estado, detalle };
  });
}

/** Porcentaje del avance para la barra del celular: pasos hechos u omitidos sobre cinco. */
export function avancePasos(pasos: PasoFicha[]): { pct: number; actual: PasoFicha | null } {
  const listos = pasos.filter((p) => p.estado === 'hecho' || p.estado === 'omitido').length;
  return { pct: Math.round((listos / pasos.length) * 100), actual: pasos.find((p) => p.estado === 'actual' || p.estado === 'error') ?? null };
}

/** «+0,5 %» o «−1,2 %»: diferencia del neto de balanza contra los kilos de los lotes. */
export function textoDiferencia(kgLotes: number | null | undefined, netoKg: number | null | undefined): string | null {
  if (!kgLotes || !netoKg) return null;
  const pct = Math.round(((netoKg - kgLotes) / kgLotes) * 1000) / 10;
  return `${pct > 0 ? '+' : pct < 0 ? '−' : ''}${num(Math.abs(pct), 1)} %`;
}
