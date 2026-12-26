/** Selector de planta (01.01). Solo Yacuiba está activa: las otras se ven para saber que vienen, sin leer datos de ninguna otra base. */
export default function Planta({ planta }: { planta: string }) {
  return (
    <label className="rg-planta"><span className="solo-lector">Planta</span>
      <select defaultValue="actual" aria-describedby="rg-planta-nota"><option value="actual">Planta {planta}</option>{['Monteagudo', 'Consolidado'].filter((x) => x !== planta).map((x) => <option key={x} value={x} disabled>{x}, en preparación</option>)}</select>
      <span id="rg-planta-nota" className="solo-lector">Las demás plantas todavía no están habilitadas.</span>
    </label>
  );
}
