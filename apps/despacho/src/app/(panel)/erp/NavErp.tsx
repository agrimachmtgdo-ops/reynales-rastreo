'use client';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import type { Grupo } from '@/lib/menu';

/** La pantalla del ERP que corresponde a la ruta: la de ruta más larga que la contiene (/erp es solo «Deudas y saldos»). */
function pantallaActiva(ruta: string, grupos: Grupo[]): string | null {
  let mejor: string | null = null;
  for (const g of grupos) {
    for (const e of g.enlaces) {
      const coincide = e.href === '/erp' ? ruta === '/erp' : ruta === e.href || ruta.startsWith(`${e.href}/`);
      if (coincide && (!mejor || e.href.length > mejor.length)) mejor = e.href;
    }
  }
  return mejor;
}

/**
 * Pestañas del ERP (menú C, aprobado 2026-12-16): arriba los grupos (Bandeja, Por pagar, Por cobrar, Caja y bancos,
 * Posición y cierre, Terceros) y debajo las pantallas del grupo abierto. Plan v2: solo las que corresponden al cargo
 * del usuario (las filtra el marco del ERP con erpGruposPara); despacho ve Fletes y Control de despacho.
 */
export default function NavErp({ grupos }: { grupos: Grupo[] }) {
  const ruta = usePathname() ?? '';
  const activa = pantallaActiva(ruta, grupos);
  const grupoActivo = grupos.find((g) => g.enlaces.some((e) => e.href === activa)) ?? grupos[0];
  if (!grupoActivo) return null;
  return (
    <nav className="erp-nav" aria-label="Secciones del ERP">
      {grupos.length > 1 && (
        <div className="erp-pestanas">
          {grupos.map((g) => (
            <Link key={g.titulo} href={g.enlaces[0]?.href ?? '/erp'} aria-current={g === grupoActivo ? 'true' : undefined}>{g.titulo}</Link>
          ))}
        </div>
      )}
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
