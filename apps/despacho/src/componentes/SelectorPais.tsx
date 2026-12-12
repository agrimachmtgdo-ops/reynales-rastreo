import { PAISES, PAISES_FRECUENTES, nombrePais } from '@/lib/paises';

const FRECUENTES = PAISES_FRECUENTES.map((codigo) => ({ codigo, nombre: nombrePais(codigo) }));
const OTROS = PAISES.filter((p) => !PAISES_FRECUENTES.includes(p.codigo));

/**
 * Lista de países: primero los frecuentes (Bolivia, Perú, Chile, Colombia…) y luego todos los demás.
 * Se usa en el formulario del cliente y en el de la ubicación.
 */
export default function SelectorPais({ name = 'pais', valor, alCambiar }: {
  name?: string;
  valor: string;
  alCambiar: (codigo: string) => void;
}) {
  return (
    <select name={name} value={valor} onChange={(e) => alCambiar(e.target.value)}>
      <optgroup label="Frecuentes">
        {FRECUENTES.map((p) => <option key={p.codigo} value={p.codigo}>{p.nombre}</option>)}
      </optgroup>
      <optgroup label="Todos los países">
        {OTROS.map((p) => <option key={p.codigo} value={p.codigo}>{p.nombre}</option>)}
        {/* Un código guardado que no está en la lista se conserva tal cual. */}
        {valor && !PAISES.some((p) => p.codigo === valor) && <option value={valor}>{valor}</option>}
      </optgroup>
    </select>
  );
}
