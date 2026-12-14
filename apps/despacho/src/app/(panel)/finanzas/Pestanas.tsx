import Link from 'next/link';
import { PESTANAS_FINANZAS, type PestanaFinanzas } from '@/lib/finanzas';

/** Pestañas de Finanzas (F1: Posición y Terceros; F2-F4 suman Compras, Ventas y Pagos). */
export default function PestanasFinanzas({ activa }: { activa: PestanaFinanzas }) {
  return (
    <nav className="pestanas-pedidos" aria-label="Secciones de Finanzas">
      {PESTANAS_FINANZAS.map((p) => (
        <Link key={p.clave} href={p.href} aria-current={activa === p.clave ? 'page' : undefined}>{p.texto}</Link>
      ))}
    </nav>
  );
}
