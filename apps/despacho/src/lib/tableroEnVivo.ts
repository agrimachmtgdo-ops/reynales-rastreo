import type { Etapa } from '@reynales/shared';
import type { AsignacionEnVivo } from '@/lib/tipos';

/** Etapas con las que el camión sale del tablero. */
export const ETAPAS_FINALES: Etapa[] = ['entregado', 'cancelado'];

/** Filtro del tiempo real de Supabase: solo camiones en viaje (no escucha los viajes ya cerrados). */
export function filtroEnViaje(etapas: readonly Etapa[]): string {
  return `etapa=in.(${etapas.filter((e) => !ETAPAS_FINALES.includes(e)).join(',')})`;
}
/** Filtro para enterarse de que un camión terminó o se canceló (para sacarlo del tablero). */
export const FILTRO_CERRADOS = `etapa=in.(${ETAPAS_FINALES.join(',')})`;

/** Campos que llegan con cada posición o reporte del teléfono y se aplican sin volver a consultar la fila. */
const CAMPOS_DIRECTOS = [
  'detenido_desde', 'desvio_desde', 'demora_motivo', 'demora_desde', 'demora_hasta', 'bloqueo_id',
  'tel_version', 'tel_bateria', 'tel_cargando', 'tel_gps', 'tel_permiso', 'tel_estado_en', 'tel_lote_puntos',
  'tel_lote_desde', 'tel_pendientes', 'tel_ahorro', 'tel_datos',
] as const;

export type CambioTablero = Partial<AsignacionEnVivo> & { id?: string };

/**
 * Qué hacer con un cambio de un camión que llegó por tiempo real, según lo que el tablero muestra ahora:
 * - «quitar»: terminó, se canceló o se borró → sale del tablero sin consultar nada.
 * - «aplicar»: misma etapa y sin emergencia nueva → se aplica la posición y el estado del teléfono.
 * - «ignorar»: un aviso más viejo que lo que ya se ve.
 * - «consultar»: camión nuevo, cambio de etapa o de emergencia → se pide la fila completa.
 */
export function decidirCambio(actuales: AsignacionEnVivo[], nueva: CambioTablero, borrado = false): 'quitar' | 'aplicar' | 'ignorar' | 'consultar' {
  if (borrado || (nueva.etapa && ETAPAS_FINALES.includes(nueva.etapa))) return 'quitar';
  const actual = actuales.find((a) => a.id === nueva.id);
  if (!actual || !nueva.etapa || nueva.etapa !== actual.etapa) return 'consultar';
  if ((nueva.emergencia_en ?? null) !== (actual.emergencia_en ?? null)) return 'consultar';
  if (actual.ultima_senal && nueva.ultima_senal && nueva.ultima_senal < actual.ultima_senal) return 'ignorar';
  return 'aplicar';
}

/** Aplica al camión la posición y los campos que llegan directo en el aviso. */
export function aplicarCambio(previas: AsignacionEnVivo[], nueva: CambioTablero): AsignacionEnVivo[] {
  return previas.map((a) => {
    if (a.id !== nueva.id) return a;
    if (a.ultima_senal && nueva.ultima_senal && nueva.ultima_senal < a.ultima_senal) return a;
    const fila: AsignacionEnVivo = {
      ...a,
      ultima_lat: nueva.ultima_lat ?? a.ultima_lat,
      ultima_lon: nueva.ultima_lon ?? a.ultima_lon,
      ultima_velocidad_kmh: nueva.ultima_velocidad_kmh ?? a.ultima_velocidad_kmh,
      ultima_senal: nueva.ultima_senal ?? a.ultima_senal,
    };
    const destino = fila as unknown as Record<string, unknown>;
    const origen = nueva as unknown as Record<string, unknown>;
    for (const c of CAMPOS_DIRECTOS) if (origen[c] !== undefined) destino[c] = origen[c];
    return fila;
  });
}
