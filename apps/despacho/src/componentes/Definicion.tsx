/** «?» junto a una cifra: al tocarlo muestra qué significa. Funciona sin JavaScript. */
export default function Definicion({ texto }: { texto: string }) {
  return (
    <details className="definicion no-imprimir">
      <summary aria-label="¿Qué significa?" title="¿Qué significa?">?</summary>
      <p>{texto}</p>
    </details>
  );
}
