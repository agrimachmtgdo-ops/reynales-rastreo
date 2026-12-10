'use client';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';

/**
 * Lista desplegable de productos vigilados en la SUNAT (Compradores y Precios → Mercado).
 * Al elegir uno, recarga la página con ?sub=…, conservando los demás filtros.
 */
export default function SelectorProductoMercado({ productos, actual, conservar }: {
  /** Con «vendemos», la lista se separa en productos de Reynales y otros (solo mercado). */
  productos: { subpartida: string; nombre: string; vendemos?: boolean }[];
  actual: string;
  /** Otros parámetros de la dirección que se mantienen (aduanas, relación, semanas…). */
  conservar?: Record<string, string | null | undefined>;
}) {
  return (
    <FiltrosAutomaticos className="mer-selector-producto">
      <label>
        <span>Producto</span>
        <select name="sub" defaultValue={actual} data-auto>
          {productos.some((p) => p.vendemos)
            ? <>
                <optgroup label="Productos que vendemos">
                  {productos.filter((p) => p.vendemos).map((p) => <option key={p.subpartida} value={p.subpartida}>{p.nombre}</option>)}
                </optgroup>
                <optgroup label="Otros (solo información de mercado)">
                  {productos.filter((p) => !p.vendemos).map((p) => <option key={p.subpartida} value={p.subpartida}>{p.nombre}</option>)}
                </optgroup>
              </>
            : productos.map((p) => <option key={p.subpartida} value={p.subpartida}>{p.nombre}</option>)}
        </select>
      </label>
      {Object.entries(conservar ?? {}).map(([k, v]) => (v ? <input key={k} type="hidden" name={k} value={v} /> : null))}
    </FiltrosAutomaticos>
  );
}
