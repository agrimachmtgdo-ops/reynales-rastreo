'use client';
import { useState } from 'react';
import { Req } from './Obligatorio';

/** Casilla «Con transbordo» al crear una misión: pide la empresa del segundo tramo y el lugar aproximado. */
export default function SeccionTransbordo({ transportistas }: { transportistas: { id: string; nombre: string }[] }) {
  const [activo, setActivo] = useState(false);
  return (
    <>
      <label className="interruptor-transbordo">
        <span className="icono-seccion dorado" aria-hidden="true">
          <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round"><path d="M17 1l4 4-4 4M3 11V9a4 4 0 0 1 4-4h14M7 23l-4-4 4-4M21 13v2a4 4 0 0 1-4 4H3" /></svg>
        </span>
        <span className="texto-interruptor">
          <strong>Con transbordo</strong>
          <small>Active si la carga pasa a otro camión en el camino (por ejemplo en El Alto). El cliente sigue viendo un solo envío.</small>
        </span>
        <input type="checkbox" role="switch" name="con_transbordo" checked={activo} onChange={(e) => setActivo(e.target.checked)} />
      </label>
      {activo && (
        <div className="rejilla campos-transbordo">
          <label>
            Empresa que hará el tramo después del transbordo <Req />
            <select name="transportista_tramo2" required defaultValue="">
              <option value="" disabled>Seleccione…</option>
              {transportistas.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
            </select>
          </label>
          <label>
            Lugar aproximado del transbordo
            <input name="lugar_tramo2" placeholder="Ej. El Alto, zona Senkata" />
          </label>
        </div>
      )}
      {activo && (
        <p className="ayuda">
          Los camiones y choferes del segundo tramo se agregan después, desde el detalle de la misión, cuando los conozca.
          El camión de abajo es el que sale de fábrica.
        </p>
      )}
    </>
  );
}
