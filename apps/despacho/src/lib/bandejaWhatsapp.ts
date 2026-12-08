/** Bandeja de WhatsApp (escritorio): cálculos de horario y grupos que usa la pantalla. Sin acceso a la base. */
/** Igual que tramosDe de lib/whatsapp (copia para no depender de él en las pruebas). */
function tramosDe(dato: unknown): [string, string][] {
  if (!Array.isArray(dato) || dato.length === 0) return [];
  if (typeof dato[0] === 'string') return dato.length >= 2 ? [[String(dato[0]), String(dato[1])]] : [];
  return dato.filter((t): t is [string, string] => Array.isArray(t) && t.length >= 2).map((t) => [String(t[0]), String(t[1])]);
}

const OFFSET_MS = 4 * 3600_000; // La Paz: UTC-4 todo el año.
const aMinutos = (h: string) => { const [a, b] = h.split(':'); return Number(a) * 60 + Number(b ?? 0); };
const textoHora = (min: number) => `${Math.floor(min / 60)}:${String(min % 60).padStart(2, '0')}`;

/** Día ISO (1 = lunes) y minutos del día en La Paz. */
export function relojLaPaz(ms: number): { dia: number; minuto: number; inicioDiaMs: number } {
  const d = new Date(ms - OFFSET_MS);
  const dia = ((d.getUTCDay() + 6) % 7) + 1;
  const minuto = d.getUTCHours() * 60 + d.getUTCMinutes();
  const inicioDiaMs = Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()) + OFFSET_MS;
  return { dia, minuto, inicioDiaMs };
}

const tramosDelDia = (horario: Record<string, unknown> | null | undefined, dia: number) =>
  tramosDe(horario?.[String(dia)]).map(([a, b]) => [aMinutos(a), aMinutos(b)] as const).filter(([a, b]) => b > a).sort((x, y) => x[0] - y[0]);

/** Hora en que cierra el tramo abierto ahora («18:00»), o null si está cerrado. */
export function cierraA(horario: Record<string, unknown> | null | undefined, ahoraMs: number): string | null {
  const { dia, minuto } = relojLaPaz(ahoraMs);
  const t = tramosDelDia(horario, dia).find(([a, b]) => minuto >= a && minuto < b);
  return t ? textoHora(t[1]) : null;
}

/** Minutos laborales de HOY entre «desde» y «ahora» (lo que ya contó otro día no entra). */
export function minutosLaboralesHoy(horario: Record<string, unknown> | null | undefined, desdeMs: number, ahoraMs: number): number {
  const { dia, inicioDiaMs } = relojLaPaz(ahoraMs);
  let total = 0;
  for (const [a, b] of tramosDelDia(horario, dia)) {
    const ini = Math.max(desdeMs, inicioDiaMs + a * 60_000);
    const fin = Math.min(ahoraMs, inicioDiaMs + b * 60_000);
    if (fin > ini) total += (fin - ini) / 60_000;
  }
  return Math.floor(total);
}

/** «7:00»: la misma hora en Perú (una hora menos que La Paz). */
export function horaPeru(iso: string): string {
  return textoHora(relojLaPaz(Date.parse(iso) - 3600_000).minuto);
}

/** Grupos del orden sugerido y de los filtros de la lista, a partir de la intención del análisis. */
export type GrupoIA = 'cotizar' | 'envio' | 'reclamo' | 'producto';
export const GRUPOS_IA: { id: GrupoIA; intenciones: string[]; filtro: string; uno: string; varios: string; ayuda: string }[] = [
  { id: 'cotizar', intenciones: ['cotizar', 'pedido'], filtro: 'Quieren cotizar', uno: 'quiere cotizar', varios: 'quieren cotizar', ayuda: 'Con producto y destino: «Cotizar con estos datos»' },
  { id: 'envio', intenciones: ['consulta_envio', 'consulta_pago'], filtro: 'Envío o pago', uno: 'consulta de envío o pago', varios: 'consultas de envío o pago', ayuda: 'Clientes con pedido activo: responder con el estado del camión' },
  { id: 'reclamo', intenciones: ['reclamo'], filtro: 'Reclamos', uno: 'reclamo', varios: 'reclamos', ayuda: 'Leer con calma y responder hoy' },
  { id: 'producto', intenciones: ['informacion', 'documentos'], filtro: 'Consulta de producto', uno: 'consulta de producto', varios: 'consultas de producto', ayuda: 'Pregunta por ficha técnica, documentos o disponibilidad' },
];
export const grupoDeIntencion = (i: string | null | undefined): GrupoIA | null => GRUPOS_IA.find((g) => i && g.intenciones.includes(i))?.id ?? null;
export const esGrupoIA = (v: string | undefined): v is GrupoIA => GRUPOS_IA.some((g) => g.id === v);

/**
 * Orden de la lista (una sola regla, pedida por Ronald):
 * - Arriba y fijas: urgentes y vencidas (pasaron el aviso con el local abierto).
 * - «Por atender», «Mías» y «Sin asignar» (modo «espera»): la que más espera, primero
 *   (más minutos laborales; a igual tiempo, la que empezó a esperar antes).
 * - «Todas», «Archivo» y la búsqueda (modo «llegada»): lo último que llegó, arriba.
 */
export interface FilaOrden {
  pendiente_desde: string | null; ultimo_entrante_en: string | null; ultimo_saliente_en: string | null; creado_en: string;
  minutos: number; urgente: boolean; vencida: boolean;
}
const ms = (iso: string | null | undefined) => (iso ? Date.parse(iso) || 0 : 0);
export function compararFilas(modo: 'espera' | 'llegada') {
  return (a: FilaOrden, b: FilaOrden): number => {
    if (a.urgente !== b.urgente) return a.urgente ? -1 : 1;
    if (a.vencida !== b.vencida) return a.vencida ? -1 : 1;
    if (modo === 'espera') {
      if (!!a.pendiente_desde !== !!b.pendiente_desde) return a.pendiente_desde ? -1 : 1;
      if (a.minutos !== b.minutos) return b.minutos - a.minutos;
      if (a.pendiente_desde && b.pendiente_desde) return ms(a.pendiente_desde) - ms(b.pendiente_desde);
    }
    const llegada = (f: FilaOrden) => ms(f.ultimo_entrante_en) || Math.max(ms(f.ultimo_saliente_en), ms(f.creado_en));
    return llegada(b) - llegada(a);
  };
}

/**
 * Bandeja v3 · una sola escala de espera (documento «Reglas del negocio y de pantallas», WhatsApp – Bandeja):
 * hasta 15 min sin color, de 15 min a 1 h ámbar, más de 1 h rojo. La usan la lista, las cifras y los avisos.
 * A la hora sin respuesta del dueño, la conversación queda «Sin dueño».
 */
export const ESPERA_AMBAR_MIN = 15;
export const SIN_DUENO_MIN = 60;
export type ColorEspera = 'ninguno' | 'ambar' | 'rojo';
export function colorEspera(minutos: number | null | undefined): ColorEspera {
  if (minutos == null || !Number.isFinite(minutos)) return 'ninguno';
  return minutos >= SIN_DUENO_MIN ? 'rojo' : minutos >= ESPERA_AMBAR_MIN ? 'ambar' : 'ninguno';
}

/** Chat de prueba: unido a un cliente cuyo nombre empieza con «PRUEBA» (p. ej. «PRUEBA WhatsApp (no usar)»). */
export const esChatPrueba = (nombreCliente: string | null | undefined) => /^\s*prueba\b/i.test(nombreCliente ?? '');

/**
 * Dueño que muestra cada fila: «Tuya», el nombre o «Sin dueño».
 * Sin dueño = nadie asignado, o el dueño no respondió en 1 h (minutos laborales). Una pausada (llegó con el local cerrado) no.
 */
export function esSinDueno(f: { asignado_a: string | null; minutos: number; pausada: boolean }): boolean {
  if (f.pausada) return false;
  return !f.asignado_a || f.minutos >= SIN_DUENO_MIN;
}

/** «480.9 del sábado» → minutos enteros: nunca se muestran decimales de minuto. */
export const minutosEnteros = (n: number) => Math.max(0, Math.round(n));
