'use client';
import { fechaHoraBo } from '@/lib/fechas';
import { ESTADO_HIS, type HisExtOp } from '@/lib/operacionTurno';
import { Etiqueta, Seccion, kg } from './comun';

/** HIS-EXT del turno. Cuatro estados que no se confunden, y el saldo del silo aparte de lo que usó el turno. */
export default function HisExt({ h, children }: { h: HisExtOp; children?: React.ReactNode }) {
  if (h.estado === 'no_aplica') return children ? <>{children}</> : null;
  const e = ESTADO_HIS[h.estado], listo = h.estado === 'confirmado' || h.estado === 'no_utilizado';
  return (
    <Seccion id="ot-his" titulo="HIS-EXT del turno" plegada={listo} estado={<Etiqueta clase={e.clase}>{e.titulo}</Etiqueta>}>
      <p className="ayuda">{e.ayuda}{h.parcial ? ' Ya hay una parte declarada; falta decir si es todo.' : ''}</p>
      <dl className="ot-pares">
        <div><dt>Consumo del turno</dt><dd>{h.estado === 'no_utilizado' ? 'No se utilizó' : h.consumo_kg != null ? <>{kg(h.consumo_kg)}{h.parcial ? ' hasta ahora' : ''}</> : 'Sin declarar'}</dd></div>
        {Number(h.sin_respaldo_kg) > 0 && <div><dt>De ellos, sin respaldo</dt><dd>{kg(h.sin_respaldo_kg)}</dd></div>}
        <div><dt>Saldo disponible en el silo</dt><dd>{h.saldo_oculto ? 'Oculto por el conteo físico' : kg(h.saldo_kg)}</dd></div>
      </dl>
      {h.confirmado_en && <p className="ot-resumen">Confirmó {h.confirmado_por ?? 'sin nombre'}, {fechaHoraBo(h.confirmado_en)}{h.nota ? `: ${h.nota}` : ''}.</p>}
      {children}
    </Seccion>
  );
}
