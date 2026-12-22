import type { Metadata, Viewport } from 'next';
import { Inter, Montserrat } from 'next/font/google';
import 'leaflet/dist/leaflet.css';
import './globals.css';
import RegistroApp from '@/componentes/RegistroApp';
import { EmpresaProveedor } from '@/componentes/EmpresaContexto';
import { empresaPublica } from '@/lib/empresa';

// Montserrat (marca) solo para títulos; Inter para textos y cifras: más compacta y con números de ancho fijo.
const montserrat = Montserrat({ subsets: ['latin'], variable: '--fuente-montserrat', weight: ['600', '700'] });
const inter = Inter({ subsets: ['latin'], variable: '--fuente-texto' });

// Fase 0 B · El nombre sale de la tabla «empresa» de esta base (función pública, sin sesión).
export async function generateMetadata(): Promise<Metadata> {
  const e = await empresaPublica();
  return {
    title: `Rastreo · ${e.nombre_corto}`,
    description: 'Panel de despacho para el rastreo de camiones',
    // Nombre de la app instalada (no de la empresa): igual en todas las bases.
    applicationName: 'Reynales Rastreo',
    appleWebApp: { capable: true, title: 'Reynales', statusBarStyle: 'default' },
    icons: {
      icon: [{ url: '/iconos/icono-32.png', sizes: '32x32', type: 'image/png' }, { url: '/iconos/icono-192.png', sizes: '192x192', type: 'image/png' }],
      apple: '/iconos/apple-touch-icon.png',
    },
  };
}

// Color de la barra del celular y pantalla completa (con márgenes para la muesca: ver globals.css).
export const viewport: Viewport = {
  themeColor: '#5A371B',
  width: 'device-width',
  initialScale: 1,
  viewportFit: 'cover',
};

export default async function RootLayout({ children }: { children: React.ReactNode }) {
  const empresa = await empresaPublica();
  return (
    <html lang="es-BO" className={`${montserrat.variable} ${inter.variable}`}>
      <body>
        <EmpresaProveedor empresa={empresa}>
          {children}
          <RegistroApp />
        </EmpresaProveedor>
      </body>
    </html>
  );
}
