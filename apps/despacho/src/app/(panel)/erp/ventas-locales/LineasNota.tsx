'use client';
import { useEffect, useRef, useState } from 'react';
import { leerMonto } from '@/lib/erp';
import { bs, calcularLinea, MAX_LINEAS, PRESENTACIONES, resumenNota, type LineaEscrita } from '@/lib/ventaLocal';

export type PrecioPlanta = { producto_id: string; producto: string; presentacion: string; precio_saco: number | null };

const valorDe = (form: HTMLFormElement, n: string) => {
  const el = form.elements.namedItem(n);
  if (el instanceof RadioNodeList) return el.value;
  return el && 'value' in el ? String((el as unknown as { value: string }).value) : '';
};

/**
 * Productos de la nota (hasta 10 filas). El precio de lista sale de la planta elegida (campo «unidad»); el vendedor puede
 * bajar el precio y ve el descuento al instante. Las 10 filas existen siempre (las vacías ocultas) para que el borrador
 * recupere lo escrito si el servidor devuelve un error.
 */
export function LineasNota({ precios, descuentoMax }: { precios: Record<string, PrecioPlanta[]>; descuentoMax: number }) {
  const ref = useRef<HTMLDivElement>(null);
  const [unidad, setUnidad] = useState('');
  const [visibles, setVisibles] = useState(1);
  const [filas, setFilas] = useState<{ producto: string; sacos: string; precio: string }[]>([]);

  useEffect(() => {
    const form = ref.current?.closest('form');
    if (!form) return;
    const leer = () => {
      setUnidad(valorDe(form, 'unidad'));
      const f = Array.from({ length: MAX_LINEAS }, (_, i) => ({
        producto: valorDe(form, `producto_${i}`), sacos: valorDe(form, `sacos_${i}`), precio: valorDe(form, `precio_${i}`),
      }));
      setFilas(f);
      const ultima = f.reduce((m, x, i) => (x.producto ? i + 1 : m), 0);
      setVisibles((v) => Math.max(v, ultima, 1));
    };
    leer();
    form.addEventListener('input', leer);
    form.addEventListener('change', leer);
    return () => { form.removeEventListener('input', leer); form.removeEventListener('change', leer); };
  }, []);

  const lista = precios[unidad] ?? [];
  const precioDe = (id: string) => lista.find((p) => p.producto_id === id)?.precio_saco ?? null;
  const conPrecio = lista.filter((p) => p.precio_saco !== null);

  return (
    <div ref={ref} className="vl-lineas">
      {!unidad ? <p className="ayuda">Elija primero la planta: cada planta tiene su lista de precios.</p>
        : conPrecio.length === 0 ? <p className="erp-nota-firma">Esta planta todavía no tiene precios de lista. Gerencia los carga en «Precios y plantas».</p> : null}
      <div className="erp-tabla-envoltura">
        <table className="erp-tabla vl-tabla-lineas">
          <thead>
            <tr><th>Producto</th><th className="num">Sacos</th><th className="num">Precio de lista</th><th className="num">Precio por saco</th><th className="num">Descuento</th><th className="num">Importe</th></tr>
          </thead>
          <tbody>
            {Array.from({ length: MAX_LINEAS }, (_, i) => {
              const f = filas[i] ?? { producto: '', sacos: '', precio: '' };
              const l = precioDe(f.producto);
              const c = calcularLinea(l, leerMonto(f.precio), leerMonto(f.sacos));
              const fuera = c.descuento > descuentoMax;
              return (
                <tr key={i} hidden={i >= visibles}>
                  <td>
                    <select name={`producto_${i}`} aria-label={`Producto ${i + 1}`} defaultValue="" disabled={!unidad}>
                      <option value="">{i === 0 ? 'Elija…' : '—'}</option>
                      {lista.map((p) => (
                        <option key={p.producto_id} value={p.producto_id} disabled={p.precio_saco === null}>
                          {p.producto} · {PRESENTACIONES[p.presentacion] ?? p.presentacion}{p.precio_saco === null ? ' (sin precio)' : ''}
                        </option>
                      ))}
                    </select>
                  </td>
                  <td className="num"><input name={`sacos_${i}`} inputMode="numeric" aria-label={`Sacos ${i + 1}`} className="vl-num" required={i === 0} /></td>
                  <td className="num">{l !== null ? bs(l) : '—'}</td>
                  <td className="num">
                    <input name={`precio_${i}`} inputMode="decimal" aria-label={`Precio por saco ${i + 1}`} className="vl-num"
                      placeholder={l !== null ? String(l).replace('.', ',') : ''} data-lista={l ?? ''} />
                  </td>
                  <td className="num">{c.descuento > 0 ? <span className={fuera ? 'vl-fuera' : undefined}>{c.descuento.toLocaleString('es-BO')} %</span> : '—'}</td>
                  <td className="num"><strong>{f.producto && c.importe ? bs(c.importe) : '—'}</strong></td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
      {visibles < MAX_LINEAS && (
        <button type="button" className="boton secundario boton-chico" onClick={() => setVisibles((v) => Math.min(MAX_LINEAS, v + 1))}>+ Agregar producto</button>
      )}
      <p className="ayuda">Deje el precio vacío para vender al precio de lista. Precios en Bs por saco, sin IVA. Hasta {descuentoMax.toLocaleString('es-BO')} % de descuento lo decide el vendedor; más, lo aprueba gerencia.</p>
    </div>
  );
}

/** Resumen de la nota en el panel derecho: total, descuento y si gerencia debe aprobar. */
export function ResumenNota({ precios, descuentoMax }: { precios: Record<string, PrecioPlanta[]>; descuentoMax: number }) {
  const ref = useRef<HTMLDivElement>(null);
  const [r, setR] = useState(resumenNota([], descuentoMax));
  const [credito, setCredito] = useState(false);
  useEffect(() => {
    const form = ref.current?.closest('form');
    if (!form) return;
    const calcular = () => {
      const lista = precios[valorDe(form, 'unidad')] ?? [];
      const lineas: LineaEscrita[] = [];
      for (let i = 0; i < MAX_LINEAS; i++) {
        const prod = valorDe(form, `producto_${i}`);
        if (!prod) continue;
        lineas.push({ lista: lista.find((p) => p.producto_id === prod)?.precio_saco ?? null,
          precio: leerMonto(valorDe(form, `precio_${i}`)), sacos: leerMonto(valorDe(form, `sacos_${i}`)) });
      }
      setR(resumenNota(lineas, descuentoMax));
      setCredito(valorDe(form, 'forma_pago') === 'credito');
    };
    calcular();
    form.addEventListener('input', calcular);
    form.addEventListener('change', calcular);
    return () => { form.removeEventListener('input', calcular); form.removeEventListener('change', calcular); };
  }, [precios, descuentoMax]);
  return (
    <div ref={ref} className="vl-resumen">
      <span className="erp-total">{bs(r.total)}</span>
      <p className="ayuda">Total sin IVA · {r.sacos.toLocaleString('es-BO')} sacos</p>
      <div className="erp-resumen-fila"><span>A precio de lista</span><span>{bs(r.totalLista)}</span></div>
      <div className="erp-resumen-fila"><span>Descuento</span><span>{r.descuento > 0 ? `${bs(r.descuento)} · hasta ${r.mayorDescuento.toLocaleString('es-BO')} %` : '—'}</span></div>
      {r.aprobacion
        ? <p className="erp-nota-firma">✎ El descuento pasa del {descuentoMax.toLocaleString('es-BO')} %: la nota espera la aprobación de gerencia.</p>
        : credito
          ? <p className="erp-nota-firma">✎ A crédito: si el cliente no tiene límite libre, la nota espera la aprobación de gerencia.</p>
          : <p className="ayuda">Al contado: la contadora cobra antes de cargar.</p>}
    </div>
  );
}
