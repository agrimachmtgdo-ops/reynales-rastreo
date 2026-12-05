import Link from 'next/link';

/** Pestañas de Lotes: inventario, kardex general (L2) y plantillas de análisis. */
export default function PestanasLotes({ activa }: { activa: 'inventario' | 'movimientos' }) {
  return (
    <nav className="pestanas pestanas-lotes no-imprimir" aria-label="Secciones de Lotes">
      <Link href="/lotes" className={activa === 'inventario' ? 'activa' : undefined} aria-current={activa === 'inventario' ? 'page' : undefined}>Inventario</Link>
      <Link href="/lotes/movimientos" className={activa === 'movimientos' ? 'activa' : undefined} aria-current={activa === 'movimientos' ? 'page' : undefined}>Movimientos</Link>
      <Link href="/lotes/plantillas">Plantillas de análisis</Link>
    </nav>
  );
}
