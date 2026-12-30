import type { Metadata } from 'next';
import RecuperarTurno from './RecuperarTurno';
import { LogoEmpresa } from '@/componentes/EmpresaContexto';
import { empresaPublica } from '@/lib/empresa';
import { tituloPagina } from '@/lib/empresaDatos';

export async function generateMetadata(): Promise<Metadata> {
  return { title: tituloPagina(await empresaPublica(), 'Sin conexión') };
}

/**
 * Página que el service worker muestra cuando no hay señal. Se guarda en el equipo sin ningún dato: si había un turno de
 * producción abierto, `RecuperarTurno` lo arma con la copia de ese equipo, después de comprobar la cuenta.
 */
export default function SinConexion() {
  return (
    <main className="sin-conexion">
      <RecuperarTurno logo={<LogoEmpresa width={610} height={194} className="sin-conexion-logo" />} />
    </main>
  );
}
