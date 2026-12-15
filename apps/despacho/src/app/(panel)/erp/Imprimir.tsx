'use client';
export default function Imprimir() {
  return <button type="button" className="boton secundario" onClick={() => window.print()}>Imprimir</button>;
}
