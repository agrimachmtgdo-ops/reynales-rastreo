/** Lista para elegir un tercero; los que no tienen NIT o CI se marcan (el sistema lo pide antes de guardar). */
export default function SelectTercero({ terceros, nombre = 'tercero', etiqueta, rol, requerido = true, valor }: {
  terceros: { id: string; nombre: string; documento: string | null; roles: string[] }[];
  nombre?: string; etiqueta: string; rol?: string; requerido?: boolean;
  /** Tercero elegido de entrada (p. ej. el cliente que viene en el enlace). */
  valor?: string;
}) {
  const primero = rol ? terceros.filter((t) => t.roles.includes(rol)) : terceros;
  const resto = rol ? terceros.filter((t) => !t.roles.includes(rol)) : [];
  const opcion = (t: { id: string; nombre: string; documento: string | null }) => (
    <option key={t.id} value={t.id}>{t.nombre}{t.documento ? '' : ' (falta NIT o CI)'}</option>
  );
  return (
    <label className="erp-campo campo-tercero">{etiqueta}
      <select name={nombre} required={requerido} defaultValue={valor && terceros.some((t) => t.id === valor) ? valor : ''}>
        <option value="">{requerido ? 'Elija…' : '—'}</option>
        {resto.length > 0 ? <><optgroup label="Con ese papel">{primero.map(opcion)}</optgroup><optgroup label="Otros">{resto.map(opcion)}</optgroup></> : primero.map(opcion)}
      </select>
      <small>¿No está en la lista? Regístrelo en Terceros.</small>
    </label>
  );
}
