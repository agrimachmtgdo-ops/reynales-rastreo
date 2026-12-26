import type { NextConfig } from 'next';

// Versión de cada publicación (Netlify da COMMIT_REF): instala un service worker nuevo y ofrece «Actualizar».
const versionApp = (process.env.COMMIT_REF ?? '').slice(0, 12) || Date.now().toString(36);

// Cabeceras de seguridad para todas las rutas. No se usa una CSP completa de scripts (los mapas de Google y
// Leaflet cargan código y estilos externos); solo «frame-ancestors», que impide meter el panel en un marco ajeno.
const SEGURIDAD = [
  { key: 'X-Frame-Options', value: 'SAMEORIGIN' },
  { key: 'Content-Security-Policy', value: "frame-ancestors 'self'" },
  { key: 'X-Content-Type-Options', value: 'nosniff' },
  { key: 'Referrer-Policy', value: 'strict-origin-when-cross-origin' },
  { key: 'Strict-Transport-Security', value: 'max-age=63072000; includeSubDomains' },
];

const config: NextConfig = {
  // Rama de prueba visual: la única persona del piloto es la inventada.
  transpilePackages: ['@reynales/shared'],
  env: { NEXT_PUBLIC_VERSION_APP: versionApp, PANEL_GERENCIAL_PILOTO: '00000000-0000-4000-8000-000000000999' },
  async headers() {
    return [
      // 1) Todas las rutas: nadie puede mostrar el panel dentro de un marco (evita «clickjacking»).
      { source: '/:path*', headers: SEGURIDAD },
      // 2) El visor de documentos del panel muestra /documentos/[id] dentro de un marco de la MISMA página:
      //    ahí se permite solo el propio sitio (una regla posterior con la misma cabecera reemplaza a la anterior).
      {
        source: '/documentos/:path*',
        headers: [
          { key: 'X-Frame-Options', value: 'SAMEORIGIN' },
          { key: 'Content-Security-Policy', value: "frame-ancestors 'self'" },
        ],
      },
      // 3) Enlaces que reciben los clientes por WhatsApp (firma del contrato y seguimiento): llevan un código
      //    secreto, así que no se indexan en buscadores; la firma además no envía su dirección a otros sitios.
      {
        source: '/f/:path*',
        headers: [
          { key: 'Referrer-Policy', value: 'no-referrer' },
          { key: 'X-Robots-Tag', value: 'noindex, nofollow' },
        ],
      },
      {
        // El seguimiento usa el mapa de Google, cuya clave exige saber desde qué sitio se pide: se mantiene
        // «strict-origin-when-cross-origin», que a otros sitios solo envía el dominio, nunca el código del enlace.
        source: '/seguimiento/:path*',
        headers: [{ key: 'X-Robots-Tag', value: 'noindex, nofollow' }],
      },
      {
        // El service worker nunca se guarda en caché: así cada publicación llega a los celulares.
        source: '/sw.js',
        headers: [
          { key: 'Content-Type', value: 'application/javascript; charset=utf-8' },
          { key: 'Cache-Control', value: 'no-cache, no-store, must-revalidate' },
          { key: 'Service-Worker-Allowed', value: '/' },
        ],
      },
    ];
  },
};

export default config;
