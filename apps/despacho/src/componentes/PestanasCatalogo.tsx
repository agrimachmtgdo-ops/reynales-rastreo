import Link from 'next/link';

export type PestanaCatalogo = 'clientes' | 'transportistas' | 'conductores' | 'vehiculos' | 'ubicaciones' | 'productos' | 'rutas' | 'politica' | 'tarifas';
type Pestana = { id: PestanaCatalogo; titulo: string; href: string };

/** Pestañas agrupadas por tema: lo comercial, el transporte y los lugares. */
const GRUPOS: { titulo: string; pestanas: Pestana[] }[] = [
  {
    titulo: 'Comercial',
    pestanas: [
      { id: 'clientes', titulo: 'Clientes', href: '/catalogos?pestana=clientes' },
      { id: 'productos', titulo: 'Productos', href: '/catalogos?pestana=productos' },
    ],
  },
  {
    titulo: 'Transporte',
    pestanas: [
      { id: 'transportistas', titulo: 'Transportistas', href: '/catalogos?pestana=transportistas' },
      { id: 'conductores', titulo: 'Choferes', href: '/catalogos?pestana=conductores' },
      { id: 'vehiculos', titulo: 'Vehículos', href: '/catalogos?pestana=vehiculos' },
      // Tarifario por ruta y formas de cobro del flete (página propia).
      { id: 'tarifas', titulo: 'Tarifas', href: '/catalogos/tarifas' },
      // Política de rastreo que aceptan los choferes (versiones y hoja para transportistas).
      { id: 'politica', titulo: 'Política de rastreo', href: '/catalogos/politica' },
    ],
  },
  {
    titulo: 'Lugares',
    pestanas: [
      { id: 'ubicaciones', titulo: 'Ubicaciones', href: '/catalogos?pestana=ubicaciones' },
      // Rutas de referencia tiene su propia página (mapa grande).
      { id: 'rutas', titulo: 'Rutas', href: '/catalogos/rutas' },
    ],
  },
];
export const PESTANAS_CATALOGO: Pestana[] = GRUPOS.flatMap((g) => g.pestanas);

/** Íconos de trazo (24×24), decorativos. */
const ICONOS: Record<PestanaCatalogo, React.ReactNode> = {
  clientes: <><path d="M3 21h18M5 21V7l7-4 7 4v14" /><path d="M9 21v-5h6v5M9 10h.01M15 10h.01" /></>,
  productos: <><path d="M21 8l-9-5-9 5 9 5z" /><path d="M3 8v8l9 5 9-5V8M12 13v8" /></>,
  transportistas: <><rect x="3" y="7" width="18" height="13" rx="2" /><path d="M9 7V5a2 2 0 0 1 2-2h2a2 2 0 0 1 2 2v2M3 13h18" /></>,
  conductores: <><circle cx="12" cy="12" r="9" /><circle cx="12" cy="12" r="2" /><path d="M12 14v7M10.2 11L3.5 9.5M13.8 11l6.7-1.5" /></>,
  vehiculos: <><path d="M3 7h11v9H3z" /><path d="M14 10h4l3 3v3h-7" /><circle cx="7" cy="17.5" r="1.8" /><circle cx="17" cy="17.5" r="1.8" /></>,
  politica: <><path d="M12 3l8 3v6c0 4.5-3.4 8-8 9-4.6-1-8-4.5-8-9V6z" /><path d="M8.5 12l2.5 2.5 4.5-5" /></>,
  ubicaciones: <><path d="M12 21s7-6.2 7-12a7 7 0 0 0-14 0c0 5.8 7 12 7 12z" /><circle cx="12" cy="9" r="2.5" /></>,
  tarifas: <><path d="M20.6 13.4l-7.2 7.2a2 2 0 0 1-2.8 0L3 13V3h10l7.6 7.6a2 2 0 0 1 0 2.8z" /><circle cx="7.5" cy="7.5" r="1.5" /></>,
  rutas: <><circle cx="6" cy="19" r="2" /><circle cx="18" cy="5" r="2" /><path d="M8 19h8.5a3.5 3.5 0 0 0 0-7h-9a3.5 3.5 0 0 1 0-7H16" /></>,
};

/** Pestañas de Catálogos (compartidas por la página general, la de rutas y la de política). */
export default function PestanasCatalogo({ activa }: { activa: PestanaCatalogo }) {
  return (
    <nav className="pestanas pestanas-catalogo" aria-label="Catálogos">
      {GRUPOS.map((g) => (
        <div key={g.titulo} className="grupo-pestanas" role="group" aria-label={g.titulo}>
          <span className="titulo-grupo-pestanas" aria-hidden="true">{g.titulo}</span>
          <div className="fila-pestanas">
            {g.pestanas.map((p) => (
              <Link key={p.id} href={p.href} className={p.id === activa ? 'activa' : undefined} aria-current={p.id === activa ? 'page' : undefined}>
                <svg className="icono-pestana" viewBox="0 0 24 24" width="17" height="17" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
                  {ICONOS[p.id]}
                </svg>
                <span>{p.titulo}</span>
              </Link>
            ))}
          </div>
        </div>
      ))}
    </nav>
  );
}
