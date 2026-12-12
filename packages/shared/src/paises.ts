/** Países de destino que acepta el sistema. «Internacional» = cualquier destino fuera de Bolivia. */
export const PAISES = { BO: 'Bolivia', PE: 'Perú', CL: 'Chile' } as const;
export type Pais = keyof typeof PAISES;
export const CODIGOS_PAIS = Object.keys(PAISES) as Pais[];

export function esPais(valor: unknown): valor is Pais {
  return typeof valor === 'string' && valor in PAISES;
}

/** Destino fuera de Bolivia: pasa por frontera y exige DEX (y CRT/MIC en el tramo 2). */
export function esInternacional(pais: string | null | undefined): boolean {
  return !!pais && pais !== 'BO';
}

/** «BO» → «Bolivia». Otros países (destino final del barco, clientes) por su nombre en español si el entorno lo conoce. */
export function nombrePais(pais: string | null | undefined): string {
  if (esPais(pais)) return PAISES[pais];
  if (!pais) return '';
  try {
    return new Intl.DisplayNames(['es'], { type: 'region' }).of(pais.toUpperCase()) ?? pais;
  } catch {
    return pais;
  }
}

/** Zona horaria con que se muestran las horas al cliente según el país de destino. */
// Las mismas zonas que zona_de_pais() en la base (20270804000100).
const ZONAS: Record<string, string> = {
  'America/Lima': 'hora de Perú',
  'America/Santiago': 'hora de Chile',
  'America/Bogota': 'hora de Colombia',
  'America/Guayaquil': 'hora de Ecuador',
  'America/Argentina/Buenos_Aires': 'hora de Argentina',
  'America/Sao_Paulo': 'hora de Brasil',
  'America/Asuncion': 'hora de Paraguay',
  'America/Montevideo': 'hora de Uruguay',
  'America/Caracas': 'hora de Venezuela',
  'America/Mexico_City': 'hora de México',
  'America/Panama': 'hora de Panamá',
};
export function nombreZonaHoraria(zona: string | null | undefined): string {
  return (zona && ZONAS[zona]) || 'hora de Bolivia';
}
