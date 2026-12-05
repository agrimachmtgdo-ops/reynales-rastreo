/**
 * Lectura de pesos escritos a mano, como en Bolivia: «45.650» o «45 650» son 45.650 kg (punto de miles),
 * y «29,6» son 29,6 t (coma decimal). Devuelven null si está vacío y NaN si no es un número.
 */
export function leerKg(texto: string): number | null {
  const v = texto.trim().replace(/\s*kg$/i, '');
  if (!v) return null;
  // Miles con punto, coma o espacio: 45.650 · 45,650 · 45 650 · 1.045.650
  if (/^\d{1,3}([.,\s]\d{3})+$/.test(v)) return Number(v.replace(/[.,\s]/g, ''));
  // Miles con punto y decimales con coma: 45.650,5
  if (/^\d{1,3}(\.\d{3})+,\d+$/.test(v)) return Number(v.replace(/\./g, '').replace(',', '.'));
  return Number(v.replace(/\s/g, '').replace(',', '.'));
}

export function leerToneladas(texto: string): number | null {
  const v = texto.trim().replace(/\s*t$/i, '');
  if (!v) return null;
  return Number(v.replace(/\s/g, '').replace(',', '.'));
}

/**
 * Configuraciones de ejes y peso bruto máximo de referencia (kg), según la Ley 441 de Bolivia
 * (control de pesos y dimensiones vehiculares, 2013, anexo III). Tolerancia legal: 3 % del bruto.
 * Se usan los límites bolivianos porque son más estrictos que los peruanos.
 */
export const CONFIGURACIONES = [
  { id: 'C2', texto: 'Camión de 2 ejes', kg: 18000 },
  { id: 'C3', texto: 'Camión de 3 ejes', kg: 25000 },
  { id: 'C4', texto: 'Camión de 4 ejes', kg: 32000 },
  { id: 'T2S2', texto: 'Tracto 2 ejes + semirremolque 2 ejes', kg: 36000 },
  { id: 'T2S3', texto: 'Tracto 2 ejes + semirremolque 3 ejes', kg: 43000 },
  { id: 'T3S2', texto: 'Tracto 3 ejes + semirremolque 2 ejes', kg: 43000 },
  { id: 'T3S3', texto: 'Tracto 3 ejes + semirremolque 3 ejes', kg: 45000 },
  { id: 'C3R2', texto: 'Camión 3 ejes + remolque 2 ejes', kg: 45000 },
  { id: 'C3R3', texto: 'Camión 3 ejes + remolque 3 ejes', kg: 45000 },
] as const;
export type Configuracion = (typeof CONFIGURACIONES)[number]['id'];
export const FUENTE_PESO_MAXIMO = 'Ley 441 de Bolivia, anexo III';
export const TOLERANCIA_PESO_LEGAL = 0.03;
export const pesoReferencia = (id: string | null | undefined) => CONFIGURACIONES.find((c) => c.id === id)?.kg ?? null;
export const textoConfiguracion = (id: string | null | undefined) => CONFIGURACIONES.find((c) => c.id === id)?.texto ?? null;

/** Datos y avisos de peso del camión en almacén: tara frente a la habitual y bruto frente al máximo (C2). */
export function controlPeso({ taraKg, brutoKg, maximoKg, habitual, ajustes }: {
  taraKg: number | null; brutoKg: number | null; maximoKg: number | null;
  habitual: { mediana: number | null; viajes: number } | null;
  ajustes: { clave: string; valor: unknown }[];
}) {
  const ajuste = (k: string, def: number) => Number(ajustes.find((a) => a.clave === k)?.valor ?? def) || def;
  const tolerancia = ajuste('tara_tolerancia_pct', 3);
  const minimos = ajuste('tara_viajes_minimos', 3);
  const kg = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
  const datos: string[] = [];
  const avisos: string[] = [];
  const med = habitual?.mediana != null ? Number(habitual.mediana) : null;
  const viajes = habitual?.viajes ?? 0;
  if (med && viajes > 0) datos.push(`Tara habitual de este camión: ${kg(med)} (${viajes} ${viajes === 1 ? 'viaje' : 'viajes'})`);
  if (maximoKg) datos.push(`Peso bruto máximo: ${kg(Number(maximoKg))}`);
  if (taraKg != null && med && viajes >= minimos) {
    const pct = Math.round(((Number(taraKg) - med) / med) * 1000) / 10;
    if (Math.abs(pct) > tolerancia) {
      avisos.push(`La tara de hoy (${kg(Number(taraKg))}) está ${String(Math.abs(pct)).replace('.', ',')} % ${pct > 0 ? 'por encima' : 'por debajo'} de la habitual. Revise si lleva algo más o si cambió el semirremolque.`);
    }
  }
  if (brutoKg != null && maximoKg && Number(brutoKg) > Number(maximoKg)) {
    const exceso = Number(brutoKg) - Number(maximoKg);
    const dentro = Number(brutoKg) <= Number(maximoKg) * (1 + TOLERANCIA_PESO_LEGAL);
    avisos.push(`Sobrepeso: el bruto (${kg(Number(brutoKg))}) pasa el máximo por ${kg(exceso)}${dentro ? ', dentro de la tolerancia legal del 3 %' : '. Fuera de la tolerancia legal del 3 %: conviene bajar carga antes de salir'}.`);
  }
  return { datos, avisos };
}
