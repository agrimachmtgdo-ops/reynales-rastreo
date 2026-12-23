'use client';
import { useState } from 'react';
import type { LineaTexto } from '../acciones';

export const VACIO: LineaTexto = { clase: 'producto', codigo: '', descripcion: '', producto_id: '', unidad: '', cantidad: '', kg_unidad: '', precio: '', descuento: '', importe: '' };
/** Kilos que dice la propia unidad. Las demás (quintal, bolsa, unidad) las aclara la persona: no se suponen. */
export const kilosDe = (unidad: string): string => { const u = unidad.normalize('NFD').replace(/[\u0300-\u036f]/g, '').trim().toUpperCase(); return /^(KILOGRAMOS?|KILOS?|KGS?\.?)$/.test(u) ? '1' : /^(TONELADAS?( METRICAS?)?|TM|TN|T)\.?$/.test(u) ? '1000' : ''; };

/** Los renglones de la factura. Viajan juntos en un campo oculto; la base vuelve a hacer las cuentas. */
export default function Renglones({ iniciales, productos }: { iniciales: LineaTexto[]; productos: { id: string; nombre: string }[] }) {
  const [xs, setXs] = useState<LineaTexto[]>(iniciales.length ? iniciales : [VACIO]);
  const poner = (i: number, k: keyof LineaTexto, v: string) => setXs(xs.map((x, j) => (j === i ? { ...x, [k]: v } : x)));
  const campo = (i: number, k: keyof LineaTexto, etiqueta: string, max: number, cifra = false) => (
    <label className={`gd-r-${k}`}>{etiqueta}<input value={xs[i]![k]} maxLength={max} inputMode={cifra ? 'decimal' : undefined} autoComplete="off" onChange={(e) => poner(i, k, e.target.value)} /></label>);
  return (
    <fieldset className="gd-renglones"><legend>Productos de la factura</legend>
      <input type="hidden" name="lineas" value={JSON.stringify(xs.filter((x) => x.descripcion || x.cantidad || x.importe))} />
      {xs.map((x, i) => {
        const kg = kilosDe(x.unidad);
        return (
          <div key={i} className="gd-renglon" role="group" aria-label={`Renglón ${i + 1}`}>
            {campo(i, 'descripcion', 'Descripción', 300)}{campo(i, 'cantidad', 'Cantidad', 20, true)}{campo(i, 'unidad', 'Unidad', 40)}{campo(i, 'precio', 'Precio unitario', 20, true)}{campo(i, 'descuento', 'Descuento', 20, true)}{campo(i, 'importe', 'Importe', 20, true)}
            <label className="gd-r-producto_id">Producto del ERP<select value={x.clase === 'servicio' ? 'servicio' : x.producto_id} onChange={(e) => setXs(xs.map((y, j) => (j === i ? { ...y, clase: e.target.value === 'servicio' ? 'servicio' : 'producto', producto_id: e.target.value === 'servicio' ? '' : e.target.value } : y)))}>
              <option value="">Sin relacionar</option>{productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}<option value="servicio">No es producto: flete o servicio</option></select></label>
            {x.clase === 'producto' && !kg && x.unidad ? campo(i, 'kg_unidad', `Kilos por ${x.unidad.toLowerCase()}`, 20, true) : null}
            {xs.length > 1 ? <button type="button" className="boton secundario boton-chico" onClick={() => setXs(xs.filter((_, j) => j !== i))}>Quitar</button> : null}
          </div>);
      })}
      <button type="button" className="boton secundario boton-chico" onClick={() => setXs([...xs, VACIO])}>Agregar renglón</button>
    </fieldset>
  );
}
