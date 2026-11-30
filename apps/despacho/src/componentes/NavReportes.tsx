import Link from 'next/link';

export type SeccionReportes = 'resumen' | 'cartera' | 'operacion' | 'calidad' | 'tiempos' | 'documentos' | 'cumplimiento' | 'transportistas' | 'indicadores' | 'tendencia' | 'mes' | 'costos' | 'viajes';

/** Pestañas del Centro de reportes: las mismas en todas sus pantallas. */
export default function NavReportes({ activa, esComercial = false, veCostos = false }: { activa: SeccionReportes; esComercial?: boolean; veCostos?: boolean }) {
  const pestanas: { id: SeccionReportes; href: string; texto: string }[] = [
    { id: 'resumen', href: '/reportes', texto: 'Resumen' },
    { id: 'mes', href: '/reportes/mes', texto: 'Reporte del mes' },
    { id: 'tendencia', href: '/reportes/tendencia', texto: 'Tendencia' },
    { id: 'cartera', href: '/reportes/cartera', texto: 'Cartera' },
    { id: 'operacion', href: '/reportes/operacion', texto: 'Operación' },
    { id: 'cumplimiento', href: '/cumplimiento', texto: 'Cumplimiento' },
    { id: 'documentos', href: '/reportes/documentos', texto: 'Documentos' },
    ...(esComercial ? [] : [
      { id: 'transportistas' as const, href: '/cumplimiento?vista=transportistas', texto: 'Transportistas' },
      { id: 'calidad' as const, href: '/reportes/calidad', texto: 'Calidad de carga' },
      { id: 'tiempos' as const, href: '/reportes/tiempos', texto: 'Tiempos y esperas' },
    ]),
    ...(veCostos ? [{ id: 'costos' as const, href: '/reportes/costos', texto: 'Costos' }, { id: 'viajes' as const, href: '/reportes/viajes', texto: 'Viajes y costos' }] : []),
    { id: 'indicadores', href: '/reportes/indicadores', texto: 'Indicadores y metas' },
  ];
  return (
    <nav className="pestanas nav-reportes no-imprimir" aria-label="Secciones de reportes">
      {pestanas.map((p) => (
        <Link key={p.id} href={p.href} className={p.id === activa ? 'activa' : undefined} aria-current={p.id === activa ? 'page' : undefined}>
          {p.texto}
        </Link>
      ))}
    </nav>
  );
}
