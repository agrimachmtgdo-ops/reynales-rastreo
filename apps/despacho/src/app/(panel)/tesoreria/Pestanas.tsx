import Link from 'next/link';
import { PESTANAS, type PestanaTesoreria } from '@/lib/tesoreria';

/** Pestañas de Gestión · Tesorería (Libro y Por revisar tienen página propia). */
export default function PestanasTesoreria({ activa, conteos }: { activa: PestanaTesoreria; conteos: Partial<Record<PestanaTesoreria, number>> }) {
  return (
    <nav className="pestanas-pedidos" aria-label="Secciones de Tesorería">
      {PESTANAS.map((p) => (
        <Link key={p.clave} href={p.href} aria-current={activa === p.clave ? 'page' : undefined}>
          {p.texto}
          {conteos[p.clave] !== undefined && (
            <span className={`conteo-pestana teso-conteo${p.clave === 'revisar' && conteos.revisar ? ' teso-conteo-aviso' : ''}`}>{conteos[p.clave]}</span>
          )}
        </Link>
      ))}
    </nav>
  );
}
