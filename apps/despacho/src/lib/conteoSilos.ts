/** T3a: conteo físico semanal de silos (lo calcula la base en conteo_silos). */
export type EstadoConteo = 'ok' | 'por_aprobar' | 'recontar' | 'aprobado';

export interface LoteSilo { id: string; codigo: string; fecha: string; saldo_kg: number; estado: string }
export interface ConteoSilo {
  id: string; kg_sistema: number; kg_contado: number; diferencia_kg: number; diferencia_pct: number | null; estado: EstadoConteo;
  jefe: string | null; contado_por: string | null; contado_en: string; nota: string | null;
  aprobado_por: string | null; aprobado_en: string | null; motivo: string | null; recontar_nota: string | null;
  /** E2: altura medida (m) y medida aproximada que solo se anota. Faltan con la base de antes de E2. */
  altura_m?: number | null; solo_anotar?: boolean;
  /** Harina: hora en que se midió y, si el ajuste espera aprobación, el turno que falta para compararlo bien. */
  medido_en?: string | null; turno_pendiente?: TurnoPendiente | null;
}
/** Turno sin cerrar (abierto) o sin cargar que deja incompleto el saldo de los silos de harina. */
export interface TurnoPendiente { abierto: boolean; texto: string }
/** E2: fila de la tabla de equivalencia del silo. */
export interface FilaAltura { altura_m: number; kg: number }
/** E2: lo que pasó por el silo desde el último cierre de lote (resumen_cierre_lote). */
export interface DesdeCierre {
  desde: string | null; recibido_kg: number; recepciones: number; salida_kg: number; ajustes_kg: number; otros_kg: number;
  saldo_kg: number; lotes_no_granel: number;
}
export interface UltimoCierre {
  id: string; hasta: string; diferencia_kg: number; diferencia_pct: number | null; recibido_kg: number; motivo: string; registrado_por: string | null;
}
export interface SiloConteo {
  id: string; codigo: string; nombre: string | null; tipo: string; producto: string | null;
  saldo_kg: number; lotes: LoteSilo[]; conteo: ConteoSilo | null;
  /** Silo de harina sin contar, visto por quien puede contarlo: la base no manda ningún saldo (saldo_kg llega null). */
  a_ciegas?: boolean;
  capacidad_kg?: number | null; tabla?: FilaAltura[]; desde_cierre?: DesdeCierre; ultimo_cierre?: UltimoCierre | null;
  /** Margen del silo (%): los silos de harina aceptan 5 %; el resto, el general de la semana. */
  tolerancia_pct?: number;
  /** Silo de harina: su ajuste lo aprueba gerencia. */
  es_harina?: boolean; turno_pendiente?: TurnoPendiente | null;
  /** Se vació después de contarlo y volvió a tener harina: hay que contarlo otra vez. */
  vaciado_en?: string | null;
}
export interface ConteoSemana {
  semana: string; hasta: string; tolerancia_pct: number; silos: SiloConteo[];
  total: number; contados: number; por_aprobar: number; ajuste_kg: number;
  /** E2: kg ajustados por cierres de lote de la semana (ya incluidos en ajuste_kg) y cuántos cierres hubo. */
  cierre_kg?: number; cierres?: number;
}

export const ESTADO_CONTEO: Record<EstadoConteo | 'sin_contar', { texto: string; clase: string }> = {
  sin_contar: { texto: 'Sin contar', clase: 'oro' },
  ok: { texto: 'Al día', clase: 'verde' },
  por_aprobar: { texto: 'Ajuste por aprobar', clase: 'rojo' },
  recontar: { texto: 'Recontar', clase: 'oro' },
  aprobado: { texto: 'Ajuste aprobado', clase: 'verde' },
};

export const estadoSilo = (s: Pick<SiloConteo, 'conteo'>): EstadoConteo | 'sin_contar' => s.conteo?.estado ?? 'sin_contar';

/** «−2,3 %» con signo; «—» sin dato. */
export function pctConSigno(n: number | null | undefined): string {
  if (n == null) return '—';
  const v = Number(n);
  const t = Math.abs(v).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
  return `${v > 0 ? '+' : v < 0 ? '−' : ''}${t} %`;
}

/** «−2.200 kg» con signo. */
export function kgConSigno(n: number | null | undefined): string {
  if (n == null) return '—';
  const v = Math.round(Number(n));
  return `${v > 0 ? '+' : v < 0 ? '−' : ''}${Math.abs(v).toLocaleString('es-BO')} kg`;
}

/** Diferencia en % como la calcula la base (null si el sistema está en 0). */
export function diferenciaPct(sistemaKg: number, contadoKg: number): number | null {
  if (sistemaKg <= 0) return null;
  return Math.round(((contadoKg - sistemaKg) / sistemaKg) * 10000) / 100;
}

/** ¿El conteo queda dentro de la tolerancia (sin ajuste)? */
export function dentroDeTolerancia(sistemaKg: number, contadoKg: number, toleranciaPct = 0.5): boolean {
  if (contadoKg === sistemaKg) return true;
  const p = diferenciaPct(sistemaKg, contadoKg);
  return p != null && Math.abs(p) <= toleranciaPct;
}

/**
 * Vista previa del reparto del ajuste, igual que aprobar_ajuste_silo: si falta, se descuenta de los lotes con saldo
 * del más nuevo al más antiguo; si sobra, entra todo al lote más nuevo. Los lotes llegan ya ordenados (más nuevo primero).
 */
export function repartoAjuste(lotes: Pick<LoteSilo, 'id' | 'codigo' | 'saldo_kg'>[], diferenciaKg: number): { id: string; codigo: string; kg: number }[] {
  if (!diferenciaKg || !lotes.length) return [];
  if (diferenciaKg > 0) return [{ id: lotes[0]!.id, codigo: lotes[0]!.codigo, kg: diferenciaKg }];
  const r: { id: string; codigo: string; kg: number }[] = [];
  let resto = diferenciaKg;
  for (const l of lotes) {
    if (resto >= 0) break;
    const kg = Math.max(resto, -Number(l.saldo_kg));
    if (kg === 0) continue;
    r.push({ id: l.id, codigo: l.codigo, kg });
    resto -= kg;
  }
  return r;
}

/** «Semana 49 · 30/11 al 6/12» */
export function textoSemanaConteo(lunes: string): string {
  const d = new Date(`${lunes}T12:00:00Z`);
  const jueves = new Date(d.getTime() + 3 * 86_400_000);
  const enero = new Date(Date.UTC(jueves.getUTCFullYear(), 0, 1));
  const n = Math.ceil(((jueves.getTime() - enero.getTime()) / 86_400_000 + 1) / 7);
  const corta = (x: Date) => `${x.getUTCDate()}/${x.getUTCMonth() + 1}`;
  return `Semana ${n} · ${corta(d)} al ${corta(new Date(d.getTime() + 6 * 86_400_000))}`;
}

/**
 * E2: kg según la altura, igual que kg_por_altura en la base: interpolación lineal entre las dos filas más cercanas
 * (debajo de la primera fila, desde 0 m = 0 kg). null = sin tabla o la altura pasa la última fila.
 */
export function kgPorAltura(tabla: FilaAltura[] | undefined, altura: number | null): { kg: number; abajo: FilaAltura; arriba: FilaAltura } | null {
  if (!tabla?.length || altura == null || !Number.isFinite(altura) || altura < 0) return null;
  const filas = [...tabla].map((f) => ({ altura_m: Number(f.altura_m), kg: Number(f.kg) })).sort((a, b) => a.altura_m - b.altura_m);
  const cero = { altura_m: 0, kg: 0 };
  if (altura === 0) return { kg: 0, abajo: cero, arriba: cero };
  const arriba = filas.find((f) => f.altura_m >= altura);
  if (!arriba) return null;
  const abajo = [...filas].reverse().find((f) => f.altura_m < altura) ?? cero;
  if (arriba.altura_m === altura) return { kg: Math.round(arriba.kg * 10) / 10, abajo: arriba, arriba };
  const kg = abajo.kg + ((arriba.kg - abajo.kg) * (altura - abajo.altura_m)) / (arriba.altura_m - abajo.altura_m);
  return { kg: Math.round(kg * 10) / 10, abajo, arriba };
}

/** Altura escrita a mano: «4,85», «4.85» o «4,85 m». */
export function leerAltura(texto: string | null | undefined): number | null {
  const v = (texto ?? '').trim().replace(/\s*m$/i, '').replace(',', '.');
  if (!v) return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
}

/** «4,85 m» */
export const alturaTexto = (m: number) => `${Number(m).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} m`;

/**
 * E2: tabla pegada en Catálogos (desde Excel o escrita): una fila por línea, «altura kg» separadas por tabulador,
 * punto y coma o espacio. La altura acepta coma o punto decimal; los kg, punto de miles («180.000»).
 */
export function leerTablaAltura(texto: string): { filas: FilaAltura[] } | { error: string } {
  const filas: FilaAltura[] = [];
  const lineas = texto.split(/\r?\n/).map((l) => l.trim()).filter(Boolean);
  for (const [i, linea] of lineas.entries()) {
    const partes = linea.split(/\t|;|\s+/).map((x) => x.trim()).filter(Boolean);
    if (partes.length === 2 && /altura/i.test(partes[0]!) && i === 0) continue; // fila de títulos
    if (partes.length !== 2) return { error: `Fila ${i + 1} («${linea}»): escriba la altura y los kg, por ejemplo «4,80 180.000».` };
    const altura = leerAltura(partes[0]);
    const kg = leerKgTabla(partes[1]!);
    if (altura == null || altura <= 0 || altura > 60) return { error: `Fila ${i + 1}: la altura «${partes[0]}» no es válida (de 0,01 a 60 m).` };
    if (kg == null || kg < 0) return { error: `Fila ${i + 1}: los kg «${partes[1]}» no son válidos.` };
    filas.push({ altura_m: Math.round(altura * 100) / 100, kg });
  }
  return { filas };
}

/** Kg de la tabla: «180.000», «180000», «180.000,5». */
function leerKgTabla(t: string): number | null {
  const v = t.replace(/\s*kg$/i, '');
  if (/^\d{1,3}(\.\d{3})+(,\d+)?$/.test(v)) return Number(v.replace(/\./g, '').replace(',', '.'));
  if (/^\d+(,\d+)?$/.test(v)) return Number(v.replace(',', '.'));
  if (/^\d+\.\d{1,2}$/.test(v)) return Number(v);
  return null;
}

/* ── Obs. 45, 46 y 47 (registro guiado del 13/12/2026): tabla compacta del conteo, agrupada, con semáforo al escribir. ── */

export type GrupoSilo = 'harina' | 'soya' | 'galpones' | 'otros';
export const GRUPOS_SILO: { id: GrupoSilo; texto: string }[] = [
  { id: 'harina', texto: 'Harina integral' },
  { id: 'soya', texto: 'Soya en grano' },
  { id: 'galpones', texto: 'Galpones y descarte' },
  { id: 'otros', texto: 'Otros' },
];

/**
 * Grupo del silo en la tabla del conteo: los silos de producto (de una línea) son harina; los almacenes, galpones
 * y el descarte van juntos; la soya en grano aparte; lo demás en «Otros».
 */
export function grupoSilo(s: Pick<SiloConteo, 'codigo' | 'nombre' | 'tipo' | 'producto'>, deProducto = false): GrupoSilo {
  const t = [s.codigo, s.nombre, s.producto].filter(Boolean).join(' ').toLowerCase();
  if (deProducto || /harina|integral/.test(t)) return 'harina';
  if (s.tipo === 'almacen' || /galp[oó]n|descarte/.test(t)) return 'galpones';
  if (/soya|soja/.test(t)) return 'soya';
  return 'otros';
}

/** Semáforo mientras se escribe: dentro de la tolerancia (verde) o fuera (rojo, producción aprueba el ajuste). */
export function semaforoConteo(sistemaKg: number, contadoKg: number | null, toleranciaPct = 0.5): 'dentro' | 'fuera' | null {
  if (contadoKg == null || !Number.isFinite(contadoKg) || contadoKg < 0) return null;
  if (sistemaKg <= 0) return contadoKg === 0 ? 'dentro' : 'fuera';
  return dentroDeTolerancia(sistemaKg, contadoKg, toleranciaPct) ? 'dentro' : 'fuera';
}

/** Cuántos silos quedan dentro, fuera y sin contar (lo escrito ahora manda sobre lo guardado). */
export function resumenConteo(filas: { estado: EstadoConteo | 'sin_contar'; semaforo: 'dentro' | 'fuera' | null }[]): { dentro: number; fuera: number; sinContar: number } {
  let dentro = 0; let fuera = 0; let sinContar = 0;
  for (const f of filas) {
    if (f.semaforo === 'dentro') dentro += 1;
    else if (f.semaforo === 'fuera') fuera += 1;
    else if (f.estado === 'sin_contar' || f.estado === 'recontar') sinContar += 1;
    else if (f.estado === 'por_aprobar') fuera += 1;
    else dentro += 1;
  }
  return { dentro, fuera, sinContar };
}

/** Cerrar lote solo desde la fila de un silo contado en 0 esta semana (obs. 47). */
export function puedeCerrarLote(s: Pick<SiloConteo, 'conteo' | 'desde_cierre' | 'ultimo_cierre'>): boolean {
  const c = s.conteo;
  if (!s.desde_cierre || !c || c.estado === 'recontar' || Number(c.kg_contado) !== 0) return false;
  // Ya cerrado después de ese conteo: no se cierra dos veces.
  return !(s.ultimo_cierre && new Date(s.ultimo_cierre.hasta).getTime() >= new Date(c.contado_en).getTime());
}

/** ¿Quién puede aprobar el ajuste de este silo? Harina: gerencia o el administrador; los demás: producción o el administrador. */
export const apruebaConteo = (s: Pick<SiloConteo, 'es_harina'>, p: { apruebaTurnos: boolean; apruebaAjustesLote: boolean }): boolean =>
  s.es_harina ? p.apruebaAjustesLote : p.apruebaTurnos;

/** Hora de la medición escrita en la pantalla (hora de La Paz, UTC−4) → ISO; vacío → null (la base usa la hora de registro). */
export function leerMedidoEn(texto: string | null | undefined): string | null | 'mal' {
  const v = (texto ?? '').trim();
  if (!v) return null;
  return /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(v) && !Number.isNaN(Date.parse(`${v}:00-04:00`)) ? `${v}:00-04:00` : 'mal';
}

/** Diferencia de Inventario físico que espera su conteo en Silos: la fila y la jornada que la originaron. Sin cifras. */
export interface CasoInventario { fila_id: string; silo_id: string; jornada: string; corte: string; estado: string | null; conteo_id: string | null }
/** Los que todavía admiten un conteo. Lo que quedó dentro de la tolerancia o aprobado ya está resuelto. */
export const casosPorContar = (casos: CasoInventario[], silo: string) => casos.filter((c) => c.silo_id === silo && c.estado !== 'ok' && c.estado !== 'aprobado');
export const casoVinculado = (casos: CasoInventario[], conteo: string | null | undefined) => (conteo ? casos.find((c) => c.conteo_id === conteo) ?? null : null);
