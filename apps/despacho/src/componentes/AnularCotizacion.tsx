'use client';
import { useState } from 'react';
import FormularioAccion from './FormularioAccion';
import type { ResultadoFormulario as Resultado } from './errorCampo';
import { MOTIVOS_ANULACION } from '@/lib/cotizaciones';

/**
 * Corrección 2 · «Anular» una cotización aprobada (solo administración y gerencia).
 * Con un pedido activo, el botón queda apagado con el aviso y el enlace al pedido.
 */
export default function AnularCotizacion({ accion, codigo, pedidosActivos }: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  codigo: string;
  pedidosActivos: { pedido_id: string; codigo: string }[];
}) {
  const [motivo, setMotivo] = useState('');
  if (pedidosActivos.length > 0) {
    const nombres = pedidosActivos.map((p) => p.codigo).join(', ');
    return (
      <>
        <div className="aviso-anular">
          <strong>No se puede anular todavía: {codigo} tiene {pedidosActivos.length === 1 ? 'el pedido' : 'los pedidos'} {nombres} activo{pedidosActivos.length === 1 ? '' : 's'}</strong>
          <small>Cancele primero el pedido. Luego vuelva aquí para anular la cotización.</small>
          {pedidosActivos.map((p) => <a key={p.pedido_id} className="boton secundario boton-chico" href={`/pedidos/${p.pedido_id}`}>Ir al pedido {p.codigo}</a>)}
        </div>
        <button type="button" className="boton" disabled>Anular {codigo}</button>
      </>
    );
  }
  return (
    <FormularioAccion accion={accion} boton={`Anular ${codigo}`} claseBoton="boton peligro"
      confirmar={`Se anulará ${codigo}. No se puede deshacer. ¿Anular?`}>
      <fieldset className="motivos-anular">
        <legend>Motivo (obligatorio)</legend>
        {MOTIVOS_ANULACION.map((m) => (
          <label key={m.id} className={`pildora-motivo${motivo === m.id ? ' elegido' : ''}`}>
            <input type="radio" name="motivo" value={m.id} required checked={motivo === m.id} onChange={() => setMotivo(m.id)} />
            {m.nombre}
          </label>
        ))}
      </fieldset>
      <label>Detalle{motivo === 'otro' ? ' (obligatorio)' : ''}
        <input name="detalle" maxLength={300} required={motivo === 'otro'} placeholder="Ej. prueba del flujo comercial" />
      </label>
      <div className="consecuencias-anular">
        <strong>Al anular {codigo} (no se puede deshacer):</strong>
        <span>· Pasa a «Perdidas y vencidas» con el motivo.</span>
        <span>· Deja de contar en «Aprobadas este mes».</span>
        <span>· Su tarea se cierra y el prospecto pasa a «Perdido» si no tiene otra cotización abierta.</span>
        <span>· El número {codigo} no se vuelve a usar.</span>
      </div>
    </FormularioAccion>
  );
}
