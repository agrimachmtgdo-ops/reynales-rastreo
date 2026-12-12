'use client';
import { useEffect } from 'react';

/**
 * Último recurso: si falla el propio marco de la aplicación (layout raíz), Next muestra esta página en lugar
 * de una pantalla en blanco. Reemplaza al layout, por eso trae su propio <html> y estilos mínimos en línea.
 */
export default function ErrorGlobal({ error, reset }: { error: Error & { digest?: string }; reset: () => void }) {
  useEffect(() => {
    console.error(error);
  }, [error]);

  return (
    <html lang="es">
      <body style={{ fontFamily: 'system-ui, sans-serif', margin: 0, padding: 24, background: '#f7f5f2', color: '#2b2118' }}>
        <main role="alert" style={{ maxWidth: 520, margin: '40px auto', background: '#fff', borderRadius: 12, padding: 24, border: '1px solid #e5ded6' }}>
          <h1 style={{ marginTop: 0, color: '#5A371B' }}>No se pudo abrir la aplicación</h1>
          <p>Puede ser un corte momentáneo de internet o del servidor. Los datos guardados no se perdieron.</p>
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
            <button type="button" onClick={() => reset()} style={{ background: '#00963F', color: '#fff', border: 0, borderRadius: 8, padding: '10px 16px', fontWeight: 600, cursor: 'pointer' }}>Reintentar</button>
            <button type="button" onClick={() => window.location.reload()} style={{ background: '#5A371B', color: '#fff', border: 0, borderRadius: 8, padding: '10px 16px', fontWeight: 600, cursor: 'pointer' }}>Recargar la página</button>
          </div>
          {error.digest && <p style={{ fontSize: 13, color: '#6b6158' }}>Código del error: {error.digest}</p>}
        </main>
      </body>
    </html>
  );
}
