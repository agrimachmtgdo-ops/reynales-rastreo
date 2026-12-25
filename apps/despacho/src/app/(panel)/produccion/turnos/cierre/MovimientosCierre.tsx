'use client';
import { useEffect, useRef } from 'react';
import type { ConceptoCierre, ResumenCierre, TramoSinTurno } from '@/lib/cierreCaptura';

const kg = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;

/**
 * Último paso antes de registrar: los movimientos exactos que hará el cierre, calculados por la base con la misma función
 * que los registra y deshechos. Nada queda guardado hasta «Confirmar y registrar».
 */
export default function MovimientosCierre({ r, fecha, envasadoKg, conceptos, sinTurno, ocupado, volver, confirmar }: {
  r: ResumenCierre | null; fecha: string; envasadoKg: number; conceptos: ConceptoCierre[]; sinTurno: TramoSinTurno[]; ocupado: boolean; volver: () => void; confirmar: () => void;
}) {
  const ventana = useRef<HTMLDialogElement>(null);
  const titulo = useRef<HTMLHeadingElement>(null);
  useEffect(() => {
    const d = ventana.current;
    if (!d) return;
    if (r && !d.open) { d.showModal(); titulo.current?.focus(); } else if (!r && d.open) d.close();
  }, [r]);
  const sale = r?.movimientos.filter((m) => m.kg < 0) ?? [];
  const entra = r?.movimientos.filter((m) => m.kg > 0) ?? [];
  const fuera = r?.captura.filter((c) => c.estado === 'cantidad' && !entra.some((m) => m.motivo === c.motivo)) ?? [];
  const reproceso = (id: string) => conceptos.find((c) => c.id === id)?.clase === 'reproceso';
  const ceros = r?.captura.filter((c) => c.estado === 'cero').map((c) => c.motivo) ?? [];
  return (
    <dialog ref={ventana} className="dialogo-confirmar cd-movimientos" aria-modal="true" aria-labelledby="cd-mov-titulo"
      onCancel={(e) => { e.preventDefault(); if (!ocupado) volver(); }}>
      {r && (
        <div className="dialogo-cuerpo">
          <h2 id="cd-mov-titulo" ref={titulo} tabIndex={-1}>Movimientos del cierre del {fecha}</h2>
          <p>Todavía no se registró nada. Al confirmar, el inventario cambia así:</p>
          <table className="cd-tabla cd-mov">
            <thead><tr><th>Lote</th><th>Silo</th><th className="num">Movimiento</th><th className="num">Queda</th></tr></thead>
            <tbody>
              <tr className="cd-mov-grupo"><th colSpan={4} scope="rowgroup">Sale soya · {kg(r.consumo_kg)}</th></tr>
              {sale.map((m) => <tr key={`s${m.lote}`}><td>{m.lote}</td><td>{m.silo ?? '—'}</td><td className="num">{kg(m.kg)}</td><td className="num">{kg(m.queda)}</td></tr>)}
              <tr className="cd-mov-grupo"><th colSpan={4} scope="rowgroup">Entra a silos · {kg(entra.reduce((s, m) => s + m.kg, 0))}</th></tr>
              {entra.length === 0 && <tr><td colSpan={4}>Ningún subproducto ni descarte.</td></tr>}
              {entra.map((m) => <tr key={`e${m.lote}`}><td>{m.motivo}<small>{m.lote}</small></td><td>{m.silo ?? '—'}</td><td className="num">+{kg(m.kg)}</td><td className="num">{kg(m.queda)}</td></tr>)}
              {fuera.length > 0 && <tr className="cd-mov-grupo"><th colSpan={4} scope="rowgroup">Sin ingreso a inventario</th></tr>}
              {fuera.map((c) => <tr key={c.motivo_id}><td>{c.motivo}</td><td>{reproceso(c.motivo_id) ? 'Vuelve a la línea' : '—'}</td><td className="num">{kg(c.kg ?? 0)}</td><td className="num">—</td></tr>)}
            </tbody>
          </table>
          <ul className="cd-lista">
            <li>Los {kg(envasadoKg)} envasados ya ingresaron con cada turno: este cierre no los repite.</li>
            <li>{r.merma_no_explicada_kg == null ? 'El consumo es calculado, no medido.' : `Consumo medido. Diferencia pendiente de investigación: ${kg(r.merma_no_explicada_kg)}.`}</li>
            {ceros.length > 0 && <li>En cero confirmado: {ceros.join(', ')}.</li>}
            {r.reparto_por === 'envasado' && <li>Falta el borrador de algún turno: las cantidades se reparten por lo envasado.</li>}
          </ul>
          {(sinTurno.length > 0 || r.aviso_silo || r.misma_persona_pesaje) && (
            <div className="mensaje-aviso">
              {sinTurno.length > 0 && <p>Hay horario sin turno registrado ({sinTurno.map((x) => `${x.desde} a ${x.hasta}`).join(', ')}).</p>}
              {r.aviso_silo && <p>{r.aviso_silo}</p>}
              {r.misma_persona_pesaje && <p>Pesó y registra la misma persona: lo aprueba gerencia o el administrador.</p>}
            </div>
          )}
          <div className="dialogo-botones">
            <button type="button" className="boton-cancelar" onClick={volver} disabled={ocupado}>Volver a corregir</button>
            <button type="button" className="boton" onClick={confirmar} disabled={ocupado}>{ocupado ? 'Registrando…' : 'Confirmar y registrar'}</button>
          </div>
        </div>
      )}
    </dialog>
  );
}
