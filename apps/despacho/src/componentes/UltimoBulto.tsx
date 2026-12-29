'use client';
import { useState } from 'react';
import { PRESENTACIONES } from '@/lib/lotes';
import { kg1, RESPALDOS } from '@/lib/ultimoSaco';

/**
 * Peso real del último bulto de un lote, con su respaldo. Es opcional: sin abrirlo no se envía nada y todo va con el nominal.
 * Los campos llevan `sufijo` cuando en el mismo formulario hay más de un lote.
 */
export default function UltimoBulto({ presentacion, lote, sufijo = '', declarado = null, rejilla = 'rejilla', alCambiar }: {
  presentacion: string; lote?: string; sufijo?: string;
  /** Peso ya declarado al envasar o en otra carga: se descuenta solo. */
  declarado?: number | null; rejilla?: string; alCambiar?: (kg: string) => void;
}) {
  const [abierto, setAbierto] = useState(false);
  const p = PRESENTACIONES.find((x) => x.id === presentacion);
  if (!p?.kg) return null;
  const bulto = presentacion === 'big_bag_1200' ? 'big bag' : 'saco';
  const del = lote ? ` del lote ${lote}` : '';
  if (declarado != null) return <p className="ayuda">El último {bulto}{del} está declarado con {kg1(declarado)}: esos kilos se descuentan solos.</p>;
  return (
    <div className="agregar">
      <label className="casilla">
        <input type="checkbox" checked={abierto} onChange={(e) => { setAbierto(e.target.checked); if (!e.target.checked) alCambiar?.(''); }} />
        <span>El último {bulto}{del} está incompleto</span>
      </label>
      {abierto && (
        <div className={rejilla}>
          <label>Peso real del último {bulto} (kg)
            <input name={`kg_ultimo${sufijo}`} inputMode="decimal" autoComplete="off" required placeholder={`Menos de ${p.kg.toLocaleString('es-BO')}`} onChange={(e) => alCambiar?.(e.target.value)} />
          </label>
          <label>Respaldo
            <select name={`respaldo_tipo${sufijo}`} defaultValue="ticket">{RESPALDOS.map((r) => <option key={r.id} value={r.id}>{r.nombre}</option>)}</select>
          </label>
          <label>Número o detalle del respaldo
            <input name={`respaldo${sufijo}`} autoComplete="off" required minLength={3} maxLength={150} placeholder="Ej. ticket 1234" />
          </label>
        </div>
      )}
    </div>
  );
}
