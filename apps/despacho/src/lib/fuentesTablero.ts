/**
 * Fuentes del Tablero en vivo (F0-A): qué consulta falló y de cuándo es su último dato bueno.
 * Una fuente que falla no se muestra como «sin novedades»: se conserva lo último leído y se avisa.
 */
export type FuenteTablero = 'camiones' | 'desvios' | 'bloqueos' | 'rutas' | 'llegada' | 'estelas' | 'seguimiento';

export const NOMBRE_FUENTE: Record<FuenteTablero, string> = {
  camiones: 'los camiones en viaje', desvios: 'los desvíos de ruta', bloqueos: 'los bloqueos de ruta', rutas: 'las rutas y su avance',
  llegada: 'la llegada estimada', estelas: 'el recorrido reciente',
  seguimiento: 'el seguimiento de los camiones',
};

/** Hora ISO del último dato bueno (null si nunca se leyó) y si la última lectura falló. */
export type EstadoFuentes = Partial<Record<FuenteTablero, { falla: boolean; leida: string | null }>>;

/** Anota el resultado de una lectura: `true` = salió bien. Conserva la hora del último dato bueno cuando falla. */
export function anotarFuentes(previas: EstadoFuentes, resultado: Partial<Record<FuenteTablero, boolean>>, ahora: string): EstadoFuentes {
  const nuevas = { ...previas };
  for (const [f, bien] of Object.entries(resultado) as [FuenteTablero, boolean][]) {
    nuevas[f] = bien ? { falla: false, leida: ahora } : { falla: true, leida: previas[f]?.leida ?? null };
  }
  return nuevas;
}

/** «los bloqueos de ruta (último dato 14:05) y la llegada estimada (sin dato)», o null si todo se leyó. */
export function textoFallas(fuentes: EstadoFuentes, hora: (iso: string) => string): string | null {
  const partes = (Object.keys(NOMBRE_FUENTE) as FuenteTablero[]).filter((f) => fuentes[f]?.falla)
    .map((f) => `${NOMBRE_FUENTE[f]} (${fuentes[f]!.leida ? `último dato ${hora(fuentes[f]!.leida!)}` : 'sin dato'})`);
  if (partes.length === 0) return null;
  return partes.length === 1 ? partes[0]! : `${partes.slice(0, -1).join(', ')} y ${partes.at(-1)}`;
}
