'use client';
import { useEffect } from 'react';
import { NombreEmpresa } from '@/componentes/EmpresaContexto';

/**
 * Pantalla para el cliente cuando la página de firma del contrato no se pudo cargar.
 * Deja claro que el enlace sigue sirviendo y que no se firmó nada. Usa las clases de la página de firma.
 */
export default function ErrorFirma({ error, reset }: { error: Error & { digest?: string }; reset: () => void }) {
  useEffect(() => {
    console.error(error);
  }, [error]);

  return (
    <main className="firmar-contrato">
      <header className="cabeza-firma">
        <span><NombreEmpresa /></span>
        <h1>Contrato</h1>
      </header>
      <section className="paso-firma" role="alert">
        <p className="alerta">No pudimos cargar el contrato. Puede ser un corte momentáneo de internet; no se firmó nada.</p>
        <p className="ayuda">Su enlace sigue vigente. Intente de nuevo en unos segundos.</p>
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          <button type="button" className="boton" onClick={() => reset()}>Reintentar</button>
          <button type="button" className="boton secundario" onClick={() => window.location.reload()}>Recargar la página</button>
        </div>
      </section>
    </main>
  );
}
