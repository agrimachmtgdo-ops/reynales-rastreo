import Link from 'next/link';

const PESTANAS = [
  { clave: 'deudas', href: '/erp', texto: 'Deudas' },
  { clave: 'firmas', href: '/erp/firmas', texto: 'Por aprobar' },
  { clave: 'soya', href: '/erp/soya', texto: 'Soya por lote' },
  { clave: 'compras', href: '/erp/compras', texto: 'Compras' },
  { clave: 'fletes', href: '/erp/fletes', texto: 'Fletes' },
  { clave: 'estiba', href: '/erp/estiba', texto: 'Estiba' },
  { clave: 'pagos', href: '/erp/pagos', texto: 'Anticipos y pagos' },
  { clave: 'ventas', href: '/erp/ventas', texto: 'Ventas y facturas' },
  { clave: 'cobros', href: '/erp/cobros', texto: 'Cobros' },
  { clave: 'despacho', href: '/erp/despacho', texto: 'Control de despacho' },
  { clave: 'terceros', href: '/erp/terceros', texto: 'Terceros' },
] as const;

export type PestanaErp = (typeof PESTANAS)[number]['clave'];

/** Pestañas del módulo ERP (fase 1: compras y deudas; fase 2: ventas y cobros). */
export default function PestanasErp({ activa }: { activa: PestanaErp }) {
  return (
    <nav className="pestanas-pedidos" aria-label="Secciones del ERP">
      {PESTANAS.map((p) => (
        <Link key={p.clave} href={p.href} aria-current={activa === p.clave ? 'page' : undefined}>{p.texto}</Link>
      ))}
    </nav>
  );
}

/** Mensaje de la última acción (?ok= o ?error=). */
export function Resultado({ ok, error }: { ok?: string; error?: string }) {
  if (error) return <div className="mensaje-error" role="alert">{error}</div>;
  if (ok) return <div className="mensaje-ok" role="status">{ok}</div>;
  return null;
}

export function SinAcceso({ titulo }: { titulo: string }) {
  return (
    <section className="tarjeta">
      <h1>{titulo}</h1>
      <p>Esta parte del ERP la ven los usuarios con un cargo asignado por el Gerente General.</p>
      <Link href="/">Volver al tablero</Link>
    </section>
  );
}

export function FaltaMigracion({ titulo, fase = 1 }: { titulo: string; fase?: 1 | 2 }) {
  const archivo = fase === 2 ? '20280304000100_erp_fase2_ventas_cobros.sql' : '20280303000100_erp_fase1_compras_deudas.sql';
  return (
    <section className="tarjeta">
      <h1>{titulo}</h1>
      <div className="mensaje-error">Falta aplicar en Supabase la migración del ERP fase {fase} ({archivo}).</div>
    </section>
  );
}
