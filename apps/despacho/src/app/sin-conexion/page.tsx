import type { Metadata } from 'next';
import BotonReintentar from './BotonReintentar';
import { LogoEmpresa } from '@/componentes/EmpresaContexto';
import { empresaPublica } from '@/lib/empresa';
import { tituloPagina } from '@/lib/empresaDatos';

export async function generateMetadata(): Promise<Metadata> {
  return { title: tituloPagina(await empresaPublica(), 'Sin conexión') };
}

/** Página que el service worker muestra cuando no hay señal. No lleva datos: se guarda en el celular. */
export default function SinConexion() {
  return (
    <main className="sin-conexion">
      <div className="tarjeta sin-conexion-tarjeta">
        <LogoEmpresa width={610} height={194} className="sin-conexion-logo" />
        <svg viewBox="0 0 24 24" width="48" height="48" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" className="sin-conexion-icono">
          <path d="M2 8.8a15 15 0 0 1 4.2-2.6M9.3 5.2A15 15 0 0 1 22 8.8M5 12.5a10 10 0 0 1 3.4-2M12.6 9.6A10 10 0 0 1 19 12.5M8.5 16a5 5 0 0 1 7 0M12 20h.01M3 3l18 18" />
        </svg>
        <h1>Sin conexión</h1>
        <p>El celular no tiene señal o internet en este momento. Por seguridad, el panel no guarda pedidos ni documentos en el teléfono.</p>
        <p>Cuando vuelva la señal, pulse «Reintentar».</p>
        <BotonReintentar />
      </div>
    </main>
  );
}
