'use client';
import { useState, useTransition } from 'react';
import { fijarFueraOficina, type ResultadoAlarma } from './acciones';

/** Interruptor «Fuera de oficina» con fecha de regreso opcional (se apaga solo después de esa fecha). */
export default function FueraOficina({ activo, hasta }: { activo: boolean; hasta: string | null }) {
  const [pendiente, iniciar] = useTransition();
  const [abierto, setAbierto] = useState(false);
  const [fecha, setFecha] = useState(hasta ?? '');
  const [resultado, setResultado] = useState<ResultadoAlarma | null>(null);
  const hoy = new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 10);
  const correr = (a: boolean) => iniciar(async () => {
    const r = await fijarFueraOficina(a, a ? fecha || null : null);
    setResultado(r);
    if (r.ok) setAbierto(false);
  });

  return (
    <div className="alr-fuera">
      {activo ? (
        <button type="button" className="boton secundario" disabled={pendiente} onClick={() => correr(false)}>Ya volví a la oficina</button>
      ) : abierto ? (
        <div className="alr-fuera-form">
          <label>
            <span>Vuelvo el (opcional)</span>
            <input type="date" min={hoy} value={fecha} onChange={(e) => setFecha(e.target.value)} />
          </label>
          <button type="button" className="boton" disabled={pendiente} onClick={() => correr(true)}>Activar</button>
          <button type="button" className="boton-texto" onClick={() => setAbierto(false)}>Cancelar</button>
        </div>
      ) : (
        <button type="button" className="boton secundario" onClick={() => setAbierto(true)}>Fuera de oficina</button>
      )}
      {resultado && <span className={resultado.ok ? 'alr-ok' : 'alr-error'} role="status">{resultado.mensaje}</span>}
    </div>
  );
}
