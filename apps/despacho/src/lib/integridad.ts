/** F0-D · casos de integridad entre módulos (función integridad_operaciones). Solo diagnóstico: nada se corrige desde aquí. */
export interface CasoIntegridad {
  regla: string; modulo: string; cruce: string; gravedad: 'alta' | 'media'; titulo: string;
  referencia: string; detalle: string; propuesta: string; desde: string | null; enlace: string;
}
export interface GrupoIntegridad { regla: string; modulo: string; cruce: string; gravedad: 'alta' | 'media'; titulo: string; propuestas: string[]; casos: CasoIntegridad[] }

export const MODULOS_INTEGRIDAD = ['Comercial', 'Compras', 'Producción', 'Almacén', 'Báscula', 'Portería', 'Despacho', 'Rastreo', 'Finanzas'] as const;

/** Un grupo por regla: primero las de gravedad alta y, dentro de cada gravedad, en el orden del recorrido del pedido. */
export function agruparIntegridad(casos: CasoIntegridad[], filtro: { modulo?: string; regla?: string } = {}): GrupoIntegridad[] {
  const grupos = new Map<string, GrupoIntegridad>();
  for (const c of casos) {
    if (filtro.modulo && c.modulo !== filtro.modulo && c.cruce !== filtro.modulo) continue;
    if (filtro.regla && c.regla !== filtro.regla) continue;
    const g = grupos.get(c.regla) ?? { regla: c.regla, modulo: c.modulo, cruce: c.cruce, gravedad: c.gravedad, titulo: c.titulo, propuestas: [], casos: [] };
    if (!g.propuestas.includes(c.propuesta)) g.propuestas.push(c.propuesta);
    g.casos.push(c);
    grupos.set(c.regla, g);
  }
  const lugar = (m: string) => { const i = (MODULOS_INTEGRIDAD as readonly string[]).indexOf(m); return i < 0 ? 99 : i; };
  return [...grupos.values()].sort((a, b) =>
    Number(b.gravedad === 'alta') - Number(a.gravedad === 'alta') || lugar(a.modulo) - lugar(b.modulo) || a.regla.localeCompare(b.regla));
}
