import FormularioAccion from '@/componentes/FormularioAccion';
import { cantidadTexto, type BorradorTurno } from '@/lib/borradorMermas';
import CamposBorrador from './CamposBorrador';
import { guardarBorradorMermas } from './acciones';

/**
 * J3: «Subproductos, descartes y merma (borrador)» en la ficha del turno y al cerrarlo. Solo en líneas con cierre del día.
 * Se corrige hasta que se registra el cierre del día; después se muestra como quedó.
 */
export default function SeccionBorrador({ turnoId, b, abierta }: { turnoId: string; b: BorradorTurno; abierta?: boolean }) {
  if (!b.aplica) return null;
  const anotados = b.motivos.filter((m) => Number(m.cantidad) > 0);
  const resumen = b.guardado_en
    ? anotados.length ? anotados.map((m) => `${m.nombre} ${cantidadTexto(Number(m.cantidad), m.unidad)}`).join(' · ') : 'Todo en 0'
    : 'Sin anotar';
  return (
    <details className="pl-apertura jb-seccion" id="borrador" open={abierta ?? !b.guardado_en}>
      <summary>Subproductos, descartes y merma (borrador)<small>{resumen}</small></summary>
      <p className="ayuda">Anote cuánto se llenó de cada merma. El peso oficial se toma al día siguiente a primera hora y se reparte entre los turnos según estas cantidades. No mueve inventario.</p>
      {b.editable ? (
        <FormularioAccion accion={guardarBorradorMermas.bind(null, turnoId)} boton={b.guardado_en ? 'Guardar cambios del borrador' : 'Guardar borrador'} claseBoton="boton secundario">
          <CamposBorrador motivos={b.motivos} editable />
        </FormularioAccion>
      ) : (
        <>
          <CamposBorrador motivos={b.motivos} editable={false} />
          <p className="ayuda">{b.cierre_registrado ? 'El cierre del día ya está registrado: el borrador no se cambia (para corregir, producción anula el cierre del día).' : 'El borrador ya no se puede cambiar.'}</p>
        </>
      )}
    </details>
  );
}
