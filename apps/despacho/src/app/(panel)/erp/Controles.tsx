import { decidir } from './acciones';

/** Aprobar o rechazar (con motivo) algo que espera firma. La base decide si a este usuario le corresponde. */
export function Decidir({ clase, id, volver, textoAprobar = 'Aprobar' }: { clase: string; id: string; volver: string; textoAprobar?: string }) {
  return (
    <form action={decidir} className="erp-decidir">
      <input type="hidden" name="clase" value={clase} />
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="volver" value={volver} />
      <button className="boton boton-chico" name="decision" value="aprobar">{textoAprobar}</button>
      <input name="motivo" placeholder="Motivo si rechaza" aria-label="Motivo del rechazo" maxLength={300} />
      <button className="boton boton-chico secundario" name="decision" value="rechazar">Rechazar</button>
    </form>
  );
}

export function Chip({ children }: { children: React.ReactNode }) {
  return <span className="teso-chip">{children}</span>;
}
