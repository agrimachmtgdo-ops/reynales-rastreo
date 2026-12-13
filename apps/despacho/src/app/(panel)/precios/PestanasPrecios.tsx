import Link from 'next/link';

/**
 * Pestañas del módulo Precios: lista, propuestas por aprobar (solo quien fija precios), cotizado frente a lista, mercado (SUNAT)
 * y costo de cierre (Etapa 2B; solo administración y gerencia, puede_ver_costo_planta: hoy los mismos que fijan precios).
 */
export default function PestanasPrecios({ activa, porAprobar, edita, veCosto }: {
  activa: 'lista' | 'aprobar' | 'cotizado' | 'mercado' | 'costo';
  porAprobar: number;
  edita: boolean;
  /** Ve el costo de cierre; si no se indica, los que fijan precios (administración y gerencia). */
  veCosto?: boolean;
}) {
  const pestana = (id: typeof activa, href: string, texto: React.ReactNode) => (
    <Link href={href} aria-current={activa === id ? 'page' : undefined}>{texto}</Link>
  );
  return (
    <nav className="pestanas-pedidos pestanas-precios" aria-label="Secciones de Precios">
      {pestana('lista', '/precios', 'Lista de precios')}
      {edita && pestana('aprobar', '/precios?ver=aprobar', <>Por aprobar{porAprobar > 0 && <span className="conteo-pestana">{porAprobar}</span>}</>)}
      {pestana('cotizado', '/precios/cotizado', 'Cotizado frente a lista')}
      {pestana('mercado', '/precios/mercado', 'Mercado')}
      {(veCosto ?? edita) && pestana('costo', '/precios/costo-cierre', 'Costo de cierre')}
    </nav>
  );
}
