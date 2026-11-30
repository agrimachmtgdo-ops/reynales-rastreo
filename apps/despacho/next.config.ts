import type { NextConfig } from 'next';

// Versión de cada publicación (Netlify da COMMIT_REF): instala un service worker nuevo y ofrece «Actualizar».
const versionApp = (process.env.COMMIT_REF ?? '').slice(0, 12) || Date.now().toString(36);

const config: NextConfig = {
  transpilePackages: ['@reynales/shared'],
  env: { NEXT_PUBLIC_VERSION_APP: versionApp },
  async headers() {
    return [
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
