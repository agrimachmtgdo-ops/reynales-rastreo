/** R2a (QA-R12): una sola regla de «salida» para todos los reportes. Sin dependencias de servidor. */

/** Etapas de un camión que ya dejó la fábrica o el transbordo («en ruta» o después). */
const EN_CAMINO = ['en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'];

/**
 * La salida de un camión es su primer «en ruta» o etapa posterior; si nunca marcó «en ruta»
 * (chofer sin app, cierre manual), su «cargado». Misma regla que public.salida_camion.
 */
export function salidaDeEventos(eventos: { etapa: string; ocurrido_en: string }[]): string | null {
  const min = (lista: string[]) => [...lista].sort((x, y) => Date.parse(x) - Date.parse(y))[0] ?? null;
  return min(eventos.filter((e) => EN_CAMINO.includes(e.etapa)).map((e) => e.ocurrido_en))
    ?? min(eventos.filter((e) => e.etapa === 'cargado').map((e) => e.ocurrido_en));
}
