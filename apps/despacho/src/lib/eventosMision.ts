/** Historial de eventos de una misión, camión por camión (F0-A): uno muy activo no tapa a los demás. */
export const EVENTOS_POR_CAMION = 6;
export const EVENTOS_POR_PAGINA = 50;
/** Tipos que piden atención: su último caso se muestra aunque ya no esté entre los eventos recientes. */
export const TIPOS_ALERTA = ['emergencia', 'incidencia'];

/** Página pedida y total de páginas, siempre dentro de lo que existe. */
export function paginaEventos(pedida: string | undefined, total: number, porPagina = EVENTOS_POR_PAGINA): { pagina: number; paginas: number; desde: number; hasta: number } {
  const paginas = Math.max(1, Math.ceil(total / porPagina));
  const n = Math.floor(Number(pedida));
  const pagina = Math.min(paginas, Math.max(1, Number.isFinite(n) ? n : 1));
  return { pagina, paginas, desde: (pagina - 1) * porPagina, hasta: pagina * porPagina - 1 };
}
