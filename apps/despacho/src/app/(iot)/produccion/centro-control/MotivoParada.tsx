'use client';
import { useActionState } from 'react';
import { asignarMotivoParada } from './acciones';

/** El jefe de turno elige el motivo de una parada (y una nota si hace falta). */
export default function MotivoParada({ paradaId, motivoId, nota, motivos }: {
  paradaId: string; motivoId: string | null; nota: string | null; motivos: { id: string; nombre: string }[];
}) {
  const [estado, enviar, pendiente] = useActionState(asignarMotivoParada, null);
  return (
    <form action={enviar} className="iot-form-motivo">
      <input type="hidden" name="parada_id" value={paradaId} />
      <select name="motivo_id" required defaultValue={motivoId ?? ''} aria-label="Motivo de la parada">
        <option value="" disabled>Elija el motivo…</option>
        {motivos.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
      </select>
      <input name="nota" defaultValue={nota ?? ''} maxLength={300} placeholder="Nota (opcional)" aria-label="Nota de la parada" />
      <button type="submit" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar'}</button>
      {estado && <span role="status" className={estado.ok ? 'iot-s' : 'iot-s iot-texto-error'}>{estado.mensaje}</span>}
    </form>
  );
}
