'use client';
import Link from 'next/link';
import { usePathname } from 'next/navigation';

const GRUPOS = [
  { titulo: 'Bandeja', items: [['/erp/firmas', 'Por aprobar'], ['/erp', 'Deudas y saldos']] },
  { titulo: 'Por pagar', items: [['/erp/soya', 'Soya por lote'], ['/erp/compras', 'Compras'], ['/erp/fletes', 'Fletes'], ['/erp/estiba', 'Estiba'], ['/erp/pagos', 'Pagos y anticipos']] },
  { titulo: 'Por cobrar', items: [['/erp/ventas', 'Ventas y facturas'], ['/erp/cobros', 'Cobros'], ['/erp/despacho', 'Control de despacho']] },
  { titulo: 'Caja y bancos', items: [['/erp/propuestas', 'Propuesta de pagos'], ['/erp/cuentas', 'Cuentas y movimientos'], ['/erp/caja-chica', 'Caja chica'], ['/erp/conciliacion', 'Conciliación']] },
  { titulo: 'Catálogos', items: [['/erp/terceros', 'Terceros']] },
] as const;

/** Menú del ERP. La opción activa se marca con fondo verde suave (antes el filtro activo no se veía). */
export default function NavErp() {
  const ruta = usePathname() ?? '';
  const activa = (href: string) => (href === '/erp' ? ruta === '/erp' : ruta === href || ruta.startsWith(`${href}/`));
  return (
    <nav className="erp-nav" aria-label="Secciones del ERP">
      {GRUPOS.map((g) => (
        <div key={g.titulo} className="erp-nav-grupo">
          <span className="erp-nav-titulo">{g.titulo}</span>
          {g.items.map(([href, texto]) => (
            <Link key={href} href={href} aria-current={activa(href) ? 'page' : undefined}>{texto}</Link>
          ))}
        </div>
      ))}
    </nav>
  );
}
