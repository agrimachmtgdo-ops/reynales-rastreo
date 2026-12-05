/** T3a: conteo físico semanal de silos (lo calcula la base en conteo_silos). */
export type EstadoConteo = 'ok' | 'por_aprobar' | 'recontar' | 'aprobado';

export interface LoteSilo { id: string; codigo: string; fecha: string; saldo_kg: number; estado: string }
export interface ConteoSilo {
  id: string; kg_sistema: number; kg_contado: number; diferencia_kg: number; diferencia_pct: number | null; estado: EstadoConteo;
  jefe: string | null; contado_por: string | null; contado_en: string; nota: string | null;
  aprobado_por: string | null; aprobado_en: string | null; motivo: string | null; recontar_nota: string | null;
}
export interface SiloConteo {
  id: string; codigo: string; nombre: string | null; tipo: string; producto: string | null;
  saldo_kg: number; lotes: LoteSilo[]; conteo: ConteoSilo | null;
}
export interface ConteoSemana {
  semana: string; hasta: string; tolerancia_pct: number; silos: SiloConteo[];
  total: number; contados: number; por_aprobar: number; ajuste_kg: number;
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
