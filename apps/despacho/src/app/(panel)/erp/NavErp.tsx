'use client';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { ERP_GRUPOS } from '@/lib/menu';

/** La pantalla del ERP que corresponde a la ruta: la de ruta más larga que la contiene (/erp es solo «Deudas y saldos»). */
function pantallaActiva(ruta: string): string | null {
  let mejor: string | null = null;
  for (const g of ERP_GRUPOS) {
    for (const e of g.enlaces) {
      const coincide = e.href === '/erp' ? ruta === '/erp' : ruta === e.href || ruta.startsWith(`${e.href}/`);
      if (coincide && (!mejor || e.href.length > mejor.length)) mejor = e.href;
    }
  }
  return mejor;
}

/**
 * Pestañas del ERP (menú C, aprobado 2026-12-16): arriba los grupos (Bandeja, Por pagar, Por cobrar, Caja y bancos,
 * Terceros) y debajo las pantallas del grupo abierto. Reemplaza al menú lateral propio, que repetía el menú principal.
 * Los nombres salen de lib/menu.ts (ERP_GRUPOS), los mismos del buscador Ctrl K.
 */
export default function NavErp() {
  const ruta = usePathname() ?? '';
  const activa = pantallaActiva(ruta);
  const grupoActivo = ERP_GRUPOS.find((g) => g.enlaces.some((e) => e.href === activa)) ?? ERP_GRUPOS[0];
  if (!grupoActivo) return null;
  return (
    <nav className="erp-nav" aria-label="Secciones del ERP">
      <div className="erp-pestanas">
        {ERP_GRUPOS.map((g) => (
          <Link key={g.titulo} href={g.enlaces[0]?.href ?? '/erp'} aria-current={g === grupoActivo ? 'true' : undefined}>{g.titulo}</Link>
        ))}
      </div>
      {grupoActivo.enlaces.length > 1 && (
        <div className="erp-subpestanas" aria-label={grupoActivo.titulo}>
          {grupoActivo.enlaces.map((e) => (
            <Link key={e.href} href={e.href} aria-current={e.href === activa ? 'page' : undefined}>{e.texto}</Link>
          ))}
        </div>
      )}
    </nav>
  );
}
