'use client';
import { useState } from 'react';
import Link from 'next/link';
import FormularioAccion from './FormularioAccion';
import { Req } from './Obligatorio';
import type { Resultado } from '@/app/(panel)/misiones/acciones';

export interface LoteDisponible {
  id: string; producto_id: string; producto_nombre: string; codigo: string; fecha_produccion: string; vence: string | null;
  presentacion: string; estado: string; saldo_unidades: number | null; saldo_kg: number; nave: string | null;
}

const ESTADO: Record<string, string> = { liberado: 'Liberado', en_produccion: 'En producción', en_analisis: 'En análisis', retenido: 'Retenido' };
const fecha = (d: string | null) => (d ? `${d.slice(8)}/${d.slice(5, 7)}/${d.slice(2, 4)}` : 'sin venc.');
const unidad = (p: string, n?: number | null) => (p === 'granel' ? 'kg' : p === 'big_bag_1200' ? (n === 1 ? 'big bag' : 'big bags') : n === 1 ? 'saco' : 'sacos');
const saldo = (l: LoteDisponible) => l.presentacion === 'granel'
  ? `${Number(l.saldo_kg).toLocaleString('es-BO')} kg`
  : `${(l.saldo_unidades ?? 0).toLocaleString('es-BO')} ${unidad(l.presentacion, l.saldo_unidades)}`;

/** B3: elegir el lote del inventario (primero el que vence antes) y la cantidad; el saldo baja solo. */
export default function CargarDesdeInventario({
  lotes, hoy, bloqueo, cargar,
}: {
  lotes: LoteDisponible[];
  hoy: string;
  bloqueo: boolean;
  cargar: (previo: Resultado | null, f: FormData) => Promise<Resultado>;
}) {
  const sugerido = lotes.find((l) => l.estado === 'liberado' && !(l.vence && l.vence < hoy)) ?? lotes[0];
  const [id, setId] = useState(sugerido?.id ?? '');
  const l = lotes.find((x) => x.id === id);
  if (lotes.length === 0) {
    return (
      <p className="nota-estimado">
        No hay lotes con saldo de este producto en el inventario. <Link href="/lotes/nuevo">Registre el lote</Link> o anótelo a mano más abajo.
      </p>
    );
  }
  const vencido = Boolean(l?.vence && l.vence < hoy);
  const problema = l && (l.estado !== 'liberado' || vencido);
  return (
    <FormularioAccion accion={cargar} boton="Cargar al camión" clase="form-carga-inventario">
      <label><span className="etiqueta-campo">Lote <Req /></span>
        <select name="lote_producido_id" required value={id} onChange={(e) => setId(e.target.value)}>
          {lotes.map((x) => (
            <option key={x.id} value={x.id}>
              {x.codigo} · {ESTADO[x.estado] ?? x.estado} · vence {fecha(x.vence)} · {saldo(x)}{x.id === sugerido?.id ? ' (sugerido)' : ''}
            </option>
          ))}
        </select>
        <span className="ayuda-campo">Primero los liberados que vencen antes.{l?.nave ? ` Está en ${l.nave}.` : ''}</span>
      </label>
      {problema && (
        <p className={bloqueo ? 'mensaje-error' : 'aviso-fuera'} role="alert">
          El lote {l.codigo} está {[l.estado !== 'liberado' ? (ESTADO[l.estado] ?? l.estado).toLowerCase() : null, vencido ? 'vencido' : null].filter(Boolean).join(' y ')}.
          {bloqueo ? ' El bloqueo está activo: no se puede cargar.' : ' Se puede cargar, pero quedará una alerta en la misión.'}
        </p>
      )}
      <label><span className="etiqueta-campo">Cantidad que sube ({l ? unidad(l.presentacion, 2) : 'sacos'}) <Req /></span>
        <input name="cantidad" inputMode="decimal" required autoComplete="off" placeholder={l?.presentacion === 'granel' ? 'Ej. 12.500' : 'Ej. 580'} />
        {l && <span className="ayuda-campo">Saldo del lote: {saldo(l)}.</span>}
      </label>
    </FormularioAccion>
  );
}
