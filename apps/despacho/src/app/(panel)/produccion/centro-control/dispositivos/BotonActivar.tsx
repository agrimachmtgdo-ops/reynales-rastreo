'use client';
import { useActionState } from 'react';
import { activarDispositivo } from './acciones';

/** Activar o desactivar un ESP32, con el error a la vista si la base no lo permite. */
export default function BotonActivar({ id, activo }: { id: string; activo: boolean }) {
  const [estado, enviar, pendiente] = useActionState(activarDispositivo, null);
  return (
    <form action={enviar}>
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="activo" value={activo ? 'no' : 'si'} />
      <button className="boton secundario" disabled={pendiente}>{pendiente ? 'Guardando…' : activo ? 'Desactivar' : 'Activar'}</button>
      {estado && !estado.ok && <div className="mensaje-error" role="alert">{estado.mensaje}</div>}
    </form>
  );
}
