import type { Metadata } from 'next';
import { Inter, Montserrat } from 'next/font/google';
import 'leaflet/dist/leaflet.css';
import './globals.css';

// Montserrat (marca) solo para títulos; Inter para textos y cifras: más compacta y con números de ancho fijo.
const montserrat = Montserrat({ subsets: ['latin'], variable: '--fuente-montserrat', weight: ['600', '700'] });
const inter = Inter({ subsets: ['latin'], variable: '--fuente-texto' });

export const metadata: Metadata = {
  title: 'Rastreo · Industrias Reynales',
  description: 'Panel de despacho para el rastreo de camiones',
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="es" className={`${montserrat.variable} ${inter.variable}`}>
      <body>{children}</body>
    </html>
  );
}
