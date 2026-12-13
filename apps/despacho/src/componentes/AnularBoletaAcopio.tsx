'use client';
import { useActionState, useRef, useState } from 'react';
import { useErrorCampo, type ResultadoFormulario as Resultado } from './errorCampo';

/** Fase 1 · A · Anular una boleta de acopio con su motivo (gerencia o administrador). El número no se reutiliza. */
export default function AnularBoletaAcopio({ id, accion }: { id: string; accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado> }) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const [abierto, setAbierto] = useState(false);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  if (estado?.ok) return <div role="status" className="mensaje-ok">{estado.mensaje}</div>;
  if (!abierto) return <button type="button" className="boton secundario" onClick={() => setAbierto(true)}>Anular boleta</button>;
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <input type="hidden" name="id" value={id} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <label className="rp-campo rp-crece"><span>Motivo de la anulación</span>
        <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. productor equivocado; se registró de nuevo en la boleta siguiente" /></label>
      <div className="rp-fila">
        <button className="boton peligro" disabled={pendiente}>{pendiente ? 'Anulando…' : 'Anular'}</button>
        <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cancelar</button>
      </div>
      <small className="rp-ayuda">La boleta queda en la lista como anulada, con su número. Si hubo un error, registre una boleta nueva.</small>
    </form>
  );
}
