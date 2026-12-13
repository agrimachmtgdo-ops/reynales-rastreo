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
const toneladas = (kg: number) => `${(kg / 1000).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} t`;
/** Cuántos lotes se ven antes de «Ver los restantes». */
const VISIBLES = 5;

interface GrupoProducto { id: string; nombre: string; lotes: LoteDisponible[]; kg: number }

/** Lotes agrupados por producto, en el orden en que llegan (FEFO, liberados primero). */
function agrupar(lotes: LoteDisponible[]): GrupoProducto[] {
  const grupos = new Map<string, GrupoProducto>();
  for (const l of lotes) {
    const g = grupos.get(l.producto_id) ?? { id: l.producto_id, nombre: l.producto_nombre || 'Sin producto', lotes: [], kg: 0 };
    g.lotes.push(l);
    g.kg += Number(l.saldo_kg) || 0;
    grupos.set(l.producto_id, g);
  }
  return [...grupos.values()].sort((a, b) => a.nombre.localeCompare(b.nombre, 'es'));
}

/** El lote que conviene cargar: el primero liberado y sin vencer (la lista ya viene en orden FEFO). */
const sugeridoDe = (lotes: LoteDisponible[], hoy: string) =>
  lotes.find((l) => l.estado === 'liberado' && !(l.vence && l.vence < hoy)) ?? lotes[0];

/**
 * B3: cargar un lote del inventario. Primero se elige el producto (marcado el del pedido) y luego el lote
 * de ese producto, primero el liberado que vence antes; el saldo baja solo.
 */
export default function CargarDesdeInventario({
  lotes, delPedido, hoy, bloqueo, cargar,
}: {
  lotes: LoteDisponible[];
  /** Producto de la misión y sus variantes; vacío si la misión no tiene producto. */
  delPedido: string[];
  hoy: string;
  bloqueo: boolean;
  cargar: (previo: Resultado | null, f: FormData) => Promise<Resultado>;
}) {
  const grupos = agrupar(lotes);
  const sinPedido = delPedido.length === 0;
  const principales = sinPedido ? grupos : grupos.filter((g) => delPedido.includes(g.id));
  const otros = sinPedido ? [] : grupos.filter((g) => !delPedido.includes(g.id));
  // Producto marcado de entrada: el del pedido cuyo lote sugerido vence antes (la lista ya viene ordenada).
  const inicial = principales.length > 0
    ? (lotes.find((l) => principales.some((g) => g.id === l.producto_id) && l.estado === 'liberado' && !(l.vence && l.vence < hoy))?.producto_id
      ?? principales[0]!.id)
    : '';
  const [productoElegido, setProductoId] = useState(inicial);
  const [verOtros, setVerOtros] = useState(false);
  // Si el producto se quedó sin saldo (otro camión cargó lo último), volver al inicial.
  const productoId = grupos.some((g) => g.id === productoElegido) ? productoElegido : inicial;
  const grupo = grupos.find((g) => g.id === productoId);
  const sugerido = grupo ? sugeridoDe(grupo.lotes, hoy) : undefined;
  const [loteElegido, setId] = useState(sugerido?.id ?? '');
  const id = grupo?.lotes.some((x) => x.id === loteElegido) ? loteElegido : (sugerido?.id ?? '');
  const [verTodos, setVerTodos] = useState(false);

  if (lotes.length === 0) {
    return (
      <p className="nota-estimado">
        No hay lotes con saldo en el inventario. <Link href="/lotes/nuevo">Registre el lote</Link> o anótelo a mano más abajo.
      </p>
    );
  }

  const elegirProducto = (g: GrupoProducto) => {
    setProductoId(g.id);
    setId(sugeridoDe(g.lotes, hoy)?.id ?? '');
    setVerTodos(false);
  };
  const l = grupo?.lotes.find((x) => x.id === id);
  const vencido = Boolean(l?.vence && l.vence < hoy);
  const problema = l && (l.estado !== 'liberado' || vencido);
  const fueraPedido = Boolean(grupo && !sinPedido && !delPedido.includes(grupo.id));
  const listaLotes = grupo ? (verTodos ? grupo.lotes : grupo.lotes.slice(0, VISIBLES)) : [];
  // Si el lote elegido quedó fuera de los visibles, mostrarlo igual.
  if (l && !listaLotes.includes(l)) listaLotes.push(l);
  const restantes = grupo ? grupo.lotes.length - listaLotes.length : 0;

  const mosaico = (g: GrupoProducto) => (
    <label key={g.id} className={g.id === productoId ? 'elegido' : undefined}>
      <input type="radio" name="producto_inventario" value={g.id} checked={g.id === productoId} onChange={() => elegirProducto(g)} />
      <strong>{g.nombre}</strong>
      <span>{g.lotes.length === 1 ? '1 lote' : `${g.lotes.length} lotes`} · {toneladas(g.kg)}</span>
      {g.id === inicial && principales.length > 1 && <em>Vence antes</em>}
    </label>
  );

  return (
    <FormularioAccion accion={cargar} boton="Cargar al camión" clase="form-carga-inventario">
      <fieldset className="carga-inv-paso">
        <legend>
          <span>A · Producto <Req /></span>
          {!sinPedido && principales.length > 0 && (
            <small>Del pedido{principales.length > 1 ? ' (todas sus clases)' : ''}</small>
          )}
        </legend>
        {principales.length > 0 ? (
          <div className="carga-inv-productos">{principales.map(mosaico)}</div>
        ) : (
          <p className="nota-estimado">No hay lotes con saldo del producto del pedido. <Link href="/lotes/nuevo">Registre el lote</Link> o elija otro producto.</p>
        )}
        {otros.length > 0 && (
          verOtros || fueraPedido || principales.length === 0 ? (
            <>
              <p className="carga-inv-subtitulo">Otro producto (fuera del pedido)</p>
              <div className="carga-inv-productos">{otros.map(mosaico)}</div>
            </>
          ) : (
            <button type="button" className="boton-enlace" onClick={() => setVerOtros(true)}>
              + Otro producto (fuera del pedido): {otros.map((g) => g.nombre).join(', ')}
            </button>
          )
        )}
        {fueraPedido && (
          <p className="aviso-fuera" role="alert">{grupo!.nombre} no es el producto del pedido. Revise antes de cargar.</p>
        )}
      </fieldset>

      {grupo && (
        <fieldset className="carga-inv-paso">
          <legend>
            <span>B · Lote de {grupo.nombre} <Req /></span>
            <small>Primero los liberados que vencen antes</small>
          </legend>
          <div className="carga-inv-lotes">
            {listaLotes.map((x) => {
              const venc = Boolean(x.vence && x.vence < hoy);
              return (
                <label key={x.id} className={x.id === id ? 'elegido' : undefined}>
                  <input type="radio" name="lote_producido_id" value={x.id} required checked={x.id === id} onChange={() => setId(x.id)} />
                  <span className="carga-inv-lote-dato">
                    <strong>{x.codigo}{x.id === sugerido?.id && <span className="etiqueta carga-inv-sugerido">Sugerido</span>}</strong>
                    <small>Producción {fecha(x.fecha_produccion)} · vence {fecha(x.vence)}{x.nave ? ` · ${x.nave}` : ''}</small>
                  </span>
                  <span className={`etiqueta carga-inv-estado${x.estado === 'liberado' && !venc ? ' ok' : ''}`}>
                    {venc ? 'Vencido' : (ESTADO[x.estado] ?? x.estado)}
                  </span>
                  <span className="carga-inv-saldo">{saldo(x)}</span>
                </label>
              );
            })}
          </div>
          {restantes > 0 && (
            <button type="button" className="boton-enlace" onClick={() => setVerTodos(true)}>
              Ver {restantes === 1 ? 'el lote restante' : `los ${restantes} lotes restantes`} de {grupo.nombre}
            </button>
          )}
          {problema && (
            <p className={bloqueo ? 'mensaje-error' : 'aviso-fuera'} role="alert">
              El lote {l.codigo} está {[l.estado !== 'liberado' ? (ESTADO[l.estado] ?? l.estado).toLowerCase() : null, vencido ? 'vencido' : null].filter(Boolean).join(' y ')}.
              {bloqueo ? ' El bloqueo está activo: no se puede cargar.' : ' Se puede cargar, pero quedará una alerta en la misión.'}
            </p>
          )}
        </fieldset>
      )}

      <label className="carga-inv-cantidad"><span className="etiqueta-campo">C · Cantidad que sube ({l ? unidad(l.presentacion, 2) : 'sacos'}) <Req /></span>
        <input name="cantidad" inputMode="decimal" required autoComplete="off" placeholder={l?.presentacion === 'granel' ? 'Ej. 12.500' : 'Ej. 580'} />
        {l && <span className="ayuda-campo">Saldo del lote {l.codigo}: {saldo(l)}.{l.nave ? ` Está en ${l.nave}.` : ''}</span>}
      </label>
    </FormularioAccion>
  );
}
