'use client';
import { useState, useTransition } from 'react';
import { responderPropuesta } from './acciones';

/** Aprobar o devolver una propuesta de precio. Devolver pide comentario; aprobar lo acepta opcional. */
export default function RespuestaPropuesta({ id }: { id: string }) {
  const [comentario, setComentario] = useState('');
  const [mensaje, setMensaje] = useState<{ ok: boolean; texto: string } | null>(null);
  const [pendiente, iniciar] = useTransition();
  const responder = (decision: 'aprobar' | 'devolver') => {
    if (decision === 'devolver' && comentario.trim().length < 3) {
      setMensaje({ ok: false, texto: 'Escriba por qué la devuelve.' });
      return;
    }
    iniciar(async () => {
      try {
        const r = await responderPropuesta(id, decision, comentario);
        setMensaje({ ok: r.ok, texto: r.mensaje });
        if (r.ok) setComentario('');
      } catch {
        setMensaje({ ok: false, texto: 'No se pudo guardar. Revise la conexión e intente de nuevo.' });
      }
    });
  };
  return (
    <div className="respuesta-propuesta">
      <label>Comentario (obligatorio si la devuelve)
        <input value={comentario} onChange={(e) => setComentario(e.target.value)} maxLength={300} placeholder="Ej. Mantener 520 hasta fin de mes" disabled={pendiente} />
      </label>
      <div className="botones">
        <button type="button" className="boton secundario" disabled={pendiente} onClick={() => responder('devolver')}>Devolver</button>
        <button type="button" className="boton" disabled={pendiente} onClick={() => responder('aprobar')}>{pendiente ? 'Guardando…' : 'Aprobar'}</button>
      </div>
      {mensaje && <p className={mensaje.ok ? 'mensaje-ok' : 'mensaje-error'} role={mensaje.ok ? 'status' : 'alert'}>{mensaje.texto}</p>}
    </div>
  );
}
