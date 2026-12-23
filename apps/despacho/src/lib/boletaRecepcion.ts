/**
 * Controles de la boleta en la recepción (mismas reglas que 20280520000100_recepcion_controles): placa, ticket y guía
 * sin repetir, hora real y saldos que ya estaban en planta. La base vuelve a revisar todo.
 */

const limpiar = (t: string | null | undefined) => (t ?? '').toUpperCase().replace(/[^A-Z0-9]/g, '');

/** «2847-KTR», «2847 ktr» y «2847KTR» son la misma placa. */
export const placaNormal = (placa: string | null | undefined): string => limpiar(placa);
/** «004512» y «4512» son el mismo número de boleta. */
export const numeroBoletaNormal = (numero: string | null | undefined): string => limpiar(numero).replace(/^0+(?=.)/, '');

/** Lo que está mal en la placa, o null. Vacía no es un error aquí (lo dice «Falta la placa»). */
export function errorPlaca(placa: string, guia: string, ticket: string): string | null {
  const p = placaNormal(placa);
  if (!p) return null;
  const n = numeroBoletaNormal(p);
  if (n === numeroBoletaNormal(guia) || n === numeroBoletaNormal(ticket)) return 'Ese es el número de la guía o del ticket: escriba la placa del camión.';
  const letras = (p.match(/[A-Z]/g) ?? []).length;
  const cifras = (p.match(/[0-9]/g) ?? []).length;
  if (p.length < 5 || p.length > 8 || letras < 2 || cifras < 2) return 'No parece una placa: lleva letras y números (ej. 2847-KTR).';
  return null;
}

export interface FilaBoleta {
  proveedor_id: string; guia: string | null; ticket_entrada: string | null; ticket_salida: string | null;
  pesaje?: string | null; estado?: string | null; placa: string | null; lote?: { codigo: string } | null;
}
/** Números ya usados → dónde («SQ-261222-01» o la placa). El ticket es por báscula; la guía, por proveedor. */
export interface NumerosUsados { tickets: Record<string, string>; guias: Record<string, string> }

/** Arma los números usados (de la más nueva a la más vieja; sin anuladas). Un rechazado puede volver con su guía. */
export function numerosUsados(filas: FilaBoleta[]): NumerosUsados {
  const u: NumerosUsados = { tickets: {}, guias: {} };
  for (const f of filas) {
    const donde = f.lote?.codigo ?? f.placa ?? 'otra entrega';
    for (const t of [f.ticket_entrada, f.ticket_salida]) {
      const n = numeroBoletaNormal(t);
      if (n) u.tickets[`${f.pesaje ?? 'camion'}|${n}`] ??= donde;
    }
    const g = numeroBoletaNormal(f.guia);
    if (g && f.estado !== 'rechazada') u.guias[`${f.proveedor_id}|${g}`] ??= donde;
  }
  return u;
}
export const ticketUsado = (u: NumerosUsados, ticket: string, pesaje: 'camion' | 'plataforma' = 'camion'): string | null =>
  u.tickets[`${pesaje}|${numeroBoletaNormal(ticket)}`] ?? null;
export const guiaUsada = (u: NumerosUsados, guia: string, proveedor: string): string | null =>
  (proveedor ? u.guias[`${proveedor}|${numeroBoletaNormal(guia)}`] ?? null : null);

/** Fecha y hora de la boleta (La Paz) → ISO; null si falta o no es válida. */
export function horaBoleta(fecha: string | null | undefined, hora: string | null | undefined): string | null {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(fecha ?? '') || !/^([01]\d|2[0-3]):[0-5]\d$/.test(hora ?? '')) return null;
  const t = Date.parse(`${fecha}T${hora}:00-04:00`);
  return Number.isFinite(t) ? new Date(t).toISOString() : null;
}

/** Lo que está mal en la hora de la boleta (futura, de hace más de 15 días o antes de la entrada), o null. */
export function errorHoraBoleta(iso: string | null, cual: 'entrada' | 'salida', entradaIso: string | null = null, ahora = Date.now()): string | null {
  if (!iso) return `Escriba la hora de ${cual} que imprime la boleta.`;
  const t = Date.parse(iso);
  if (t > ahora + 5 * 60_000) return `La hora de ${cual} no puede ser futura. Revise la fecha y la hora.`;
  if (t < ahora - 15 * 86_400_000) return `La hora de ${cual} es de hace más de 15 días. Revise la fecha.`;
  if (entradaIso && t < Date.parse(entradaIso)) return 'La salida no puede ser anterior a la entrada.';
  return null;
}

/** Ningún camión lleva más de seis veces su propio peso: es un saldo cargado con una tara inventada. */
export const taraImposible = (bruto: number, tara: number): boolean => tara > 0 && tara < bruto && bruto - tara > 6 * tara;

/** ¿Falta la foto de la boleta? Solo en las que se registraron con estos controles. */
export const faltaFotoBoleta = (r: { pide_boleta?: boolean | null; foto_boleta?: string | null; estado?: string | null; anulada_en?: string | null }): boolean =>
  !!r.pide_boleta && !r.foto_boleta && r.estado === 'cerrada' && !r.anulada_en;
