'use client';

/** Vuelve a pedir la página que la persona quería abrir (la dirección no cambió). */
export default function BotonReintentar() {
  return <button type="button" className="boton" onClick={() => window.location.reload()}>Reintentar</button>;
}
