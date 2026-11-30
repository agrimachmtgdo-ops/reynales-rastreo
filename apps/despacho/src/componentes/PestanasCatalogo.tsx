import Link from 'next/link';

export type PestanaCatalogo = 'clientes' | 'transportistas' | 'conductores' | 'vehiculos' | 'ubicaciones' | 'productos' | 'rutas' | 'politica';
export const PESTANAS_CATALOGO: { id: PestanaCatalogo; titulo: string; href: string }[] = [
  { id: 'clientes', titulo: 'Clientes', href: '/catalogos?pestana=clientes' },
  { id: 'transportistas', titulo: 'Transportistas', href: '/catalogos?pestana=transportistas' },
  { id: 'conductores', titulo: 'Choferes', href: '/catalogos?pestana=conductores' },
  { id: 'vehiculos', titulo: 'Vehículos', href: '/catalogos?pestana=vehiculos' },
  { id: 'ubicaciones', titulo: 'Ubicaciones', href: '/catalogos?pestana=ubicaciones' },
  { id: 'productos', titulo: 'Productos', href: '/catalogos?pestana=productos' },
  // Rutas de referencia tiene su propia página (mapa grande).
  { id: 'rutas', titulo: 'Rutas', href: '/catalogos/rutas' },
  // Política de rastreo que aceptan los choferes (versiones y hoja para transportistas).
  { id: 'politica', titulo: 'Política de rastreo', href: '/catalogos/politica' },
];

/** Pestañas de Catálogos (compartidas por la página general y la de rutas). */
export default function PestanasCatalogo({ activa }: { activa: PestanaCatalogo }) {
  return (
    <nav className="pestanas" aria-label="Catálogos">
      {PESTANAS_CATALOGO.map((p) => (
        <Link key={p.id} href={p.href} className={p.id === activa ? 'activa' : undefined} aria-current={p.id === activa ? 'page' : undefined}>
          {p.titulo}
        </Link>
      ))}
    </nav>
  );
}
