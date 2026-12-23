'use client';
import { useActionState } from 'react';
import { AMBIENTES } from '@/lib/costoLote';
import { cambiarAmbiente } from './acciones';

/** Qué mide el dispositivo: la extrusora productiva o un motor de prueba. Lo de prueba no llega al turno. */
export default function SelectorAmbiente({ id, valor }: { id: string; valor: string }) {
  const [estado, enviar, pendiente] = useActionState(cambiarAmbiente, null);
  return (
    <form action={enviar}>
      <input type="hidden" name="id" value={id} />
      <select name="ambiente" aria-label="Qué mide" key={valor} defaultValue={valor} disabled={pendiente} onChange={(e) => e.currentTarget.form?.requestSubmit()}>
        {Object.entries(AMBIENTES).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
      </select>
      {estado && !estado.ok && <div className="mensaje-error" role="alert">{estado.mensaje}</div>}
    </form>
  );
}
