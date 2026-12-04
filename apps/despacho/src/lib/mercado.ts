// Precios → Mercado (M1): estado de la lectura semanal de la SUNAT, sin dependencias (pantalla y pruebas).

/** Lo que devuelve la función estado_mercado() de Supabase. */
export interface EstadoMercado {
  ultima_lectura: { leido_en: string; ok: boolean; archivo: string | null; mensaje: string | null } | null;
  ultima_lectura_ok: string | null;
  /** Semana del último archivo leído bien, «DDDDMMAA» (ej. 23291126 = 23 al 29/11/26). */
  ultima_semana: string | null;
  declaraciones: number;
  desde: string | null;
  hasta: string | null;
  alerta: boolean;
}

export function leerEstadoMercado(d: unknown): EstadoMercado | null {
  if (!d || typeof d !== 'object') return null;
  const e = d as Record<string, unknown>;
  const ul = e.ultima_lectura as Record<string, unknown> | null | undefined;
  return {
    ultima_lectura: ul ? {
      leido_en: String(ul.leido_en ?? ''),
      ok: ul.ok === true,
      archivo: (ul.archivo as string | null) ?? null,
      mensaje: (ul.mensaje as string | null) ?? null,
    } : null,
    ultima_lectura_ok: (e.ultima_lectura_ok as string | null) ?? null,
    ultima_semana: (e.ultima_semana as string | null) ?? null,
    declaraciones: Number(e.declaraciones ?? 0) || 0,
    desde: (e.desde as string | null) ?? null,
    hasta: (e.hasta as string | null) ?? null,
    alerta: e.alerta === true,
  };
}

/** «23291126» → «23 al 29/11/2026». */
export function textoSemana(s: string | null): string {
  if (!s || !/^\d{8}$/.test(s)) return '';
  return `${s.slice(0, 2)} al ${s.slice(2, 4)}/${s.slice(4, 6)}/20${s.slice(6, 8)}`;
}

/** Texto del aviso, o null si no hay que avisar. */
export function textoAvisoMercado(e: EstadoMercado | null): { titulo: string; detalle: string } | null {
  if (!e?.alerta) return null;
  const ult = e.ultima_semana ? ` La última semana guardada es la del ${textoSemana(e.ultima_semana)}.` : '';
  if (e.ultima_lectura && !e.ultima_lectura.ok) {
    const motivo = e.ultima_lectura.mensaje ? ` (${e.ultima_lectura.mensaje})` : '';
    return { titulo: 'Falló la lectura de importaciones de la SUNAT', detalle: `La última lectura no se completó${motivo}. Se reintenta sola el próximo martes.${ult}` };
  }
  return { titulo: 'No hay datos nuevos de la SUNAT', detalle: `Hace más de una semana que no entra un archivo semanal nuevo: la SUNAT no lo publicó o la lectura no corrió.${ult}` };
}
