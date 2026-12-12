import type { MetadataRoute } from 'next';
import { empresaPublica } from '@/lib/empresa';

/** Archivo de la aplicación: permite instalar el panel (y la sección de transbordo) como app. */
export default async function manifest(): Promise<MetadataRoute.Manifest> {
  const e = await empresaPublica();
  return {
    id: '/',
    name: 'Reynales Rastreo',
    short_name: 'Reynales',
    description: `Panel de despacho y rastreo de camiones de ${e.nombre_corto}`,
    lang: 'es',
    // «/» decide solo: el personal ve el panel y el operador de El Alto, su sección de transbordo.
    start_url: '/',
    scope: '/',
    display: 'standalone',
    orientation: 'any',
    background_color: '#faf8f4',
    theme_color: '#5A371B',
    categories: ['business', 'productivity'],
    icons: [
      { src: '/iconos/icono-192.png', sizes: '192x192', type: 'image/png', purpose: 'any' },
      { src: '/iconos/icono-512.png', sizes: '512x512', type: 'image/png', purpose: 'any' },
      { src: '/iconos/icono-maskable-512.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' },
    ],
  };
}
