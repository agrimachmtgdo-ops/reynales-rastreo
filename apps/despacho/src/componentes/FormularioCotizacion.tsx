'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useRef, useState, useTransition, type FormEvent } from 'react';
import { Req } from './Obligatorio';
import { guardarCotizacion, type DatosCotizacion } from '@/app/(panel)/pedidos/cotizaciones/acciones';
import { INCOTERMS, plural, TONELADAS_POR_CAMION } from '@/lib/pedidos';
import { etiquetaProducto } from '@/lib/productos';
import { dinero, MEDIOS_PAGO_COMERCIAL, SEGUROS, TERMINOS_PAGO } from '@/lib/comercial';
import { ayudaIncoterm, precioNeto, sumarDiasHabiles, hoyLaPaz, type Descuento } from '@/lib/cotizaciones';

export interface ProductoCotizable { id: string; nombre: string; codigo: string | null; presentacion: string | null; partida_arancelaria: string | null; ficha: string | null }
export interface PrecioReferencia { precio_lista: number | null; precio_piso: number | null; incoterm: string | null; vigente_hasta?: string | null }
interface Opcion { id: string; nombre: string }
interface ErrorForm { campo: string; mensaje: string }

const FRECUENTES = ['CPT', 'FCA', 'FOB'];
const num = (v: string) => {
  const t = v.trim();
  if (!t) return null;
  const n = Number(t.includes(',') ? t.replace(/\./g, '').replace(',', '.') : t);
  return Number.isFinite(n) ? n : null;
};
const aTexto = (n: number | null | undefined) => (n == null ? '' : String(n).replace('.', ','));
const fechaCorta = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'UTC' });

type Campos = 'cliente_id' | 'contacto' | 'producto_id' | 'presentacion' | 'toneladas' | 'tolerancia_pct' | 'incoterm' | 'lugar_id' | 'despacho_desde'
  | 'despacho_hasta' | 'precio_base' | 'moneda' | 'terminos_pago' | 'anticipo_pct' | 'saldo_dias' | 'medio_pago' | 'seguro'
  | 'recargo_pct_semana' | 'recargo_tope_pct' | 'validez_dias' | 'proximo_seguimiento' | 'nota_interna';

/**
 * Cotización (= proforma), diseño «Nueva cotización - v1»: cuatro bloques y un resumen lateral con el total,
 * el precio neto frente al piso y lo que se adjunta. Guardar deja un borrador; «Emitir» le da número y la fija.
 */
export default function FormularioCotizacion({
  id, inicial, descuentosIniciales = [], numeroAnterior, clientes, productos, lugares, precios, tipoCambio, validez, recargo, siguienteNumero, feriados,
}: {
  id: string | null;
  inicial?: Partial<DatosCotizacion>;
  descuentosIniciales?: Descuento[];
  /** «138/26» si es una nueva versión de una proforma ya numerada. */
  numeroAnterior?: string | null;
  clientes: Opcion[];
  productos: ProductoCotizable[];
  lugares: Opcion[];
  precios: Record<string, PrecioReferencia>;
  tipoCambio: number | null;
  validez: number;
  recargo: { pct_semana: number; tope_pct: number };
  siguienteNumero: string;
  feriados: string[];
}) {
  const router = useRouter();
  const [d, setD] = useState<Record<Campos, string>>({
    cliente_id: inicial?.cliente_id ?? '',
    contacto: inicial?.contacto ?? '',
    producto_id: inicial?.producto_id ?? '',
    presentacion: inicial?.presentacion ?? '',
    toneladas: aTexto(inicial?.toneladas),
    tolerancia_pct: aTexto(inicial?.tolerancia_pct),
    incoterm: inicial?.incoterm ?? 'FCA',
    lugar_id: inicial?.lugar_id ?? '',
    despacho_desde: inicial?.despacho_desde ?? '',
    despacho_hasta: inicial?.despacho_hasta ?? '',
    precio_base: aTexto(inicial?.precio_base),
    moneda: inicial?.moneda ?? 'USD',
    terminos_pago: inicial?.terminos_pago ?? 'anticipado',
    anticipo_pct: aTexto(inicial?.anticipo_pct),
    saldo_dias: inicial?.saldo_dias != null ? String(inicial.saldo_dias) : '',
    medio_pago: inicial?.medio_pago ?? 'transferencia',
    seguro: inicial?.seguro ?? 'comprador',
    recargo_pct_semana: aTexto(inicial?.recargo_pct_semana ?? recargo.pct_semana),
    recargo_tope_pct: aTexto(inicial?.recargo_tope_pct ?? recargo.tope_pct),
    validez_dias: String(inicial?.validez_dias ?? validez),
    proximo_seguimiento: inicial?.proximo_seguimiento ? inicial.proximo_seguimiento.slice(0, 16) : '',
    nota_interna: inicial?.nota_interna ?? '',
  });
  const [descuentos, setDescuentos] = useState<{ concepto: string; tipo: 'monto_t' | 'pct'; valor: string }[]>(
    descuentosIniciales.map((x) => ({ concepto: x.concepto, tipo: x.tipo, valor: aTexto(x.valor) })));
  const [errores, setErrores] = useState<ErrorForm[]>([]);
  const [mensaje, setMensaje] = useState<string | null>(null);
  const [pendiente, iniciar] = useTransition();
  const resumen = useRef<HTMLDivElement>(null);

  const cambiar = (k: Campos, v: string) => setD((x) => ({ ...x, [k]: v }));
  const producto = productos.find((p) => p.id === d.producto_id);
  /** Precio vigente hoy para el producto y el Incoterm elegidos. */
  const ref = d.producto_id ? precios[`${d.producto_id}|${d.incoterm}`] : undefined;
  const lugar = lugares.find((l) => l.id === d.lugar_id);
  const ton = num(d.toneladas) ?? 0;
  const base = num(d.precio_base) ?? 0;
  const tol = num(d.tolerancia_pct);
  const desc: Descuento[] = descuentos.map((x) => ({ concepto: x.concepto, tipo: x.tipo, valor: num(x.valor) ?? 0 })).filter((x) => x.valor > 0);
  const neto = precioNeto(base, desc);
  const total = neto * ton;
  const moneda = d.moneda === 'BOB' ? 'BOB' : 'USD';
  const piso = ref?.precio_piso != null ? Number(ref.precio_piso) : null;
  const bajoPiso = moneda === 'USD' && piso != null && base > 0 && neto < piso;
  const camiones = ton > 0 ? Math.max(1, Math.ceil(ton / (TONELADAS_POR_CAMION * 1.05))) : 0;
  const sacos = producto?.presentacion?.match(/(\d+)\s*kg/i) ? Math.round((ton * 1000) / Number(producto.presentacion.match(/(\d+)\s*kg/i)![1])) : null;
  const venceHabil = sumarDiasHabiles(hoyLaPaz(), Number(d.validez_dias) || validez, new Set(feriados));
  // La validez no pasa del último día de despacho (la base de datos la corta igual al emitir).
  const vence = d.despacho_hasta && d.despacho_hasta < venceHabil ? d.despacho_hasta : venceHabil;
  const venceCortada = vence !== venceHabil;

  function validar(): ErrorForm[] {
    const e: ErrorForm[] = [];
    if (!d.cliente_id) e.push({ campo: 'cliente_id', mensaje: 'Elija el cliente.' });
    if (!d.producto_id) e.push({ campo: 'producto_id', mensaje: 'Elija el producto.' });
    if (!(ton > 0)) e.push({ campo: 'toneladas', mensaje: 'Anote las toneladas.' });
    if (!d.lugar_id) e.push({ campo: 'lugar_id', mensaje: 'Elija el lugar de entrega.' });
    if (!d.despacho_hasta) e.push({ campo: 'despacho_hasta', mensaje: 'Anote hasta qué fecha se despacha.' });
    if (d.despacho_desde && d.despacho_hasta && d.despacho_desde > d.despacho_hasta) e.push({ campo: 'despacho_desde', mensaje: '«Desde» no puede ser posterior a «Hasta».' });
    const hoy = hoyLaPaz();
    if (d.despacho_desde && d.despacho_desde < hoy) e.push({ campo: 'despacho_desde', mensaje: 'El despacho no puede empezar antes de hoy (la proforma se emite con fecha de hoy o posterior).' });
    if (d.despacho_hasta && d.despacho_hasta < hoy) e.push({ campo: 'despacho_hasta', mensaje: 'El despacho no puede terminar antes de hoy.' });
    if (!(base > 0)) e.push({ campo: 'precio_base', mensaje: 'Anote el precio base por tonelada.' });
    if (base > 0 && neto <= 0) e.push({ campo: 'precio_base', mensaje: 'Los descuentos dejan el precio en cero o menos.' });
    descuentos.forEach((x, i) => {
      if ((x.concepto.trim() || x.valor.trim()) && (x.concepto.trim().length < 2 || !((num(x.valor) ?? 0) > 0))) {
        e.push({ campo: `descuento-${i}`, mensaje: `Descuento ${i + 1}: complete el concepto y el valor.` });
      }
    });
    if (d.terminos_pago === 'anticipo_y_saldo') {
      const a = num(d.anticipo_pct);
      if (a == null || a <= 0 || a >= 100) e.push({ campo: 'anticipo_pct', mensaje: 'El anticipo va entre 1 % y 99 %.' });
      if (d.saldo_dias === '') e.push({ campo: 'saldo_dias', mensaje: 'Anote en cuántos días se paga el saldo (0 = antes de cada embarque).' });
    }
    if (d.terminos_pago === 'credito' && !((num(d.saldo_dias) ?? 0) > 0)) e.push({ campo: 'saldo_dias', mensaje: 'Con crédito, anote el plazo en días.' });
    return e;
  }

  function enviar(emitir: boolean) {
    setMensaje(null);
    const e = validar();
    setErrores(e);
    if (e.length) { setTimeout(() => resumen.current?.focus(), 0); return; }
    if (emitir && !window.confirm(bajoPiso
      ? 'El precio neto queda bajo el piso: la cotización pasa a gerencia para su autorización (si usted es administrador o gerencia, se guarda y la emite desde la ficha anotando el motivo). ¿Continuar?'
      : 'Al emitir recibe su número y los datos quedan fijos (para cambiarlos se crea otra versión). ¿Emitir?')) return;
    const datos: DatosCotizacion = {
      cliente_id: d.cliente_id, contacto: d.contacto.trim() || null, producto_id: d.producto_id, presentacion: d.presentacion.trim() || null,
      toneladas: ton, tolerancia_pct: tol, incoterm: d.incoterm, lugar_id: d.lugar_id, despacho_desde: d.despacho_desde || null,
      despacho_hasta: d.despacho_hasta, precio_base: base, moneda, terminos_pago: d.terminos_pago, anticipo_pct: num(d.anticipo_pct),
      saldo_dias: num(d.saldo_dias), medio_pago: d.medio_pago, seguro: d.seguro, recargo_pct_semana: num(d.recargo_pct_semana),
      recargo_tope_pct: num(d.recargo_tope_pct), validez_dias: num(d.validez_dias),
      proximo_seguimiento: d.proximo_seguimiento ? new Date(d.proximo_seguimiento).toISOString() : null, nota_interna: d.nota_interna.trim() || null,
    };
    iniciar(async () => {
      const r = await guardarCotizacion(id, datos, desc, emitir);
      if (r.ok) router.push(`/pedidos/cotizaciones/${r.id}`);
      else {
        setMensaje(r.mensaje);
        if (r.id && !id) router.replace(`/pedidos/cotizaciones/${r.id}/editar`);
      }
    });
  }
  const alEnviar = (ev: FormEvent<HTMLFormElement>) => { ev.preventDefault(); enviar(false); };
  const err = (campo: string) => errores.find((x) => x.campo === campo)?.mensaje;
  const aviso = (campo: string) => (err(campo) ? <span className="error-campo" id={`error-${campo}`}>{err(campo)}</span> : null);
  const p = (campo: Campos) => ({
    id: campo, name: campo, value: d[campo],
    'aria-invalid': err(campo) ? true : undefined, 'aria-describedby': err(campo) ? `error-${campo}` : undefined,
  });
  const ayuda = ayudaIncoterm(d.incoterm, lugar?.nombre ?? '');

  return (
    <form onSubmit={alEnviar} noValidate className="formulario-pedido formulario-cotizacion">
      <div className="campos-pedido">
        {mensaje && <div role="alert" className="mensaje-error">{mensaje}</div>}
        {errores.length > 0 && (
          <div className="resumen-errores" ref={resumen} tabIndex={-1} role="alert" aria-labelledby="titulo-errores">
            <strong id="titulo-errores">Corrija {errores.length === 1 ? 'este dato' : `estos ${errores.length} datos`}:</strong>
            <ul>{errores.map((x) => <li key={x.campo}><a href={`#${x.campo}`}>{x.mensaje}</a></li>)}</ul>
          </div>
        )}

        <fieldset className="seccion-pedido">
          <legend><span className="paso-cotizacion" aria-hidden="true">1</span><span><strong>Cliente y producto</strong></span></legend>
          <div className="rejilla rejilla-cot-1">
            <label>Cliente <Req />
              <select {...p('cliente_id')} onChange={(e) => cambiar('cliente_id', e.target.value)} disabled={!!numeroAnterior}>
                <option value="">Seleccione…</option>
                {clientes.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
              </select>
              {aviso('cliente_id') ?? (numeroAnterior && <span className="ayuda-campo">Una nueva versión mantiene el cliente.</span>)}
            </label>
            <label>Contacto
              <input {...p('contacto')} maxLength={120} placeholder="Ej. Juana Quispe" onChange={(e) => cambiar('contacto', e.target.value)} />
            </label>
          </div>
          <div className="rejilla rejilla-cot-2">
            <label>Producto <Req />
              <select {...p('producto_id')} onChange={(e) => { cambiar('producto_id', e.target.value); const r = precios[`${e.target.value}|${d.incoterm}`]; if (r?.precio_lista && !d.precio_base) cambiar('precio_base', aTexto(r.precio_lista)); }}>
                <option value="">Seleccione…</option>
                {productos.map((x) => <option key={x.id} value={x.id}>{etiquetaProducto(x)}</option>)}
              </select>
              {aviso('producto_id') ?? (producto && (
                <span className="ayuda-campo">
                  {producto.partida_arancelaria ? `NANDINA ${producto.partida_arancelaria}` : 'Sin partida NANDINA en Catálogos'}
                  {' · '}{producto.ficha ? 'la ficha técnica se adjunta sola' : 'sin ficha técnica cargada'}
                </span>
              ))}
            </label>
            <label>Toneladas <Req />
              <input {...p('toneladas')} inputMode="decimal" placeholder="Ej. 29" onChange={(e) => cambiar('toneladas', e.target.value)} />
              {aviso('toneladas') ?? (camiones > 0 && <span className="ayuda-campo">{plural(camiones, 'camión', 'camiones')}{sacos ? ` · ${sacos.toLocaleString('es-BO')} sacos` : ''}</span>)}
            </label>
            <label>Tolerancia (± %)
              <input {...p('tolerancia_pct')} inputMode="decimal" placeholder="Ej. 5" onChange={(e) => cambiar('tolerancia_pct', e.target.value)} />
            </label>
          </div>
        </fieldset>

        <fieldset className="seccion-pedido">
          <legend><span className="paso-cotizacion" aria-hidden="true">2</span><span><strong>Entrega</strong></span></legend>
          <div className="rejilla rejilla-cot-entrega">
            <div className="campo-incoterm">
              <span className="etiqueta-campo">Incoterm 2020</span>
              <div className="segmento-incoterm" role="radiogroup" aria-label="Incoterm">
                {FRECUENTES.map((i) => (
                  <button key={i} type="button" role="radio" aria-checked={d.incoterm === i} className={d.incoterm === i ? 'activo' : undefined} onClick={() => cambiar('incoterm', i)}>{i}</button>
                ))}
                <select aria-label="Otro Incoterm" value={FRECUENTES.includes(d.incoterm) ? '' : d.incoterm} onChange={(e) => e.target.value && cambiar('incoterm', e.target.value)}>
                  <option value="">Otro…</option>
                  {INCOTERMS.filter((i) => !FRECUENTES.includes(i)).map((i) => <option key={i} value={i}>{i}</option>)}
                </select>
              </div>
            </div>
            <label>Lugar de entrega <Req />
              <select {...p('lugar_id')} onChange={(e) => cambiar('lugar_id', e.target.value)}>
                <option value="">Seleccione…</option>
                {lugares.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
              </select>
              {aviso('lugar_id')}
            </label>
            <label>Despacho desde
              <input {...p('despacho_desde')} type="date" onChange={(e) => cambiar('despacho_desde', e.target.value)} />
              {aviso('despacho_desde')}
            </label>
            <label>Hasta <Req />
              <input {...p('despacho_hasta')} type="date" onChange={(e) => cambiar('despacho_hasta', e.target.value)} />
              {aviso('despacho_hasta')}
            </label>
          </div>
          {ayuda && <p className="aviso-incoterm">{ayuda}</p>}
        </fieldset>

        <fieldset className="seccion-pedido">
          <legend className="leyenda-con-nota">
            <span className="paso-cotizacion" aria-hidden="true">3</span><span><strong>Precio y descuentos</strong></span>
            {ref && (ref.precio_lista || ref.precio_piso) && (
              <small className="referencia-precio">Referencia de lista: {ref.precio_lista ? `USD ${Number(ref.precio_lista).toLocaleString('es-BO')} /t` : '—'}{ref.incoterm ? ` ${ref.incoterm}` : ''}{ref.precio_piso ? ` · piso USD ${Number(ref.precio_piso).toLocaleString('es-BO')}` : ''}{ref.vigente_hasta ? ` · vigente hasta el ${ref.vigente_hasta.split('-').reverse().join('/')}` : ''}</small>
            )}
          </legend>
          <div className="rejilla rejilla-cot-precio">
            <label>Precio base por tonelada <Req />
              <span className="campo-unidad campo-prefijo"><span aria-hidden="true">{moneda === 'USD' ? 'USD' : 'Bs'}</span>
                <input {...p('precio_base')} inputMode="decimal" placeholder="Ej. 400" onChange={(e) => cambiar('precio_base', e.target.value)} />
              </span>
              {aviso('precio_base')}
            </label>
            <label>Moneda
              <select {...p('moneda')} onChange={(e) => cambiar('moneda', e.target.value)}><option value="USD">USD</option><option value="BOB">Bs</option></select>
            </label>
            <label>Tipo de cambio del día
              <input readOnly value={tipoCambio ? `${tipoCambio.toLocaleString('es-BO', { minimumFractionDigits: 2 })} Bs por USD` : 'Sin cargar'} className="solo-lectura" />
              <span className="ayuda-campo">Se congela al emitir.</span>
            </label>
          </div>
          <div className="descuentos-cotizacion">
            <span className="etiqueta-campo">Descuentos por calidad o humedad</span>
            {descuentos.map((x, i) => (
              <div className="fila-descuento" key={i} id={`descuento-${i}`}>
                <input aria-label={`Concepto del descuento ${i + 1}`} value={x.concepto} maxLength={120} placeholder="Ej. Humedad sobre 12 % (pactado con el cliente)"
                  onChange={(e) => setDescuentos((l) => l.map((y, j) => (j === i ? { ...y, concepto: e.target.value } : y)))} />
                <input aria-label={`Valor del descuento ${i + 1}`} value={x.valor} inputMode="decimal" placeholder="5"
                  onChange={(e) => setDescuentos((l) => l.map((y, j) => (j === i ? { ...y, valor: e.target.value } : y)))} />
                <select aria-label={`Tipo del descuento ${i + 1}`} value={x.tipo}
                  onChange={(e) => setDescuentos((l) => l.map((y, j) => (j === i ? { ...y, tipo: e.target.value as 'monto_t' | 'pct' } : y)))}>
                  <option value="monto_t">{moneda === 'USD' ? 'USD' : 'Bs'} /t</option><option value="pct">%</option>
                </select>
                <span className="efecto-descuento">
                  {(num(x.valor) ?? 0) > 0 && ton > 0 ? `− ${dinero((x.tipo === 'pct' ? (base * (num(x.valor) ?? 0)) / 100 : num(x.valor) ?? 0) * ton, moneda)}` : ''}
                </span>
                <button type="button" className="boton-quitar" aria-label={`Quitar descuento ${i + 1}`} onClick={() => setDescuentos((l) => l.filter((_, j) => j !== i))}>×</button>
              </div>
            ))}
            {descuentos.length < 6 && (
              <button type="button" className="boton-enlace" onClick={() => setDescuentos((l) => [...l, { concepto: '', tipo: 'monto_t', valor: '' }])}>+ Agregar descuento ({moneda === 'USD' ? 'USD' : 'Bs'} /t o %)</button>
            )}
          </div>
        </fieldset>

        <fieldset className="seccion-pedido">
          <legend><span className="paso-cotizacion" aria-hidden="true">4</span><span><strong>Pago, validez y seguimiento</strong></span></legend>
          <div className="rejilla rejilla-cot-pago">
            <label>Términos de pago <Req />
              <select {...p('terminos_pago')} onChange={(e) => cambiar('terminos_pago', e.target.value)}>
                {TERMINOS_PAGO.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
              </select>
            </label>
            <label>Medio de pago <Req />
              <select {...p('medio_pago')} onChange={(e) => cambiar('medio_pago', e.target.value)}>
                {MEDIOS_PAGO_COMERCIAL.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
              </select>
            </label>
            <label>Validez (días hábiles)
              <input {...p('validez_dias')} inputMode="numeric" onChange={(e) => cambiar('validez_dias', e.target.value)} />
              <span className="ayuda-campo">Si se emite hoy, vence el {fechaCorta(vence)}{venceCortada ? ', el último día de despacho (la oferta no vale más allá)' : ''}.</span>
            </label>
          </div>
          {(d.terminos_pago === 'anticipo_y_saldo' || d.terminos_pago === 'credito') && (
            <div className="rejilla rejilla-cot-pago">
              {d.terminos_pago === 'anticipo_y_saldo' && (
                <label>Anticipo (%) <Req />
                  <input {...p('anticipo_pct')} inputMode="decimal" placeholder="Ej. 30" onChange={(e) => cambiar('anticipo_pct', e.target.value)} />
                  {aviso('anticipo_pct')}
                </label>
              )}
              <label>{d.terminos_pago === 'credito' ? 'Plazo del crédito (días)' : 'Saldo a (días)'} <Req />
                <input {...p('saldo_dias')} inputMode="numeric" placeholder={d.terminos_pago === 'credito' ? 'Ej. 30' : '0 = antes de cada embarque'} onChange={(e) => cambiar('saldo_dias', e.target.value)} />
                {aviso('saldo_dias')}
              </label>
            </div>
          )}
          <div className="rejilla rejilla-cot-seguro">
            <label>Seguro
              <select {...p('seguro')} onChange={(e) => cambiar('seguro', e.target.value)}>
                {SEGUROS.map((s) => <option key={s.id} value={s.id}>{s.nombre}</option>)}
              </select>
            </label>
            <div className="campo-recargo">
              <span className="etiqueta-campo">Recargo por retraso en el recojo</span>
              <span className="recargo-dos">
                <span className="campo-unidad"><input aria-label="Recargo por semana (%)" {...p('recargo_pct_semana')} inputMode="decimal" onChange={(e) => cambiar('recargo_pct_semana', e.target.value)} /><span aria-hidden="true">% por semana</span></span>
                <span className="campo-unidad"><input aria-label="Tope del recargo (%)" {...p('recargo_tope_pct')} inputMode="decimal" onChange={(e) => cambiar('recargo_tope_pct', e.target.value)} /><span aria-hidden="true">% tope</span></span>
              </span>
              <span className="ayuda-campo">Va al contrato. Valor por defecto de Configuración.</span>
            </div>
          </div>
          <div className="rejilla rejilla-cot-seguimiento">
            <label>Próximo seguimiento
              <input {...p('proximo_seguimiento')} type="datetime-local" onChange={(e) => cambiar('proximo_seguimiento', e.target.value)} />
            </label>
            <label>Nota interna (no sale en la proforma)
              <input {...p('nota_interna')} maxLength={500} placeholder="Ej. llamar a Juana para confirmar el periodo" onChange={(e) => cambiar('nota_interna', e.target.value)} />
            </label>
          </div>
        </fieldset>
      </div>

      <aside className="lateral-pedido" aria-label="Resumen de la oferta">
        <div className="tarjeta-resumen-pedido resumen-cotizacion">
          <div className="cabeza-total" aria-live="polite">
            <span>Total de la oferta</span>
            <strong>{total > 0 ? dinero(total, moneda, 2) : '—'}</strong>
            <small>{ton > 0 && neto > 0 ? `${ton.toLocaleString('es-BO')} t × ${dinero(neto, moneda)} /t neto${moneda === 'USD' && tipoCambio ? ` · ${dinero(total * tipoCambio, 'BOB')} (referencia)` : ''}` : 'Complete toneladas y precio'}</small>
          </div>
          <dl className="desglose-precio">
            <div><dt>Precio base</dt><dd>{base > 0 ? `${dinero(base, moneda, 2)} /t` : '—'}</dd></div>
            {desc.map((x, i) => (
              <div key={i} className="linea-descuento"><dt>{x.concepto || `Descuento ${i + 1}`}</dt>
                <dd>− {x.tipo === 'pct' ? `${x.valor.toLocaleString('es-BO')} %` : `${dinero(x.valor, moneda, 2)} /t`}</dd></div>
            ))}
            <div className="linea-neto"><dt>Precio neto</dt><dd>{neto > 0 ? `${dinero(neto, moneda, 2)} /t` : '—'}</dd></div>
            <div className="linea-piso"><dt>Frente a la lista</dt>
              <dd className={bajoPiso ? 'bajo-piso' : piso != null ? 'sobre-piso' : undefined}>
                {piso == null ? `Sin precio vigente para ${d.incoterm || 'este Incoterm'}` : bajoPiso ? `Bajo el piso (${piso.toLocaleString('es-BO')}): espera a gerencia` : 'Sobre el piso, no requiere aprobación'}
              </dd></div>
          </dl>
          <div className="adjuntos-resumen">
            <strong>Se adjuntan a la proforma</strong>
            <p>{producto ? (producto.ficha ? `Ficha técnica de ${producto.nombre.toLowerCase()} (${producto.ficha})` : `Sin ficha técnica de ${producto.nombre.toLowerCase()}`) : 'La ficha técnica del producto'}</p>
            <p>Al aprobarla, el contrato N.º {numeroAnterior ?? siguienteNumero} se genera con estos mismos datos.</p>
          </div>
          <div className="acciones-resumen acciones-cotizacion">
            <button type="button" className="boton" disabled={pendiente} onClick={() => enviar(true)}>
              {pendiente ? 'Guardando…' : bajoPiso ? 'Enviar a gerencia' : `Emitir${numeroAnterior ? ` ${numeroAnterior} v.nueva` : ` como ${siguienteNumero}`}`}
            </button>
            <button type="submit" className="boton secundario" disabled={pendiente}>Guardar borrador</button>
            <Link href={id ? `/pedidos/cotizaciones/${id}` : '/pedidos/cotizaciones'} className="boton-cancelar">Cancelar</Link>
          </div>
          <p className="nota-resumen">Al emitir, los datos quedan fijos. Para cambiarlos se crea otra versión.</p>
        </div>
      </aside>
    </form>
  );
}
