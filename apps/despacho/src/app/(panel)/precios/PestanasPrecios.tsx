import Link from 'next/link';

/** Pestañas del módulo Precios: lista, propuestas por aprobar (solo quien fija precios), cotizado frente a lista y mercado (SUNAT). */
export default function PestanasPrecios({ activa, porAprobar, edita }: {
  activa: 'lista' | 'aprobar' | 'cotizado' | 'mercado';
  porAprobar: number;
  edita: boolean;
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
    </nav>
  );
}
