'use client';
import { useState, useTransition } from 'react';
import { usdT } from '@/lib/costoCierre';
import { aprobarCosto, conciliarCosto } from './acciones';

/** Conciliar/Devolver (Contabilidad) o Aprobar/Devolver (Gerencia), con la opción «Fijar piso nuevo» al aprobar. */
export default function AccionesCosto({ id, paso, costo, piso, pideMotivo = false }: {
  id: string;
  paso: 'conciliar' | 'aprobar';
  costo: number;
  /** Piso FCA (o EXW) vigente hoy en la planta; null sin piso. */
  piso: { valor: number | null; incoterm: string | null; lista: number | null } | null;
  /** Administración aprueba porque no hay gerencia activa: el motivo es obligatorio. */
  pideMotivo?: boolean;
}) {
  const [comentario, setComentario] = useState('');
  const [fijar, setFijar] = useState(false);
  const [pisoNuevo, setPisoNuevo] = useState('');
  const [mensaje, setMensaje] = useState<{ ok: boolean; texto: string } | null>(null);
  const [pendiente, iniciar] = useTransition();
  const responder = (ok: boolean) => {
    if ((!ok || pideMotivo) && comentario.trim().length < 3) {
      setMensaje({ ok: false, texto: ok ? 'No hay gerencia activa: anote el motivo para aprobar.' : 'Escriba por qué lo devuelve.' });
      return;
    }
    if (ok && fijar && !pisoNuevo.trim()) { setMensaje({ ok: false, texto: 'Anote el piso nuevo o desmarque «Fijar piso nuevo».' }); return; }
    iniciar(async () => {
      try {
        const r = paso === 'conciliar'
          ? await conciliarCosto(id, ok, comentario)
          : await aprobarCosto(id, ok, comentario, ok && fijar ? pisoNuevo : '');
        setMensaje({ ok: r.ok, texto: r.mensaje });
      } catch {
        setMensaje({ ok: false, texto: 'No se pudo guardar. Revise la conexión e intente de nuevo.' });
      }
    });
  };
  const diferencia = piso?.valor != null ? Math.round((piso.valor - costo) * 100) / 100 : null;
  return (
    <div className="respuesta-propuesta acciones-costo">
      {paso === 'aprobar' && (
        <div className="piso-frente-costo">
          <p>
            Piso vigente {piso?.incoterm ?? 'FCA'} en la planta: <strong>{piso?.valor != null ? usdT(piso.valor) : 'sin piso'}</strong>
            {' · '}costo de cierre: <strong>{usdT(costo)}</strong>
            {diferencia != null && <span className={diferencia >= 0 ? 'netback-sobre' : 'netback-bajo'}> ({diferencia >= 0 ? '+' : '−'}{usdT(Math.abs(diferencia))} {diferencia >= 0 ? 'sobre el costo' : 'bajo el costo'})</span>}
          </p>
          <label className="casilla">
            <input type="checkbox" checked={fijar} onChange={(e) => setFijar(e.target.checked)} disabled={pendiente} /> Fijar piso nuevo al aprobar
          </label>
          {fijar && (
            <label>Piso FCA nuevo (USD/t), desde hoy{piso?.lista != null ? `, con la lista actual ${usdT(piso.lista)}` : ''}
              <input value={pisoNuevo} inputMode="decimal" onChange={(e) => setPisoNuevo(e.target.value)} placeholder={`Ej. ${Math.ceil(costo * 1.05)}`} disabled={pendiente} />
              <span className="ayuda-campo">El margen sobre el costo lo decide gerencia. Sin esta casilla el piso no cambia.</span>
            </label>
          )}
        </div>
      )}
      <label>{pideMotivo ? 'Motivo (obligatorio: no hay gerencia activa)' : 'Comentario (obligatorio si lo devuelve)'}
        <input value={comentario} onChange={(e) => setComentario(e.target.value)} maxLength={300} disabled={pendiente}
          placeholder={paso === 'conciliar' ? 'Ej. Cuadra con facturas de energía y planilla de noviembre' : 'Ej. Revisar depreciación'} />
      </label>
      <div className="botones">
        <button type="button" className="boton secundario" disabled={pendiente} onClick={() => responder(false)}>Devolver</button>
        <button type="button" className="boton" disabled={pendiente} onClick={() => responder(true)}>
          {pendiente ? 'Guardando…' : paso === 'conciliar' ? 'Conciliar' : 'Aprobar'}
        </button>
      </div>
      {mensaje && <p className={mensaje.ok ? 'mensaje-ok' : 'mensaje-error'} role={mensaje.ok ? 'status' : 'alert'}>{mensaje.texto}</p>}
    </div>
  );
}
