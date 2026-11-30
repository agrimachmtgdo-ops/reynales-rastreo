'use client';
import Link from 'next/link';
import { usePathname } from 'next/navigation';

/** Íconos de trazo (24×24), decorativos: el texto del enlace ya dice a dónde va. */
const ICONOS: Record<string, React.ReactNode> = {
  tablero: <><rect x="3" y="3" width="7" height="9" rx="1" /><rect x="14" y="3" width="7" height="5" rx="1" /><rect x="14" y="12" width="7" height="9" rx="1" /><rect x="3" y="16" width="7" height="5" rx="1" /></>,
  pedidos: <><path d="M9 3h6a1 1 0 0 1 1 1v1H8V4a1 1 0 0 1 1-1z" /><path d="M16 5h2a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1h2" /><path d="M9 12h6M9 16h4" /></>,
  programa: <><rect x="3" y="5" width="18" height="16" rx="2" /><path d="M16 3v4M8 3v4M3 10h18" /></>,
  misiones: <><path d="M3 7h11v9H3z" /><path d="M14 10h4l3 3v3h-7" /><circle cx="7" cy="17.5" r="1.8" /><circle cx="17" cy="17.5" r="1.8" /></>,
  almacen: <><path d="M3 9l9-5 9 5v11H3z" /><path d="M7 20v-7h10v7M7 16h10" /></>,
  lotes: <><path d="M12 3l8 4-8 4-8-4z" /><path d="M4 12l8 4 8-4" /><path d="M4 17l8 4 8-4" /></>,
  reportes: <><path d="M4 20V10M10 20V4M16 20v-7M22 20H2" /></>,
  catalogos: <><path d="M4 5a2 2 0 0 1 2-2h13v16H6a2 2 0 0 0-2 2z" /><path d="M4 19V5M8 7h7" /></>,
  usuarios: <><circle cx="9" cy="8" r="3.5" /><path d="M2.5 20c.8-3.5 3.4-5.5 6.5-5.5s5.7 2 6.5 5.5" /><path d="M16 4.5a3.5 3.5 0 0 1 0 7M18.5 14.8c1.6.9 2.6 2.7 3 5.2" /></>,
};

type Enlace = { href: string; texto: string; icono: keyof typeof ICONOS };
/** Grupos: operación diaria · carga en fábrica · análisis · configuración. */
const GRUPOS: Enlace[][] = [
  [
    { href: '/', texto: 'Tablero', icono: 'tablero' },
    { href: '/pedidos', texto: 'Pedidos', icono: 'pedidos' },
    { href: '/programa', texto: 'Programa', icono: 'programa' },
    { href: '/misiones', texto: 'Misiones', icono: 'misiones' },
  ],
  [
    { href: '/almacen', texto: 'Almacén', icono: 'almacen' },
    { href: '/lotes', texto: 'Lotes', icono: 'lotes' },
  ],
  [{ href: '/reportes', texto: 'Reportes', icono: 'reportes' }],
  [{ href: '/catalogos', texto: 'Catálogos', icono: 'catalogos' }],
];

/** Menú principal: marca la sección en la que está el usuario. */
export default function Navegacion({ esAdmin = false }: { esAdmin?: boolean }) {
  const ruta = usePathname();
  const grupos = esAdmin
    ? [...GRUPOS.slice(0, -1), [...GRUPOS.at(-1)!, { href: '/usuarios', texto: 'Usuarios', icono: 'usuarios' as const }]]
    : GRUPOS;
  return (
    <nav aria-label="Menú principal" className="menu-principal">
      {grupos.map((grupo, i) => (
        <span key={i} className="grupo-menu">
          {grupo.map((e) => {
            // Cumplimiento es parte del Centro de reportes.
            const activo = e.href === '/' ? ruta === '/' : ruta.startsWith(e.href) || (e.href === '/reportes' && ruta.startsWith('/cumplimiento'));
            return (
              <Link key={e.href} href={e.href} className={activo ? 'activo' : undefined} aria-current={activo ? 'page' : undefined}>
                <svg className="icono-menu" viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
                  {ICONOS[e.icono]}
                </svg>
                <span>{e.texto}</span>
              </Link>
            );
          })}
        </span>
      ))}
    </nav>
  );
}
