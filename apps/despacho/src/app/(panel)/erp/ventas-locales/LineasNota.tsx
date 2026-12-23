'use client';
import { useEffect, useRef, useState } from 'react';
import { leerMonto } from '@/lib/erp';
import { bs, calcularLinea, RAZONES, razonesCredito, SIN_CREDITO, type CreditoCliente, clavePresentacion, MAX_LINEAS, PRESENTACIONES, resumenNota, unidadVenta, type LineaEscrita } from '@/lib/ventaLocal';
import IconoTrazo from '@/componentes/IconoTrazo';
import { ICONOS_VL } from './iconos';
import BotonEnviar from '../Envio';

export type PrecioPlanta = { producto_id: string; producto: string; presentacion: string; precio_saco: number | null };

const valorDe = (form: HTMLFormElement, n: string) => {
  const el = form.elements.namedItem(n);
  if (el instanceof RadioNodeList) return el.value;
  return el && 'value' in el ? String((el as unknown as { value: string }).value) : '';
};

/** Kilos por saco de cada presentación (para mostrar las toneladas de la línea). */
const KG: Record<string, number> = { saco_50: 50, saco_40: 40, big_bag_1200: 1200, granel: 1 };
const toneladas = (sacos: number, presentacion: string) => {
  const kg = KG[presentacion];
  return kg && sacos > 0 ? `= ${((sacos * kg) / 1000).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} t` : '';
};
const cifra = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

/**
 * Productos de la nota (hasta 10 filas; diseño v2, 20-dic-2026). El precio de lista sale de la planta (campo «unidad»);
 * el vendedor puede bajar el precio y ve el descuento al instante. Las 10 filas existen siempre (las vacías ocultas)
 * para que el borrador recupere lo escrito si el servidor devuelve un error. «Quitar» corre las filas de abajo hacia arriba.
 */
export function LineasNota({ precios, descuentoMax, disponibles = {} }: {
  precios: Record<string, PrecioPlanta[]>; descuentoMax: number;
  /** Sacos disponibles por «producto_id|presentacion» (lotes liberados con saldo); vacío si no se pudo leer. */
  disponibles?: Record<string, number>;
}) {
  const ref = useRef<HTMLDivElement>(null);
  // Con una sola planta, sus productos están desde el primer momento: el borrador los necesita para recuperar los elegidos tras un error.
  const [unidad, setUnidad] = useState(() => (Object.keys(precios).length === 1 ? Object.keys(precios)[0]! : ''));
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
  const deProducto = (id: string) => lista.find((p) => p.producto_id === id);
  const conPrecio = lista.filter((p) => p.precio_saco !== null);

  /** Quita la fila i: sube los valores de las filas de abajo y vacía la última. */
  const quitar = (i: number) => {
    const form = ref.current?.closest('form');
    if (!form) return;
    const campo = (n: string) => form.elements.namedItem(n) as HTMLInputElement | HTMLSelectElement | null;
    for (let j = i; j < MAX_LINEAS; j++) {
      for (const k of ['producto', 'sacos', 'precio']) {
        const a = campo(`${k}_${j}`);
        const b = j + 1 < MAX_LINEAS ? campo(`${k}_${j + 1}`) : null;
        if (a) a.value = b ? b.value : '';
      }
    }
    setVisibles((v) => Math.max(1, v - 1));
    form.dispatchEvent(new Event('input', { bubbles: true }));
  };

  return (
    <div ref={ref} className="vl-lineas">
      {!unidad ? <p className="erp-nota-firma">No hay planta habilitada para vender.</p>
        : conPrecio.length === 0 ? <p className="erp-nota-firma">La planta todavía no tiene precios de lista. Gerencia los carga en «Precios y plantas».</p> : null}
      <div className="vl-grilla" role="table" aria-label="Productos de la nota">
        <div className="vl-fila vl-fila-cabeza" role="row">
          <span role="columnheader">Producto</span><span role="columnheader" className="num">Cantidad</span>
          <span role="columnheader" className="num">Lista</span><span role="columnheader" className="num">Precio</span>
          <span role="columnheader" className="num">Desc.</span><span role="columnheader" className="num">Importe</span><span aria-hidden="true" />
        </div>
        {Array.from({ length: MAX_LINEAS }, (_, i) => {
          const f = filas[i] ?? { producto: '', sacos: '', precio: '' };
          const p = deProducto(f.producto);
          const l = p?.precio_saco ?? null;
          const sacos = leerMonto(f.sacos);
          const c = calcularLinea(l, leerMonto(f.precio), sacos);
          const fuera = c.descuento > descuentoMax;
          const disp = p ? disponibles[clavePresentacion(p.producto_id, p.presentacion)] : undefined;
          const falta = disp !== undefined && sacos !== null && sacos > disp;
          return (
            <div key={i} className="vl-fila" role="row" hidden={i >= visibles}>
              <div role="cell" className="vl-celda-producto">
                <select name={`producto_${i}`} aria-label={`Producto ${i + 1}`} defaultValue="" disabled={!unidad}>
                  <option value="">{i === 0 ? 'Elija el producto…' : '—'}</option>
                  {lista.map((x) => (
                    <option key={x.producto_id} value={x.producto_id} disabled={x.precio_saco === null}>
                      {x.producto} · {PRESENTACIONES[x.presentacion] ?? x.presentacion}{x.precio_saco === null ? ' (sin precio)' : ''}
                    </option>
                  ))}
                </select>
                {p && disp !== undefined ? <small className={falta ? 'vl-falta' : undefined}>Disponible: {disp.toLocaleString('es-BO')} {unidadVenta(p.presentacion)}{falta ? ' · no alcanza' : ''}</small> : null}
              </div>
              <div role="cell" className="num vl-celda-input">
                <input name={`sacos_${i}`} inputMode="numeric" aria-label={`Cantidad ${i + 1}, en ${unidadVenta(p?.presentacion)}`} className="vl-num" required={i === 0} />
                {p && sacos ? <small>{unidadVenta(p.presentacion)} {toneladas(sacos, p.presentacion)}</small> : p?.presentacion === 'granel' ? <small>kilos</small> : null}
              </div>
              <div role="cell" className="num vl-lista">{l !== null ? cifra(l) : '—'}</div>
              <div role="cell" className="num vl-celda-input">
                <input name={`precio_${i}`} inputMode="decimal" aria-label={`Precio por ${p?.presentacion === 'granel' ? 'kilo' : 'saco'} ${i + 1}`} className="vl-num"
                  placeholder={l !== null ? cifra(l) : ''} data-lista={l ?? ''} />
                {p && l !== null && !f.precio ? <small>A precio de lista</small> : null}
              </div>
              <div role="cell" className="num">
                {c.descuento > 0 ? <span className={`vl-etiqueta ${fuera ? 'espera' : 'ok'}`}>{c.descuento.toLocaleString('es-BO')} %</span> : <span className="vl-guion">—</span>}
              </div>
              <div role="cell" className="num vl-importe">{f.producto && c.importe ? cifra(c.importe) : '—'}</div>
              <div role="cell">
                <button type="button" className="vl-quitar" onClick={() => quitar(i)} aria-label={`Quitar producto ${i + 1}`} title="Quitar"
                  hidden={visibles === 1 && !f.producto && !f.sacos && !f.precio}>
                  <IconoTrazo d={ICONOS_VL.basura} tamano={16} />
                </button>
              </div>
            </div>
          );
        })}
      </div>
      {visibles < MAX_LINEAS && (
        <button type="button" className="vl-agregar" onClick={() => setVisibles((v) => Math.min(MAX_LINEAS, v + 1))}>
          <IconoTrazo d={ICONOS_VL.mas} tamano={16} /> Agregar producto <small>(hasta {MAX_LINEAS})</small>
        </button>
      )}
      <p className="vl-aviso-oro"><IconoTrazo d={ICONOS_VL.info} tamano={16} />
        <span>Hasta {descuentoMax.toLocaleString('es-BO')} % de descuento lo decide el vendedor. Si una línea pasa del {descuentoMax.toLocaleString('es-BO')} %, la nota espera la aprobación de gerencia antes de ir a caja.</span>
      </p>
    </div>
  );
}

/** Lo que decide el camino de la nota, leído del formulario mientras se escribe. */
type Situacion = { r: ReturnType<typeof resumenNota>; credito: boolean; razones: string[]; kg: number; granel: number };
type DatosNota = { precios: Record<string, PrecioPlanta[]>; descuentoMax: number; /** Nulo: no se pudo leer el crédito. */ creditos: Record<string, CreditoCliente> | null };

function useNota(ref: React.RefObject<HTMLElement | null>, { precios, descuentoMax, creditos }: DatosNota): Situacion {
  const [s, setS] = useState<Situacion>({ r: resumenNota([], descuentoMax), credito: false, razones: [], kg: 0, granel: 0 });
  useEffect(() => {
    const form = ref.current?.closest('form');
    if (!form) return;
    const calcular = () => {
      const lista = precios[valorDe(form, 'unidad')] ?? [];
      const lineas: LineaEscrita[] = [];
      let kg = 0;
      let granel = 0;
      for (let i = 0; i < MAX_LINEAS; i++) {
        const prod = valorDe(form, `producto_${i}`);
        if (!prod) continue;
        const p = lista.find((x) => x.producto_id === prod);
        const sacos = leerMonto(valorDe(form, `sacos_${i}`));
        lineas.push({ lista: p?.precio_saco ?? null, precio: leerMonto(valorDe(form, `precio_${i}`)), sacos });
        if (p && sacos && sacos > 0) kg += Math.floor(sacos) * (KG[p.presentacion] ?? 0);
        if (p?.presentacion === 'granel' && sacos && sacos > 0) granel += Math.floor(sacos);
      }
      const r = resumenNota(lineas, descuentoMax);
      const credito = valorDe(form, 'forma_pago') === 'credito';
      const cliente = valorDe(form, 'cliente_tipo') === 'ocasional' ? '' : valorDe(form, 'tercero');
      setS({ r, credito, kg, granel, razones: credito && cliente && creditos ? razonesCredito(creditos[cliente] ?? SIN_CREDITO, r.total) : [] });
    };
    calcular();
    form.addEventListener('input', calcular);
    form.addEventListener('change', calcular);
    return () => { form.removeEventListener('input', calcular); form.removeEventListener('change', calcular); };
  }, [ref, precios, descuentoMax, creditos]);
  return s;
}

/** Aviso junto a la forma de pago: dice antes de guardar si el crédito sigue directo o lo autoriza gerencia, y por qué. */
export function AvisoCredito(datos: DatosNota) {
  const ref = useRef<HTMLDivElement>(null);
  const { credito, razones } = useNota(ref, datos);
  return (
    <div ref={ref} role="status" className="vl-aviso-credito">
      {!credito ? null : !datos.creditos ? <div className="vl-estado espera"><IconoTrazo d={ICONOS_VL.espera} tamano={16} /><span><b>No se pudo leer el crédito del cliente</b>Se revisa al guardar: si hace falta, la nota espera la autorización de gerencia.</span></div>
        : razones.length > 0 ? (
          <div className="vl-estado espera"><IconoTrazo d={ICONOS_VL.espera} tamano={16} />
            <span><b>Crédito pendiente de autorización</b>{razones.map((x) => RAZONES[x]).join(' · ')}. Puede registrar la solicitud: gerencia la autoriza o la rechaza, y hasta entonces no se carga ni genera deuda.</span></div>
        ) : null}
    </div>
  );
}

/** Botón de registro: dice lo que va a pasar, no lo mismo para una venta que para una solicitud de crédito. */
export function BotonNota(datos: DatosNota) {
  const ref = useRef<HTMLSpanElement>(null);
  const { credito, razones } = useNota(ref, datos);
  return <><span ref={ref} hidden /><BotonEnviar texto={credito && razones.length > 0 ? 'Solicitar autorización de crédito' : credito ? 'Registrar venta a crédito' : 'Registrar venta al contado'} /></>;
}

/** Resumen de la nota en el panel derecho (diseño v2): total grande, desglose, si va directo a caja o espera a gerencia, y los pasos. */
export function ResumenNota({ numero, fecha, ...datos }: DatosNota & { numero: string; fecha: string }) {
  const ref = useRef<HTMLDivElement>(null);
  const { r, credito, razones, kg, granel: kgGranel } = useNota(ref, datos);
  const toneladasTotal = kg / 1000;
  const max = datos.descuentoMax.toLocaleString('es-BO');
  const espera = r.aprobacion || razones.length > 0;
  return (
    <div ref={ref} className="vl-resumen">
      <div className="vl-resumen-cabeza"><span>Total de la nota</span><span>{numero}</span></div>
      <div className="vl-resumen-total">
        <span className="erp-total">{bs(r.total)}</span>
        <small>Sin IVA{r.sacos > kgGranel || kgGranel === 0 ? ` · ${(r.sacos - kgGranel).toLocaleString('es-BO')} sacos` : ''}{kgGranel > 0 ? ` · ${kgGranel.toLocaleString('es-BO')} kg a granel` : ''}{toneladasTotal > 0 ? ` · ${toneladasTotal.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} t` : ''}</small>
      </div>
      <hr />
      <div className="erp-resumen-fila"><span>A precio de lista</span><span>{bs(r.totalLista)}</span></div>
      <div className="erp-resumen-fila"><span>Descuento{r.descuento > 0 ? ` (máx. ${r.mayorDescuento.toLocaleString('es-BO')} %)` : ''}</span>
        <span className={r.descuento > 0 ? 'vl-menos' : undefined}>{r.descuento > 0 ? `− ${bs(r.descuento)}` : '—'}</span></div>
      <div className="erp-resumen-fila"><span>Fecha</span><span>{fecha}</span></div>
      {espera
        ? <div className="vl-estado espera"><IconoTrazo d={ICONOS_VL.espera} tamano={16} /><span><b>Espera aprobación de gerencia</b>{[r.aprobacion ? `El descuento pasa del ${max} %` : '', ...razones.map((x) => RAZONES[x])].filter(Boolean).join(' · ')}. No va a caja ni a carga hasta que gerencia apruebe.</span></div>
        : credito
          ? <div className="vl-estado espera"><IconoTrazo d={ICONOS_VL.reloj} tamano={16} /><span><b>Venta a crédito</b>{datos.creditos ? 'Dentro del crédito disponible del cliente: pasa directo a almacén.' : 'Si el cliente no tiene crédito disponible, espera la autorización de gerencia.'}</span></div>
          : <div className="vl-estado ok"><IconoTrazo d={ICONOS_VL.listo} tamano={16} /><span><b>Pasa directo a Caja del día</b>{r.descuento > 0 ? `Descuento dentro del ${max} %. ` : ''}No necesita aprobación.</span></div>}
      <div className="vl-pasos">
        <b>Qué pasa al registrar</b>
        <ol>
          {espera ? <li>Gerencia la aprueba o la rechaza en Aprobaciones.</li> : null}
          <li>{credito ? 'Queda la cuenta por cobrar del cliente.' : 'La contadora cobra en Caja del día.'}</li>
          <li>Almacén carga los sacos.</li>
          <li>Portería revisa la nota y deja salir.</li>
        </ol>
      </div>
    </div>
  );
}
