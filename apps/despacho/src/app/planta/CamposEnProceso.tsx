/** Producto en proceso por etapa (diseño «Balance T1 - formularios»): kg estimados que quedan dentro de la línea. */
export default function CamposEnProceso({ etapas, valores, titulo, ayuda }: {
  etapas: { id: string; nombre: string }[];
  /** Kg ya anotados por etapa (para editar). */
  valores?: Map<string, number>;
  titulo: React.ReactNode;
  ayuda: string;
}) {
  if (etapas.length === 0) return null;
  return (
    <div className="pl-en-proceso">
      <h2>{titulo}</h2>
      <p className="ayuda">{ayuda}</p>
      {etapas.map((e) => (
        <label key={e.id} className="pl-en-proceso-fila">
          <strong>{e.nombre}</strong>
          <span className="pl-en-proceso-campo">
            <input name={`proceso_${e.id}`} inputMode="decimal" autoComplete="off" placeholder="0"
              defaultValue={valores?.has(e.id) ? String(valores.get(e.id)).replace('.', ',') : undefined} />
            <small>kg</small>
          </span>
        </label>
      ))}
      <p className="ayuda">Las etapas salen de Catálogos → Planta. Vacío: no se anota esa etapa.</p>
    </div>
  );
}
