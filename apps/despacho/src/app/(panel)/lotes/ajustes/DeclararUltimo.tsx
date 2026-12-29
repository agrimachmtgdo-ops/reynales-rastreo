'use client';
import { useState } from 'react';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import UltimoBulto from '@/componentes/UltimoBulto';
import { declararUltimoSaco } from '../acciones';

export interface LoteConBultos { id: string; codigo: string; producto: string; presentacion: string; saldo_unidades: number }

/** Declarar el peso real del último bulto antes de cargar: hace falta cuando pesa más y el lote no tiene esos kilos. */
export default function DeclararUltimo({ lotes }: { lotes: LoteConBultos[] }) {
  const [id, setId] = useState('');
  const lote = lotes.find((l) => l.id === id);
  return (
    <details className="agregar agregar-boton no-imprimir">
      <summary>Declarar el peso de un último bulto…</summary>
      <FormularioAccion accion={declararUltimoSaco} boton="Declarar" cancelar clase="form-ajuste">
        <label><span>Lote <Req /></span>
          <select name="lote_id" required value={id} onChange={(e) => setId(e.target.value)}>
            <option value="">Elija el lote</option>
            {lotes.map((l) => <option key={l.id} value={l.id}>{l.codigo} · {l.producto} · {l.saldo_unidades.toLocaleString('es-BO')} {l.presentacion === 'big_bag_1200' ? 'big bags' : 'sacos'}</option>)}
          </select>
        </label>
        {lote && <UltimoBulto key={lote.id} presentacion={lote.presentacion} lote={lote.codigo} siempre />}
        <p className="ayuda">Declararlo no cambia el saldo: la diferencia queda pendiente y, si faltan o sobran kilos, se pide el ajuste.</p>
      </FormularioAccion>
    </details>
  );
}
