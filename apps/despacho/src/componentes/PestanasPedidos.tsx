import Link from 'next/link';

/** Pestañas Pedidos / Cotizaciones (flujo comercial V1a). Cotizaciones solo se muestra a quien ve precios. */
export default function PestanasPedidos({ activa, abiertas }: { activa: 'pedidos' | 'cotizaciones'; abiertas?: number | null }) {
  return (
    <nav className="pestanas-pedidos" aria-label="Pedidos y cotizaciones">
      <Link href="/pedidos" aria-current={activa === 'pedidos' ? 'page' : undefined}>Pedidos</Link>
      <Link href="/pedidos/cotizaciones" aria-current={activa === 'cotizaciones' ? 'page' : undefined}>
        Cotizaciones{abiertas ? <span className="chip-abiertas">{abiertas} {abiertas === 1 ? 'abierta' : 'abiertas'}</span> : null}
      </Link>
    </nav>
  );
}
