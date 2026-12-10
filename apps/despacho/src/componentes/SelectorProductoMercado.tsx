'use client';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';

/**
 * Lista desplegable de productos vigilados en la SUNAT (Compradores y Precios → Mercado).
 * Al elegir uno, recarga la página con ?sub=…, conservando los demás filtros.
 */
export default function SelectorProductoMercado({ productos, actual, conservar }: {
  productos: { subpartida: string; nombre: string }[];
  actual: string;
  /** Otros parámetros de la dirección que se mantienen (aduanas, relación, semanas…). */
  conservar?: Record<string, string | null | undefined>;
}) {
  return (
    <FiltrosAutomaticos className="mer-selector-producto">
      <label>
        <span>Producto</span>
        <select name="sub" defaultValue={actual} data-auto>
          {productos.map((p) => <option key={p.subpartida} value={p.subpartida}>{p.nombre}</option>)}
        </select>
      </label>
      {Object.entries(conservar ?? {}).map(([k, v]) => (v ? <input key={k} type="hidden" name={k} value={v} /> : null))}
    </FiltrosAutomaticos>
  );
}
