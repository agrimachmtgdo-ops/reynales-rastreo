'use client';
import { useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import { indicarMetodo } from '@/app/planta/accionesRevision';
import type { Determinacion } from '@/lib/revisionHise';

const METODOS = [['pesado', 'Pesaje real'], ['sacos', 'Conteo de sacos'], ['big_bags', 'Conteo de big bags'], ['estimado', 'Estimación'], ['sin_respaldo', 'Sin respaldo']] as const;

/** Anota cómo se conoce la cantidad ya registrada de un ingrediente. No cambia los kilos ni mueve inventario. */
export default function FormMetodo({ turnoId, eventoId, kg, actual }: { turnoId: string; eventoId: string; kg: string; actual: Determinacion | null }) {
  const [metodo, setMetodo] = useState<string>(actual?.metodo ?? '');
  const cuenta = metodo === 'sacos' || metodo === 'big_bags';
  const exige = metodo === 'estimado' || metodo === 'sin_respaldo';
  return (
    <FormularioAccion accion={indicarMetodo.bind(null, turnoId, eventoId)} boton="Guardar método" claseBoton="boton boton-chico" clase="hs-form">
      <p className="rv-nota">Registrado: {kg}. Los kilos no cambian.</p>
      <label>¿Cómo se conoce? *
        <select name="metodo" required value={metodo} onChange={(e) => setMetodo(e.target.value)}><option value="">Elija</option>{METODOS.map(([id, t]) => <option key={id} value={id}>{t}</option>)}</select></label>
      {cuenta && <div className="hs-par">
        <label>{metodo === 'sacos' ? 'Sacos' : 'Big bags'} *<input name="unidades" required inputMode="decimal" maxLength={7} autoComplete="off" defaultValue={actual?.unidades?.toLocaleString('es-BO') ?? ''} /></label>
        <label>Kilos de cada uno *<input name="peso_unidad_kg" required inputMode="decimal" maxLength={7} autoComplete="off" defaultValue={actual?.peso_unidad_kg?.toLocaleString('es-BO') ?? ''} /></label>
      </div>}
      {metodo && <label>{metodo === 'sin_respaldo' ? 'Qué se buscó' : metodo === 'estimado' ? 'En qué se basa' : 'Boleta u observación'}{exige ? ' *' : ' (opcional)'}
        <input name="fundamento" required={exige} minLength={exige ? 10 : undefined} maxLength={300} autoComplete="off" defaultValue={actual?.fundamento ?? ''} /></label>}
      {metodo === 'sin_respaldo' && <p className="rv-nota">Una cantidad sin respaldo impide aprobar el turno.</p>}
    </FormularioAccion>
  );
}
