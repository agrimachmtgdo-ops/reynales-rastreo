'use client';
import { diaCortoBo } from '@/lib/fechas';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useRef, useState, useTransition, type FormEvent } from 'react';
import { Req } from './Obligatorio';
import AvisoPlazo from './AvisoPlazo';
import { crearPedidoDesdeCotizacion, crearPedidoVinculado, guardarPedido, type DatosPedido } from '@/app/(panel)/pedidos/acciones';
import { hitoPorIncoterm, INCOTERMS, NOMBRE_HITO, NOMBRE_PRIORIDAD, plural, PRIORIDADES, TONELADAS_POR_CAMION, type Prioridad } from '@/lib/pedidos';
import { etiquetaProducto, type Producto } from '@/lib/productos';
import { LARGO_MOTIVO_VINCULO, type PedidoAnterior } from '@/lib/pedidoVinculado';
import { leerNumero } from '@/lib/numeros';
import {
  esPresentacion, NOMBRE_PRESENTACION, nombreCortoLugar, nombreLugar, pedidosParecidos, PRESENTACIONES, presentacionDeTexto, toneladasSinProgramar,
  type CotizacionAprobada, type PedidoAbierto,
} from '@/lib/nuevoPedido';

export interface OpcionCliente { id: string; razon_social: string }
export interface OpcionUbicacion { id: string; nombre: string; ciudad: string | null; pais: string }
interface ErrorForm { campo: string; mensaje: string }

const INCOTERMS_FRECUENTES = ['CPT', 'FCA', 'FOB'];
const textoPlazo = (d: number) => d < 0 ? `Vencida hace ${-d} ${-d === 1 ? 'día' : 'días'}` : d === 0 ? 'Vence hoy' : d === 1 ? 'Queda 1 día' : `Quedan ${d} días`;
/** «Lun 07/12/2026». */
const fechaLarga = (f: string) => diaCortoBo(f);
const hoyLaPaz = () => new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
type Campos = 'cliente_id' | 'orden_compra' | 'producto' | 'toneladas' | 'presentacion' | 'entrega_desde' | 'entrega_hasta' | 'destino_id' | 'incoterm' | 'notas';

/**
 * Formulario del PEDIDO: lo que el cliente compra (cantidad total y plazo). El programa de envíos
 * (lotes que se entregan en una fecha, con uno o varios camiones) se arma después, en el detalle del pedido.
 * Valida al salir de cada campo y, al guardar, muestra un resumen de errores con enlaces a cada campo.
 */
export default function FormularioPedido({
  id, clientes, ubicaciones, productos, inicial, ultimos = {}, abiertos = [], cotizaciones = [], presentacionInicial = null, anterior = null,
}: {
  id: string | null;
  clientes: OpcionCliente[];
  ubicaciones: OpcionUbicacion[];
  /** Productos activos del catálogo (se guarda el nombre y la base enlaza el producto). */
  productos: Producto[];
  inicial?: Partial<DatosPedido>;
  /** Último pedido de cada cliente (solo al crear): se sugieren producto, destino e Incoterm. */
  ultimos?: Record<string, { producto: string; destino_id: string; incoterm: string }>;
  /** Pedidos abiertos (solo al crear): avisa si ya hay uno del mismo cliente y producto. */
  abiertos?: PedidoAbierto[];
  /** Cotizaciones aprobadas sin pedido (solo al crear): el camino normal es generar el pedido desde ellas. */
  cotizaciones?: CotizacionAprobada[];
  /** Presentación guardada del pedido (al editar). */
  presentacionInicial?: string | null;
  /** Pedido cancelado del que sale este (solo al crear): mismo cliente, con motivo y vínculo. */
  anterior?: PedidoAnterior | null;
}) {
  const router = useRouter();
  // Al crear: desde una cotización aprobada (camino normal) o sin cotización (excepción).
  const [origen, setOrigen] = useState<'cotizacion' | 'manual'>(!id && cotizaciones.length > 0 ? 'cotizacion' : 'manual');
  // Identificador de esta solicitud: se conserva aunque la pantalla se vuelva a leer.
  const [uid] = useState(anterior?.uid ?? '');
  const [motivoNuevo, setMotivoNuevo] = useState('');
  const [cotElegida, setCotElegida] = useState('');
  const [datos, setDatos] = useState<Record<Campos, string>>({
    cliente_id: inicial?.cliente_id ?? '',
    orden_compra: inicial?.orden_compra ?? '',
    producto: inicial?.producto ?? '',
    toneladas: inicial?.toneladas != null ? String(inicial.toneladas).replace('.', ',') : '',
    presentacion: esPresentacion(presentacionInicial) ? presentacionInicial : '',
    entrega_desde: inicial?.entrega_desde ?? '',
    entrega_hasta: inicial?.entrega_hasta ?? '',
    destino_id: inicial?.destino_id ?? '',
    incoterm: inicial?.incoterm ?? '',
    notas: inicial?.notas ?? '',
  });
  const [errores, setErrores] = useState<ErrorForm[]>([]);
  const [tocados, setTocados] = useState<Set<string>>(new Set());
  const [mensaje, setMensaje] = useState<string | null>(null);
  // Campos llenados con el último pedido del cliente: van en amarillo hasta que el usuario los toque.
  const [sugeridos, setSugeridos] = useState<Set<Campos>>(new Set());
  // Prioridad de despacho: solo al crear; después se cambia en la ficha del pedido (con historial).
  const [prioridad, setPrioridad] = useState<Prioridad>('normal');
  const [motivoPrioridad, setMotivoPrioridad] = useState('');
  const [pendiente, iniciar] = useTransition();
  const resumen = useRef<HTMLDivElement>(null);

  const toneladas = leerNumero(datos.toneladas) ?? NaN;
  const camiones = toneladas > 0 ? Math.max(1, Math.ceil(toneladas / (TONELADAS_POR_CAMION * 1.05))) : 0;

  function validar(d = datos): ErrorForm[] {
    const e: ErrorForm[] = [];
    const t = leerNumero(d.toneladas) ?? NaN;
    if (!d.cliente_id) e.push({ campo: 'cliente_id', mensaje: 'Elija el cliente.' });
    if (!d.producto.trim()) e.push({ campo: 'producto', mensaje: 'Elija el producto.' });
    if (!(t > 0)) e.push({ campo: 'toneladas', mensaje: 'Escriba las toneladas que pidió el cliente (mayor que 0).' });
    if (!d.presentacion) e.push({ campo: 'presentacion', mensaje: 'Elija la presentación (sacos, granel o big bag).' });
    if (!d.entrega_hasta) e.push({ campo: 'entrega_hasta', mensaje: 'Elija la fecha límite de entrega.' });
    if (d.entrega_desde && d.entrega_hasta && d.entrega_desde > d.entrega_hasta) {
      e.push({ campo: 'entrega_desde', mensaje: 'La fecha «desde» no puede ser posterior a la fecha límite.' });
    }
    if (!d.destino_id) e.push({ campo: 'destino_id', mensaje: 'Elija el destino.' });
    if (!d.incoterm) e.push({ campo: 'incoterm', mensaje: 'Elija el Incoterm.' });
    if (!id && prioridad !== 'normal' && motivoPrioridad.trim().length < 3) {
      e.push({ campo: 'motivo_prioridad', mensaje: 'Escriba el motivo de la prioridad.' });
    }
    if (anterior && motivoNuevo.trim().length < LARGO_MOTIVO_VINCULO) {
      e.push({ campo: 'motivo_nuevo', mensaje: `Escriba por qué se crea el pedido nuevo (al menos ${LARGO_MOTIVO_VINCULO} letras).` });
    }
    return e;
  }
  const cambiar = (k: Campos, v: string) => {
    const d = { ...datos, [k]: v };
    setDatos(d);
    if (sugeridos.has(k)) setSugeridos((s) => { const n = new Set(s); n.delete(k); return n; });
    if (tocados.has(k)) setErrores(validar(d));
  };
  /** Al elegir el cliente, completa lo vacío con su último pedido (producto, destino, Incoterm). */
  const elegirCliente = (v: string) => {
    const u = ultimos[v];
    const d = { ...datos, cliente_id: v };
    const puestos = new Set<Campos>();
    if (u) {
      if (!d.producto && productos.some((p) => p.nombre === u.producto)) { d.producto = u.producto; puestos.add('producto'); }
      if (!d.destino_id && ubicaciones.some((x) => x.id === u.destino_id)) { d.destino_id = u.destino_id; puestos.add('destino_id'); }
      if (!d.incoterm) { d.incoterm = u.incoterm; puestos.add('incoterm'); }
    }
    setDatos(d);
    setSugeridos(puestos);
    if (tocados.has('cliente_id')) setErrores(validar(d));
  };
  const errorDe = (campo: string) => (tocados.has(campo) ? errores.find((x) => x.campo === campo)?.mensaje : undefined);
  const props = (campo: Campos) => {
    const err = errorDe(campo);
    return {
      id: campo, name: campo, value: datos[campo],
      className: sugeridos.has(campo) ? 'campo-sugerido' : undefined,
      onBlur: () => { setTocados((t) => new Set(t).add(campo)); setErrores(validar()); },
      'aria-invalid': err ? true : undefined, 'aria-describedby': err ? `error-${campo}` : undefined,
    };
  };
  const aviso = (campo: string) => {
    const err = errorDe(campo);
    return err ? <span className="error-campo" id={`error-${campo}`}>{err}</span> : null;
  };

  function alEnviar(ev: FormEvent<HTMLFormElement>) {
    ev.preventDefault();
    setMensaje(null);
    const e = validar();
    setErrores(e);
    if (e.length) {
      setTocados(new Set(e.map((x) => x.campo)));
      setTimeout(() => resumen.current?.focus(), 0);
      return;
    }
    const enviar: DatosPedido = {
      cliente_id: datos.cliente_id,
      orden_compra: datos.orden_compra.trim() || null,
      producto: datos.producto.trim(),
      toneladas,
      entrega_desde: datos.entrega_desde || null,
      entrega_hasta: datos.entrega_hasta,
      destino_id: datos.destino_id,
      incoterm: datos.incoterm,
      notas: datos.notas.trim() || null,
    };
    iniciar(async () => {
      const pres = esPresentacion(datos.presentacion) ? datos.presentacion : null;
      const r = anterior ? await crearPedidoVinculado(anterior.id, uid, motivoNuevo, enviar, { prioridad, motivo: motivoPrioridad.trim() || null }, pres)
        : await guardarPedido(id, enviar, id ? undefined : { prioridad, motivo: motivoPrioridad.trim() || null },
        pres);
      if (r.ok && r.aviso) { setMensaje(r.aviso); setTimeout(() => router.push(`/pedidos/${r.id}`), 2500); }
      else if (r.ok) router.push(`/pedidos/${r.id}`);
      else setMensaje(r.mensaje);
    });
  }

  const visibles = errores.filter((x) => tocados.has(x.campo));
  const hito = datos.incoterm ? hitoPorIncoterm(datos.incoterm) : null;
  const otrosIncoterms = INCOTERMS.filter((i) => !INCOTERMS_FRECUENTES.includes(i));
  const nombreCliente = clientes.find((c) => c.id === datos.cliente_id)?.razon_social ?? '';
  const destino = ubicaciones.find((u) => u.id === datos.destino_id);
  const parecidos = id ? [] : pedidosParecidos(abiertos, datos.cliente_id, datos.producto);
  const cotDelCliente = id || !datos.cliente_id ? [] : cotizaciones.filter((c) => c.cliente_id === datos.cliente_id);
  const usarCotizacion = (c: string) => { setCotElegida(c); setOrigen('cotizacion'); window.scrollTo({ top: 0 }); };

  const tarjetaOrigen = !id && !anterior && (
    <fieldset className="origen-pedido">
      <legend>¿De dónde sale el pedido?</legend>
      <label className={origen === 'cotizacion' ? 'elegida' : undefined}>
        <input type="radio" name="origen" checked={origen === 'cotizacion'} onChange={() => setOrigen('cotizacion')} disabled={cotizaciones.length === 0} />
        <strong>Desde una cotización aprobada</strong>
        <small>{cotizaciones.length > 0
          ? `Copia cliente, producto, Incoterm y condiciones. ${plural(cotizaciones.length, 'cotización aprobada', 'cotizaciones aprobadas')} sin pedido.`
          : 'No hay cotizaciones aprobadas sin pedido.'}</small>
      </label>
      <label className={origen === 'manual' ? 'elegida' : undefined}>
        <input type="radio" name="origen" checked={origen === 'manual'} onChange={() => setOrigen('manual')} />
        <strong>Pedido sin cotización</strong>
        <small>Excepción: el cliente pidió sin proforma. Las condiciones se anotan después en la ficha.</small>
      </label>
    </fieldset>
  );
  if (!id && origen === 'cotizacion') {
    return (
      <>
        {tarjetaOrigen}
        <DesdeCotizacion cotizaciones={cotizaciones} clientes={clientes} elegida={cotElegida} onElegir={setCotElegida} />
      </>
    );
  }
  const plazo = datos.entrega_hasta
    ? Math.round((Date.parse(`${datos.entrega_hasta}T12:00:00Z`) - Date.parse(`${hoyLaPaz()}T12:00:00Z`)) / 86400000) : null;

  return (
    <>
    {tarjetaOrigen}
    <form onSubmit={alEnviar} noValidate className="formulario-pedido">
      <div className="campos-pedido">
      {mensaje && <div role="alert" className="mensaje-error">{mensaje}</div>}
      {visibles.length > 0 && (
        <div className="resumen-errores" ref={resumen} tabIndex={-1} role="alert" aria-labelledby="titulo-errores">
          <strong id="titulo-errores">Corrija {visibles.length === 1 ? 'este dato' : `estos ${visibles.length} datos`} para guardar:</strong>
          <ul>{visibles.map((x) => <li key={x.campo}><a href={`#${x.campo}`}>{x.mensaje}</a></li>)}</ul>
        </div>
      )}

      {anterior && (
        <fieldset className="seccion-pedido">
          <legend>
            <span className="icono-seccion" aria-hidden="true"><Icono d="M10 13a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-1 1M14 11a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l1-1" /></span>
            <span><strong>A partir de {anterior.codigo}</strong><small>Cancelado{anterior.cancelado ? `: ${anterior.cancelado}` : ''}</small></span>
          </legend>
          <p className="ayuda-campo">
            De {anterior.toneladas.toLocaleString('es-BO')} t quedaron {anterior.pendiente.toLocaleString('es-BO')} t sin entregar. Revise los datos y elija la fecha.{' '}
            {anterior.conCondiciones ? 'El precio y las condiciones de pago se copian si no cambia el producto; revíselos en la ficha antes de confirmar. ' : ''}
            No se copian envíos, cargas, reservas, cobros ni facturas.
          </p>
          <label>Por qué se crea el pedido nuevo <Req />
            <input aria-required="true" id="motivo_nuevo" name="motivo_nuevo" value={motivoNuevo} maxLength={500} placeholder="Ej. el cliente retomó la compra con otra fecha"
              onChange={(e) => setMotivoNuevo(e.target.value)} onBlur={() => { setTocados((t) => new Set(t).add('motivo_nuevo')); setErrores(validar()); }}
              aria-invalid={errorDe('motivo_nuevo') ? true : undefined} aria-describedby={errorDe('motivo_nuevo') ? 'error-motivo_nuevo' : undefined} />
            {aviso('motivo_nuevo') ?? <span className="ayuda-campo">Queda en los dos pedidos.</span>}
          </label>
        </fieldset>
      )}

      <fieldset className="seccion-pedido">
        <legend>
          <span className="icono-seccion" aria-hidden="true"><Icono d="M21 8l-9-5-9 5 9 5 9-5zM3 8v8l9 5 9-5V8M12 13v8" /></span>
          <span><strong>Qué pidió el cliente</strong><small>Cliente, producto y cantidad acordada</small></span>
        </legend>
        <div className="rejilla">
          <label>Cliente <Req />
            <select aria-required="true" {...props('cliente_id')} disabled={!!anterior} onChange={(e) => elegirCliente(e.target.value)}>
              <option value="">Seleccione…</option>
              {clientes.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
            </select>
            {aviso('cliente_id') ?? (sugeridos.size > 0 && (
              <span className="ayuda-campo sugerido">En amarillo: tomado de su último pedido. Revíselo.</span>
            ))}
          </label>
          {cotDelCliente.length > 0 && (
            <div className="aviso-parecido aviso-cotizacion" role="status">
              {cotDelCliente.map((c) => (
                <p key={c.id}>
                  <span>{nombreCliente} tiene la <strong>{c.codigo}</strong> aprobada sin pedido ({c.lineas.map((l) => `${l.toneladas.toLocaleString('es-BO')} t de ${l.producto}`).join(' + ')}). Si es este pedido, genérelo desde ella para no duplicarlo.</span>
                  <button type="button" className="boton-enlace" onClick={() => usarCotizacion(c.id)}>Usar la {c.codigo}</button>
                </p>
              ))}
            </div>
          )}
          <label>Orden de compra del cliente
            <input {...props('orden_compra')} maxLength={60} autoComplete="off" onChange={(e) => cambiar('orden_compra', e.target.value)} />
            {aviso('orden_compra') ?? <span className="ayuda-campo">Opcional. El número que da el cliente; no el de la proforma.</span>}
          </label>
          <label>Producto <Req />
            <select aria-required="true" {...props('producto')} onChange={(e) => cambiar('producto', e.target.value)}>
              <option value="">Seleccione…</option>
              {inicial?.producto && !productos.some((p) => p.nombre === inicial.producto) && (
                <option value={inicial.producto}>«{inicial.producto}» (fuera del catálogo)</option>
              )}
              {productos.map((p) => <option key={p.id} value={p.nombre}>{etiquetaProducto(p)}</option>)}
            </select>
            {aviso('producto') ?? (
              <span className="ayuda-campo">
                {productos.length === 0 ? 'Aún no hay productos: ' : '¿Falta uno? '}
                <Link href="/catalogos?pestana=productos">Catálogos → Productos</Link>
              </span>
            )}
          </label>
          <label>Toneladas pedidas <Req />
            <span className="campo-unidad">
              <input aria-required="true" {...props('toneladas')} inputMode="decimal" placeholder="Ej. 580" onChange={(e) => cambiar('toneladas', e.target.value)} />
              <span aria-hidden="true">t</span>
            </span>
            {aviso('toneladas') ?? (camiones > 0 && (
              <span className="ayuda-campo">Son unos {plural(camiones, 'camión', 'camiones')} de {TONELADAS_POR_CAMION} t. Los envíos (lotes por fecha) se programan después.</span>
            ))}
          </label>
          <label>Presentación <Req />
            <select aria-required="true" {...props('presentacion')} onChange={(e) => cambiar('presentacion', e.target.value)}>
              <option value="">Seleccione…</option>
              {PRESENTACIONES.map((x) => <option key={x} value={x}>{NOMBRE_PRESENTACION[x]}</option>)}
            </select>
            {aviso('presentacion') ?? <span className="ayuda-campo">Cómo se carga: Almacén cuenta sacos; en granel solo pesa.</span>}
          </label>
        </div>
        {parecidos.length > 0 && (
          <div className="aviso-parecido" role="status">
            {parecidos.map((p) => {
              const libre = toneladasSinProgramar(p);
              const camionesLibres = libre > 0 ? Math.max(1, Math.ceil(libre / TONELADAS_POR_CAMION)) : 0;
              return (
                <p key={p.id}>
                  <span>
                    {nombreCliente} ya tiene <strong>{p.codigo}</strong> de {p.producto} por {Number(p.toneladas).toLocaleString('es-BO')} t
                    {libre > 0 ? ` (${libre.toLocaleString('es-BO')} t sin programar, unos ${plural(camionesLibres, 'camión', 'camiones')})` : ' (todo programado)'}. ¿Es otro pedido?
                  </span>
                  <Link href={`/pedidos/${p.id}`} target="_blank">Ver {p.codigo}</Link>
                </p>
              );
            })}
          </div>
        )}
      </fieldset>

      <fieldset className="seccion-pedido">
        <legend>
          <span className="icono-seccion dorado" aria-hidden="true"><Icono d="M12 21s-7-6.2-7-11a7 7 0 1 1 14 0c0 4.8-7 11-7 11zM12 12.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z" /></span>
          <span><strong>Dónde y cuándo</strong><small>Lugar de entrega, condición de venta y plazo</small></span>
        </legend>
        <div className="rejilla">
          <label>Destino <Req />
            <select aria-required="true" {...props('destino_id')} onChange={(e) => cambiar('destino_id', e.target.value)}>
              <option value="">Seleccione…</option>
              {ubicaciones.map((u) => <option key={u.id} value={u.id}>{nombreLugar(u)}</option>)}
            </select>
            {aviso('destino_id')}
          </label>
          <label>Incoterm <Req />
            <select aria-required="true" {...props('incoterm')} onChange={(e) => cambiar('incoterm', e.target.value)}>
              <option value="">Seleccione…</option>
              <optgroup label="Los que usamos">{INCOTERMS_FRECUENTES.map((i) => <option key={i} value={i}>{i}</option>)}</optgroup>
              <optgroup label="Otros">{otrosIncoterms.map((i) => <option key={i} value={i}>{i}</option>)}</optgroup>
            </select>
            {aviso('incoterm') ?? (hito && (
              <span className="ayuda-campo">
                {hito === 'entrega' && destino ? `Se mide al llegar a ${nombreCortoLugar(destino)}.` : `Se mide ${NOMBRE_HITO[hito]}.`}
              </span>
            ))}
          </label>
          <label>Entregar desde
            <input {...props('entrega_desde')} type="date" max={datos.entrega_hasta || undefined} onChange={(e) => cambiar('entrega_desde', e.target.value)} />
            {aviso('entrega_desde') ?? <span className="ayuda-campo">Opcional: si el cliente no recibe antes de esa fecha.</span>}
          </label>
          <label>Fecha límite de entrega <Req />
            <input aria-required="true" {...props('entrega_hasta')} type="date" min={id ? undefined : hoyLaPaz()} onChange={(e) => cambiar('entrega_hasta', e.target.value)} />
            {aviso('entrega_hasta') ?? <span className="ayuda-campo">Hasta cuándo debe estar entregado todo el pedido.</span>}
          </label>
        </div>
        <AvisoPlazo cliente={datos.cliente_id || null} destino={datos.destino_id} fechaLimite={datos.entrega_hasta} />
        <label>Notas
          <textarea {...props('notas')} rows={2} placeholder="Ej. descarga solo por la mañana; sacos con etiqueta del cliente" onChange={(e) => cambiar('notas', e.target.value)} />
        </label>
      </fieldset>

      {!id && (
        <fieldset className="seccion-pedido">
          <legend>
            <span className="icono-seccion" aria-hidden="true"><Icono d="M13 2L4 14h7l-1 8 9-12h-7l1-8z" /></span>
            <span><strong>Prioridad de despacho</strong><small>Ordena el Programa y la cola de carga en fábrica</small></span>
          </legend>
          <div className="opciones-prioridad" role="radiogroup" aria-label="Prioridad de despacho">
            {PRIORIDADES.map((x) => (
              <label key={x} className={`opcion-prioridad prioridad-${x}${prioridad === x ? ' elegida' : ''}`}>
                <input type="radio" name="prioridad" value={x} checked={prioridad === x}
                  onChange={() => setPrioridad(x)} />
                <strong>{NOMBRE_PRIORIDAD[x]}</strong>
                <small>{x === 'normal' ? 'Orden habitual de llegada' : x === 'alta' ? 'Pasa antes que los normales' : 'Primero en Programa y Almacén'}</small>
              </label>
            ))}
          </div>
          {prioridad !== 'normal' && (
            <label>Motivo de la prioridad <Req />
              <input aria-required="true" id="motivo_prioridad" name="motivo_prioridad" value={motivoPrioridad} maxLength={300}
                placeholder="Ej. cliente sin stock; barco con fecha de cierre"
                onChange={(e) => setMotivoPrioridad(e.target.value)}
                onBlur={() => { setTocados((t) => new Set(t).add('motivo_prioridad')); setErrores(validar()); }}
                aria-invalid={errorDe('motivo_prioridad') ? true : undefined}
                aria-describedby={errorDe('motivo_prioridad') ? 'error-motivo_prioridad' : undefined} />
              {aviso('motivo_prioridad') ?? <span className="ayuda-campo">Queda en el historial del pedido. Use «Urgente» solo para lo que no puede esperar.</span>}
            </label>
          )}
        </fieldset>
      )}

      </div>

      <aside className="lateral-pedido" aria-label="Resumen del pedido">
        <div className="tarjeta-resumen-pedido">
          <div className="cabeza-resumen" aria-live="polite">
            <span>Resumen del pedido</span>
            <strong>{toneladas > 0 ? `${toneladas.toLocaleString('es-BO')} t${datos.producto ? ` de ${datos.producto}` : ''}` : datos.producto || 'Complete los datos'}</strong>
            <small>{camiones > 0 ? `Unos ${plural(camiones, 'camión', 'camiones')} de ${TONELADAS_POR_CAMION} t` : 'Las toneladas definen los camiones'}</small>
          </div>
          <dl className="datos-resumen">
            <div><dt>Cliente</dt><dd>{nombreCliente || '—'}</dd></div>
            <div><dt>Orden de compra</dt><dd>{datos.orden_compra.trim() || '—'}</dd></div>
            <div><dt>Presentación</dt><dd>{esPresentacion(datos.presentacion) ? NOMBRE_PRESENTACION[datos.presentacion] : '—'}</dd></div>
            <div><dt>Entrega</dt><dd>{[datos.incoterm, destino ? nombreLugar(destino) : null].filter(Boolean).join(' ') || '—'}</dd></div>
            {!id && <div><dt>Prioridad</dt><dd>{NOMBRE_PRIORIDAD[prioridad]}{prioridad !== 'normal' && motivoPrioridad.trim() && <span className="motivo-resumen">{motivoPrioridad.trim()}</span>}</dd></div>}
            <div><dt>Fecha límite</dt><dd>{datos.entrega_hasta ? fechaLarga(datos.entrega_hasta) : '—'}{plazo != null && <span className={plazo <= 0 ? 'plazo-vencido' : plazo <= 7 ? 'plazo-cerca' : undefined}>{textoPlazo(plazo)}</span>}</dd></div>
          </dl>
          <p className="nota-resumen">
            <Icono d="M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20zM12 16v-4M12 8h.01" />
            {id ? 'Los cambios se guardan en el borrador.' : 'Se guarda como borrador y se abre su ficha. Desde ahí se confirma y se programan los envíos.'}
          </p>
          <div className="acciones-resumen">
            <button className="boton" disabled={pendiente}>
              <Icono d="M5 12l5 5L20 7" />{pendiente ? 'Guardando…' : id ? 'Guardar cambios' : 'Guardar como borrador'}
            </button>
            <Link href={id ? `/pedidos/${id}` : anterior ? `/pedidos/${anterior.id}` : '/pedidos'} className="boton-cancelar">Cancelar</Link>
          </div>
        </div>
      </aside>
    </form>
    </>
  );
}

/**
 * Pedido desde una cotización aprobada: copia cliente, productos, Incoterm, lugar y condiciones.
 * La cotización trae fechas de DESPACHO; aquí se pide la fecha límite de ENTREGA al cliente.
 */
function DesdeCotizacion({ cotizaciones, clientes, elegida, onElegir }: {
  cotizaciones: CotizacionAprobada[]; clientes: OpcionCliente[]; elegida: string; onElegir: (id: string) => void;
}) {
  const router = useRouter();
  const c = cotizaciones.find((x) => x.id === elegida) ?? null;
  const [hasta, setHasta] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [pendiente, iniciar] = useTransition();
  const nombreCliente = (idc: string) => clientes.find((x) => x.id === idc)?.razon_social ?? 'Cliente';
  const fechaEntrega = hasta || c?.despacho_hasta || '';
  const toneladas = c ? c.lineas.reduce((a, l) => a + l.toneladas, 0) : 0;
  const camiones = toneladas > 0 ? Math.max(1, Math.ceil(toneladas / TONELADAS_POR_CAMION)) : 0;
  const elegir = (v: string) => { onElegir(v); setHasta(''); setError(null); };

  function generar(ev: FormEvent<HTMLFormElement>) {
    ev.preventDefault();
    setError(null);
    if (!c) { setError('Elija la cotización.'); return; }
    if (!fechaEntrega) { setError('Elija la fecha límite de entrega.'); return; }
    iniciar(async () => {
      const r = await crearPedidoDesdeCotizacion(c.id, fechaEntrega);
      if (r.ok) router.push(r.ruta);
      else setError(r.mensaje);
    });
  }

  return (
    <form onSubmit={generar} noValidate className="formulario-pedido">
      <div className="campos-pedido">
        {error && <div role="alert" className="mensaje-error">{error}</div>}
        <fieldset className="seccion-pedido">
          <legend>
            <span className="icono-seccion" aria-hidden="true"><Icono d="M14 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V9l-6-6zM14 3v6h6M8 13h8M8 17h5" /></span>
            <span><strong>Cotización aprobada</strong><small>Solo las que aún no tienen pedido</small></span>
          </legend>
          <label>Cotización <Req />
            <select aria-required="true" id="cotizacion" value={elegida} onChange={(e) => elegir(e.target.value)}>
              <option value="">Seleccione…</option>
              {cotizaciones.map((x) => (
                <option key={x.id} value={x.id}>
                  {x.codigo} · {nombreCliente(x.cliente_id)} · {x.lineas.reduce((a, l) => a + l.toneladas, 0).toLocaleString('es-BO')} t
                </option>
              ))}
            </select>
          </label>
          {c && (
            <dl className="lista-datos datos-cotizacion">
              <div><dt>Cliente</dt><dd>{nombreCliente(c.cliente_id)}</dd></div>
              {c.lineas.map((l, i) => {
                const pres = presentacionDeTexto(l.presentacion);
                return (
                  <div key={i}><dt>{c.lineas.length > 1 ? `Producto ${i + 1}` : 'Producto'}</dt>
                    <dd>{l.toneladas.toLocaleString('es-BO')} t de {l.producto}
                      <span className="motivo-resumen">{pres ? NOMBRE_PRESENTACION[pres] : l.presentacion ? `«${l.presentacion}»: la presentación se elige en la ficha` : 'Sin presentación: se elige en la ficha'}</span>
                    </dd>
                  </div>
                );
              })}
              <div><dt>Entrega</dt><dd>{c.incoterm} {c.lugar ? nombreLugar(c.lugar) : ''}</dd></div>
              <div><dt>Despacho cotizado</dt><dd>{c.despacho_desde ? `${fechaLarga(c.despacho_desde)} a ` : 'Hasta '}{c.despacho_hasta ? fechaLarga(c.despacho_hasta) : '—'}</dd></div>
            </dl>
          )}
          {c && c.lineas.length > 1 && (
            <p className="ayuda-campo">La cotización tiene {c.lineas.length} productos: se crea un pedido por producto, con la misma fecha límite.</p>
          )}
        </fieldset>
        {c && (
          <fieldset className="seccion-pedido">
            <legend>
              <span className="icono-seccion dorado" aria-hidden="true"><Icono d="M8 2v4M16 2v4M3 10h18M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z" /></span>
              <span><strong>Plazo del cliente</strong><small>La cotización dice cuándo se despacha; el pedido, cuándo debe estar entregado</small></span>
            </legend>
            <label>Fecha límite de entrega <Req />
              <input aria-required="true" id="entrega_hasta" type="date" value={fechaEntrega} min={c.despacho_desde ?? undefined} onChange={(e) => setHasta(e.target.value)} />
              <span className="ayuda-campo">
                {c.incoterm === 'EXW' || c.incoterm === 'FCA'
                  ? 'Se propone el último día de despacho; cámbiela si el cliente acordó otra.'
                  : `Se propone el último día de despacho. Si el cliente la espera en ${c.lugar ? nombreCortoLugar(c.lugar) : 'destino'}, sume los días de viaje.`}
              </span>
            </label>
            {c.lugar_id && <AvisoPlazo cliente={c.cliente_id} destino={c.lugar_id} fechaLimite={fechaEntrega} />}
          </fieldset>
        )}
      </div>
      <aside className="lateral-pedido" aria-label="Resumen del pedido">
        <div className="tarjeta-resumen-pedido">
          <div className="cabeza-resumen" aria-live="polite">
            <span>Resumen del pedido</span>
            <strong>{c ? `${toneladas.toLocaleString('es-BO')} t · ${c.codigo}` : 'Elija la cotización'}</strong>
            <small>{camiones > 0 ? `Unos ${plural(camiones, 'camión', 'camiones')} de ${TONELADAS_POR_CAMION} t` : 'Se copian sus datos y condiciones'}</small>
          </div>
          <dl className="datos-resumen">
            <div><dt>Origen</dt><dd>{c ? `Cotización ${c.codigo}` : '—'}</dd></div>
            <div><dt>Fecha límite</dt><dd>{fechaEntrega ? fechaLarga(fechaEntrega) : '—'}</dd></div>
          </dl>
          <p className="nota-resumen">
            <Icono d="M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20zM12 16v-4M12 8h.01" />
            Se crea en borrador con precio, pago y tolerancia de la cotización. La orden de compra del cliente se anota al confirmar.
          </p>
          <div className="acciones-resumen">
            <button className="boton" disabled={pendiente || !c}>
              <Icono d="M5 12l5 5L20 7" />{pendiente ? 'Generando…' : c && c.lineas.length > 1 ? 'Generar pedidos' : 'Generar pedido'}
            </button>
            <Link href="/pedidos" className="boton-cancelar">Cancelar</Link>
          </div>
        </div>
      </aside>
    </form>
  );
}

/** Ícono de trazo (24×24) que acompaña a un texto; no se lee en voz alta. */
function Icono({ d }: { d: string }) {
  return (
    <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d={d} />
    </svg>
  );
}
