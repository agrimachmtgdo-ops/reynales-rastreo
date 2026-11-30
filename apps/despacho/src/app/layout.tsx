import type { Metadata, Viewport } from 'next';
import { Inter, Montserrat } from 'next/font/google';
import 'leaflet/dist/leaflet.css';
import './globals.css';
import RegistroApp from '@/componentes/RegistroApp';

// Montserrat (marca) solo para títulos; Inter para textos y cifras: más compacta y con números de ancho fijo.
const montserrat = Montserrat({ subsets: ['latin'], variable: '--fuente-montserrat', weight: ['600', '700'] });
const inter = Inter({ subsets: ['latin'], variable: '--fuente-texto' });

export const metadata: Metadata = {
  title: 'Rastreo · Industrias Reynales',
  description: 'Panel de despacho para el rastreo de camiones',
  applicationName: 'Reynales Rastreo',
  appleWebApp: { capable: true, title: 'Reynales', statusBarStyle: 'default' },
  icons: {
    icon: [{ url: '/iconos/icono-32.png', sizes: '32x32', type: 'image/png' }, { url: '/iconos/icono-192.png', sizes: '192x192', type: 'image/png' }],
    apple: '/iconos/apple-touch-icon.png',
  },
};

// Color de la barra del celular y pantalla completa (con márgenes para la muesca: ver globals.css).
export const viewport: Viewport = {
  themeColor: '#5A371B',
  width: 'device-width',
  initialScale: 1,
  viewportFit: 'cover',
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="es" className={`${montserrat.variable} ${inter.variable}`}>
      <body>
        {children}
        <RegistroApp />
      </body>
    </html>
  );
}
