'use client';
import { useEffect } from 'react';

/** Pantalla amable en el celular del transbordo cuando una página falla (por ejemplo, sin señal). */
export default function ErrorTransbordo({ error, reset }: { error: Error & { digest?: string }; reset: () => void }) {
  useEffect(() => {
    console.error(error);
  }, [error]);

  return (
    <section className="tarjeta" role="alert">
      <h1>No se pudo cargar</h1>
      <p>Puede ser falta de señal. Lo que ya registró está guardado. Cuando tenga señal, toque «Reintentar».</p>
      <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
        <button type="button" className="boton" onClick={() => reset()}>Reintentar</button>
        <button type="button" className="boton secundario" onClick={() => window.location.reload()}>Recargar la página</button>
      </div>
      {error.digest && <p style={{ fontSize: 13, color: 'var(--gris)' }}>Código del error: {error.digest}</p>}
    </section>
  );
}
