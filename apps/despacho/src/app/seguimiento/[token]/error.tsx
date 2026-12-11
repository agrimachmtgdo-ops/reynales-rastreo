'use client';
import { useEffect } from 'react';

/**
 * Pantalla para el cliente cuando su página de seguimiento no se pudo cargar (corte de internet o del servidor).
 * No muestra detalles técnicos: solo cómo reintentar. Usa las mismas clases que la página de seguimiento.
 */
export default function ErrorSeguimiento({ error, reset }: { error: Error & { digest?: string }; reset: () => void }) {
  useEffect(() => {
    console.error(error);
  }, [error]);

  return (
    <div className="sgc">
      <header className="cabecera-sgc">
        <div className="cabecera-sgc-interior">
          <div className="marca-cabecera-sgc">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src="/logo.png" alt="Industrias Reynales" />
            <span className="separador-sgc" aria-hidden="true" />
            <span className="titulo-cabecera-sgc">
              <strong>Seguimiento de envío</strong>
              <span>Portal de clientes</span>
            </span>
          </div>
        </div>
      </header>
      <main className="contenido-sgc">
        <section className="tarjeta-sgc" role="alert">
          <h1>No pudimos cargar el seguimiento</h1>
          <p className="ayuda">
            Puede ser un corte momentáneo de internet. Su enlace sigue vigente: intente de nuevo en unos segundos.
            Si el problema continúa, comuníquese con su contacto en Industrias Reynales.
          </p>
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
            <button type="button" className="boton" onClick={() => reset()}>Reintentar</button>
            <button type="button" className="boton secundario" onClick={() => window.location.reload()}>Recargar la página</button>
          </div>
        </section>
      </main>
    </div>
  );
}
