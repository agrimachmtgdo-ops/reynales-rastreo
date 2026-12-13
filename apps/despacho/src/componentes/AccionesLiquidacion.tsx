'use client';
import { useActionState, useMemo, useRef, useState } from 'react';
import { useErrorCampo, type ResultadoFormulario as Resultado } from './errorCampo';
import { leerDecimal, numeroTexto } from '@/lib/acopioCalidad';
import {
  calcularLiquidacion, errorSolapePrecio, fechaCorta, FORMAS_DESCUENTO, METODOS, MONEDAS, montoTexto, pctTexto, precioTexto, RECLASIFICACIONES,
  textoDescuentoLinea,
  type BoletaLiquidar, type CalibreLiquidacion, type Descuento, type DescuentoLinea, type FormaDescuento, type MetodoReclasificacion, type Moneda,
  type PrecioCompra, type ReglasLiquidacion,
} from '@/lib/acopioLiquidacion';

type Accion = (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
const Req = () => <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></>;
const kgTexto = (n: number) => `${numeroTexto(n)} kg`;

/**
 * Fase 1 · C · Preparar una liquidación (o recalcular un borrador): se eligen las boletas del productor, la moneda y el
 * tipo de cambio, y se ve el cálculo antes de guardar. Es la misma cuenta que la base, que la vuelve a hacer al guardar.
 */
export function FormularioLiquidacion({ accion, id, proveedorId, boletas, reglas, precios, moneda: monedaInicial, tipoCambioDia, maxDias, hoy,
  fuente: fuenteInicial, tipoCambio: tcInicial, motivoTipoCambio, seleccion, observaciones }: {
  accion: Accion; id: string | null; proveedorId: string; boletas: (BoletaLiquidar & { fecha: string })[]; reglas: ReglasLiquidacion;
  precios: PrecioCompra[]; moneda: Moneda;
  /** Tipo de cambio cargado (hoy o el último anterior) con su fecha, o null. */
  tipoCambioDia: { valor: number; fecha: string } | null;
  /** Días que puede tener el tipo de cambio cargado sin aviso (configuración). */
  maxDias: number; hoy: string;
  /** Del borrador que se recalcula: de dónde salía el tipo de cambio, el escrito y su motivo. */
  fuente: 'manual' | 'tipos_cambio' | null; tipoCambio: number | null; motivoTipoCambio: string | null;
  seleccion: string[]; observaciones: string | null;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [uid] = useState(() => id ?? crypto.randomUUID());
  const [elegidas, setElegidas] = useState<Set<string>>(() => new Set(seleccion));
  const [moneda, setMoneda] = useState<Moneda>(monedaInicial);
  // La fuente es explícita: un tipo escrito a mano sigue siendo manual (con su motivo) aunque sea igual al del día.
  const [fuente, setFuente] = useState<'manual' | 'tipos_cambio'>(fuenteInicial ?? (tipoCambioDia ? 'tipos_cambio' : 'manual'));
  const [tc, setTc] = useState(tcInicial != null ? numeroTexto(tcInicial) : '');
  const tcLeido = leerDecimal(tc);
  const tcUsado = fuente === 'tipos_cambio' ? (tipoCambioDia?.valor ?? null) : tcLeido == null || Number.isNaN(tcLeido) ? null : tcLeido;
  const diasTc = tipoCambioDia ? diasEntre(tipoCambioDia.fecha, hoy) : 0;
  const avisoTc = fuente === 'tipos_cambio' && tipoCambioDia && diasTc > maxDias
    ? `El tipo de cambio cargado es del ${fechaCorta(tipoCambioDia.fecha)} (${diasTc} días antes de la liquidación; más de ${maxDias} sin actualizar).` : null;
  const calculo = useMemo(() => (tcUsado == null || tcUsado < 1 || tcUsado > 50 ? null
    : calcularLiquidacion(boletas.filter((b) => elegidas.has(b.id)), reglas, precios, moneda, tcUsado)), [boletas, elegidas, reglas, precios, moneda, tcUsado]);
  const cambiar = (b: string) => setElegidas((s) => {
    const n = new Set(s);
    if (n.has(b)) n.delete(b); else n.add(b);
    return n;
  });
  const otra: Moneda = moneda === 'USD' ? 'BOB' : 'USD';
  return (
    <form ref={formulario} action={enviar} className="rp-columna">
      <input type="hidden" name="id" value={uid} />
      <input type="hidden" name="proveedor_id" value={proveedorId} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Boletas</strong>
          <small>Se liquidan todos los microlotes (sin anular) de cada boleta elegida. Un microlote retenido{reglas.pendienteBloquea ? ' o pendiente de laboratorio' : ''} no se puede liquidar; uno rechazado va con importe cero.</small></div>
        {boletas.length === 0 ? <p className="rp-ayuda">El productor no tiene boletas sin anular.</p> : (
          <div className="tabla-desplazable">
            <table className="tabla-importar">
              <thead><tr><th><span className="solo-lector">Elegir</span></th><th>Boleta</th><th>Fecha</th><th className="numero">Neto</th><th>Microlotes</th></tr></thead>
              <tbody>
                {boletas.map((b) => {
                  const ocupada = b.microlotes.length > 0 && b.microlotes.every((m) => m.liquidacion);
                  return (
                    <tr key={b.id}>
                      <td><input type="checkbox" name="boletas" value={b.id} checked={elegidas.has(b.id)} onChange={() => cambiar(b.id)}
                        aria-label={`Boleta ${b.numero}`} disabled={ocupada && !elegidas.has(b.id)} /></td>
                      <td>{b.numero}</td>
                      <td>{fechaCorta(b.fecha)}</td>
                      <td className="numero">{kgTexto(b.neto_kg)}</td>
                      <td>{b.microlotes.length === 0 ? 'Sin microlotes' : b.microlotes.map((m) => `${m.codigo}${m.liquidacion ? ` (liquidación ${m.liquidacion.numero})` : ''}`).join(', ')}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>
      <div className="rp-tarjeta rp-seccion">
        <div className="rp-fila">
          <label className="rp-campo rp-corto"><span>Moneda <Req /></span>
            <select name="moneda" value={moneda} onChange={(e) => setMoneda(e.target.value as Moneda)}>
              {Object.entries(MONEDAS).map(([c, m]) => <option key={c} value={c}>{m.texto}</option>)}
            </select></label>
          <label className="rp-campo rp-crece"><span>Tipo de cambio (Bs por USD) <Req /></span>
            <select name="tipo_cambio_fuente" value={fuente} onChange={(e) => setFuente(e.target.value as 'manual' | 'tipos_cambio')}>
              <option value="tipos_cambio" disabled={!tipoCambioDia}>
                {tipoCambioDia ? `El cargado: ${numeroTexto(tipoCambioDia.valor)} (del ${fechaCorta(tipoCambioDia.fecha)})` : 'No hay tipo de cambio cargado'}</option>
              <option value="manual">Escrito a mano para esta liquidación</option>
            </select></label>
          {fuente === 'manual' && (
            <>
              <label className="rp-campo rp-corto"><span>Bs por USD <Req /></span>
                <input name="tipo_cambio" required inputMode="decimal" autoComplete="off" value={tc} onChange={(e) => setTc(e.target.value)} placeholder="Ej. 6,96" /></label>
              <label className="rp-campo rp-crece"><span>Por qué se escribe a mano <Req /></span>
                <input name="tipo_cambio_motivo" required minLength={5} maxLength={300} defaultValue={motivoTipoCambio ?? ''}
                  placeholder="Ej. Tipo de cambio pactado con el productor" /></label>
            </>
          )}
        </div>
        <div className="rp-fila">
          <label className="rp-campo rp-crece"><span>Observaciones</span>
            <input name="observaciones" maxLength={300} defaultValue={observaciones ?? ''} placeholder="Opcional" /></label>
        </div>
        {avisoTc && <p className="rp-ayuda rojo" role="status">{avisoTc}</p>}
        <small className="rp-ayuda">
          {fuente === 'manual' && tipoCambioDia ? `El oficial cargado (${numeroTexto(tipoCambioDia.valor)}, del ${fechaCorta(tipoCambioDia.fecha)}) queda anotado al lado. ` : ''}
          Convierte los precios y descuentos de la otra moneda. Cada línea se redondea a 2 decimales y el total es la suma de las líneas.
        </small>
      </div>
      {calculo == null ? (
        <p className="rp-ayuda rojo" role="status">Escriba un tipo de cambio válido (de 1 a 50 Bs por USD) para ver el cálculo.</p>
      ) : elegidas.size > 0 && (
        <div className="rp-tarjeta rp-seccion">
          <div className="rp-seccion-titulo"><strong>Cálculo</strong><small>Vista previa: la base vuelve a calcular al guardar, al enviar a revisión y al aprobar.</small></div>
          {calculo.bloqueos.length > 0 && (
            <div className="mensaje-error" role="alert">
              No se puede liquidar así:
              <ul>{calculo.bloqueos.map((b) => <li key={b}>{b}</li>)}</ul>
            </div>
          )}
          <TablaLineas lineas={calculo.lineas} moneda={moneda} />
          <div className="rp-cifras">
            <div><small>Total</small><strong>{montoTexto(calculo.total, moneda)}</strong><span>{montoTexto(calculo.total_otra_moneda, otra)}</span></div>
            <div><small>Kg liquidados</small><strong>{kgTexto(calculo.total_kg)}</strong><span>{calculo.lineas.length} microlote(s)</span></div>
          </div>
        </div>
      )}
      <div className="rp-fila">
        <button className="boton" disabled={pendiente || elegidas.size === 0 || (calculo?.bloqueos.length ?? 0) > 0}>
          {pendiente ? 'Calculando…' : id ? 'Recalcular borrador' : 'Guardar borrador'}</button>
      </div>
    </form>
  );
}

/** Días de una fecha AAAA-MM-DD a otra. */
const diasEntre = (desde: string, hasta: string) => Math.round((Date.parse(`${hasta}T12:00:00Z`) - Date.parse(`${desde}T12:00:00Z`)) / 86400000);

type LineaVista = {
  codigo: string; boleta_numero: number; kg: number; estado: string; clase_declarada: string | null; clase_liquidada: string | null;
  reclasificacion: keyof typeof RECLASIFICACIONES; tramos: { codigo: string | null; kg: number; precio_kg: number; moneda: Moneda; pactado?: boolean }[];
  descuentos: Pick<DescuentoLinea, 'nombre' | 'valor' | 'umbral' | 'forma' | 'pct_por_punto' | 'monto_kg' | 'moneda' | 'aplica' | 'pct_aplicado'
    | 'kg_descontados' | 'exento' | 'origen'>[]; importe_bruto: number; importe: number;
  notas: string[]; pct_descontado?: number; kg_descontados?: number; kg_pagados?: number;
};

/** Líneas de una liquidación (vista previa o guardadas). */
export function TablaLineas({ lineas, moneda }: { lineas: LineaVista[]; moneda: Moneda }) {
  if (lineas.length === 0) return <p className="rp-ayuda">Sin líneas.</p>;
  return (
    <div className="tabla-desplazable">
      <table className="tabla-importar">
        <thead><tr><th>Microlote</th><th>Boleta</th><th className="numero">Kg</th><th>Calibre</th><th>Precio</th><th>Descuentos</th><th className="numero">% descontado</th><th className="numero">Kg pagados</th><th className="numero">Importe</th></tr></thead>
        <tbody>
          {lineas.map((l) => (
            <tr key={l.codigo}>
              <td>{l.codigo}</td>
              <td>{l.boleta_numero}</td>
              <td className="numero">{kgTexto(l.kg)}</td>
              <td>{l.clase_declarada ?? '—'}{l.clase_liquidada && l.clase_liquidada !== l.clase_declarada ? ` → ${l.clase_liquidada}` : ''}
                <br /><small className="rp-ayuda">{RECLASIFICACIONES[l.reclasificacion] ?? l.reclasificacion}</small></td>
              <td>{l.tramos.length === 0 ? '—' : l.tramos.map((t, i) => (
                <span key={i}>{l.tramos.length > 1 ? `${t.codigo ?? '—'} ${kgTexto(t.kg)}: ` : ''}{precioTexto(t.precio_kg, t.moneda)}
                  {t.pactado && <> <strong className="oro">(pactado)</strong></>}<br /></span>))}</td>
              <td>{l.descuentos.filter((d) => d.aplica || d.exento).map((d) => <span key={d.nombre}>{textoDescuentoLinea(d)}<br /></span>)}
                {l.notas.map((n) => <small key={n} className="rp-ayuda">{n}<br /></small>)}</td>
              <td className="numero">{l.pct_descontado ? pctTexto(l.pct_descontado) : '—'}</td>
              <td className="numero">{kgTexto(l.kg_pagados ?? l.kg)}{l.kg_descontados ? <><br /><small className="rp-ayuda">−{kgTexto(l.kg_descontados)}</small></> : null}</td>
              <td className="numero">{montoTexto(l.importe, moneda)}{l.importe_bruto !== l.importe && <><br /><small className="rp-ayuda">bruto {montoTexto(l.importe_bruto, moneda)}</small></>}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

/** Un paso del flujo de la liquidación (enviar, aprobar sin motivo; devolver, anular con motivo). */
export function PasoLiquidacion({ accion, id, paso, boton, ayuda, peligro, motivo }: {
  accion: Accion; id: string; paso: 'enviar' | 'aprobar' | 'devolver' | 'anular'; boton: string; ayuda: string; peligro?: boolean; motivo?: boolean;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const [abierto, setAbierto] = useState(false);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  if (!abierto) return <button type="button" className={`boton${peligro || motivo ? ' secundario' : ''}`} onClick={() => setAbierto(true)}>{boton}</button>;
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="paso" value={paso} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      {motivo && (
        <label className="rp-campo rp-crece"><span>Motivo <Req /></span>
          <input name="motivo" required minLength={5} maxLength={300} /></label>
      )}
      <small className="rp-ayuda">{ayuda}</small>
      <div className="rp-fila">
        <button className={`boton${peligro ? ' peligro' : ''}`} disabled={pendiente}>{pendiente ? 'Guardando…' : boton}</button>
        <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cancelar</button>
      </div>
    </form>
  );
}

/** Precio de compra nuevo de un calibre, con vigencia. Avisa antes de guardar si se pisa con otro. */
export function FormularioPrecio({ accion, clases, precios, hoy }: {
  accion: Accion; clases: { id: string; codigo: string }[]; precios: PrecioCompra[]; hoy: string;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [clase, setClase] = useState(clases[0]?.id ?? '');
  const [desde, setDesde] = useState(hoy);
  const [hasta, setHasta] = useState('');
  const solape = desde ? errorSolapePrecio(precios, clase || null, desde, hasta || null) : null;
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <div className="rp-seccion-titulo"><strong>Precio nuevo</strong>
        <small>Por kg, de un calibre. Si el calibre tiene un precio abierto que empezó antes, se cierra el día anterior. El precio que se usa es el vigente en la fecha de la boleta.</small></div>
      {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
      <div className="rp-fila">
        {clases.length > 0 && (
          <label className="rp-campo rp-corto"><span>Calibre <Req /></span>
            <select name="clase_id" value={clase} onChange={(e) => setClase(e.target.value)}>
              {clases.map((k) => <option key={k.id} value={k.id}>{k.codigo}</option>)}
            </select></label>
        )}
        <label className="rp-campo rp-corto"><span>Precio por kg <Req /></span>
          <input name="precio_kg" required inputMode="decimal" autoComplete="off" placeholder="Ej. 1,20" /></label>
        <label className="rp-campo rp-corto"><span>Moneda <Req /></span>
          <select name="moneda" defaultValue="USD">{Object.entries(MONEDAS).map(([c, m]) => <option key={c} value={c}>{m.texto}</option>)}</select></label>
      </div>
      <div className="rp-fila">
        <label className="rp-campo rp-corto"><span>Vale desde <Req /></span>
          <input type="date" name="vigente_desde" required value={desde} onChange={(e) => setDesde(e.target.value)} /></label>
        <label className="rp-campo rp-corto"><span>Hasta</span>
          <input type="date" name="vigente_hasta" value={hasta} min={desde} onChange={(e) => setHasta(e.target.value)} /></label>
        <label className="rp-campo rp-crece"><span>Motivo <Req /></span>
          <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Precios de la campaña" /></label>
      </div>
      {solape && <p className="rp-ayuda rojo" role="status">{solape}</p>}
      <div className="rp-fila"><button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar precio'}</button></div>
    </form>
  );
}

/** Cerrar un precio abierto (o adelantar su cierre) en una fecha, con motivo. */
export function CerrarPrecio({ accion, id, desde }: { accion: Accion; id: string; desde: string }) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const [abierto, setAbierto] = useState(false);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  if (estado?.ok) return <span role="status" className="verde">{estado.mensaje}</span>;
  if (!abierto) return <button type="button" className="boton secundario boton-chico" onClick={() => setAbierto(true)}>Cerrar</button>;
  return (
    <form ref={formulario} action={enviar} className="rp-columna">
      <input type="hidden" name="id" value={id} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <label className="rp-campo"><span>Hasta <Req /></span><input type="date" name="vigente_hasta" required min={desde} /></label>
      <label className="rp-campo"><span>Motivo <Req /></span><input name="motivo" required minLength={5} maxLength={300} /></label>
      <div className="rp-fila">
        <button className="boton boton-chico" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Cerrar precio'}</button>
        <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cancelar</button>
      </div>
    </form>
  );
}

/** Un aviso abierto de una liquidación: gerencia o el administrador lo resuelven con motivo. */
export function ResolverAlerta({ accion, id, alerta }: { accion: Accion; id: string; alerta: number }) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const [abierto, setAbierto] = useState(false);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  if (estado?.ok) return <span role="status" className="verde">{estado.mensaje}</span>;
  if (!abierto) return <button type="button" className="boton secundario boton-chico" onClick={() => setAbierto(true)}>Resolver</button>;
  return (
    <form ref={formulario} action={enviar} className="rp-fila">
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="alerta" value={alerta} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <label className="rp-campo rp-crece"><span>Cómo se resolvió <Req /></span>
        <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Se descuenta en la próxima liquidación" /></label>
      <button className="boton boton-chico" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Resolver aviso'}</button>
      <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cancelar</button>
    </form>
  );
}

/**
 * Precio pactado de una boleta: lo ponen gerencia o el administrador, con moneda y motivo. Vale para los microlotes que
 * se pagan al calibre declarado; uno reclasificado se paga con la tabla de precios. Vacío: se quita.
 */
export function FormularioPrecioPactado({ accion, boletaId, pactado, puede }: {
  accion: Accion; boletaId: string; pactado: { precio_kg: number; moneda: Moneda; motivo: string } | null; puede: boolean;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  return (
    <form ref={formulario} action={enviar} className="rp-columna">
      <input type="hidden" name="boleta_id" value={boletaId} />
      {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
      <fieldset disabled={!puede} className="rp-fila">
        <label className="rp-campo rp-corto"><span>Precio por kg</span>
          <input name="precio_kg" inputMode="decimal" autoComplete="off" defaultValue={pactado ? numeroTexto(pactado.precio_kg) : ''} placeholder="Sin precio pactado" /></label>
        <label className="rp-campo rp-corto"><span>Moneda</span>
          <select name="moneda" defaultValue={pactado?.moneda ?? 'USD'}>{Object.entries(MONEDAS).map(([c, m]) => <option key={c} value={c}>{m.texto}</option>)}</select></label>
        <label className="rp-campo rp-crece"><span>Motivo</span>
          <input name="motivo" maxLength={300} placeholder="Obligatorio si cambia algo (al menos 5 letras)" /></label>
        <button className="boton secundario boton-chico" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar'}</button>
      </fieldset>
    </form>
  );
}

/** Reglas generales de la liquidación. */
export function FormularioReglas({ accion, reglas, moneda, rubros, puede, maxDias }: {
  accion: Accion; reglas: ReglasLiquidacion; moneda: Moneda; rubros: { rubro: string; nombre: string }[]; puede: boolean; maxDias: number;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [metodo, setMetodo] = useState<MetodoReclasificacion>(reglas.metodo);
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <div className="rp-seccion-titulo"><strong>Reglas</strong>
        <small>Cómo se reclasifica el calibre declarado, si un microlote pendiente de laboratorio se puede liquidar y la moneda de las liquidaciones.</small></div>
      {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
      <fieldset disabled={!puede} className="rp-columna">
        <label className="rp-campo rp-crece"><span>Reclasificación del calibre</span>
          <select name="reclasificacion_metodo" value={metodo} onChange={(e) => setMetodo(e.target.value as MetodoReclasificacion)}>
            {Object.entries(METODOS).map(([c, t]) => <option key={c} value={c}>{t}</option>)}
          </select></label>
        <div className="rp-fila">
          <label className="rp-campo rp-corto"><span>Tolerancia (%)</span>
            <input name="reclasificacion_tolerancia_pct" inputMode="decimal" defaultValue={numeroTexto(reglas.tolerancia)} /></label>
          {metodo === 'conteo' && (
            <label className="rp-campo rp-crece"><span>Rubro del conteo de granos por onza</span>
              <select name="conteo_rubro" defaultValue={reglas.conteoRubro ?? ''}>
                <option value="">— Sin elegir (no se reclasifica) —</option>
                {rubros.map((r) => <option key={r.rubro} value={r.rubro}>{r.nombre}</option>)}
                {reglas.conteoRubro && !rubros.some((r) => r.rubro === reglas.conteoRubro) && <option value={reglas.conteoRubro}>{reglas.conteoRubro}</option>}
              </select></label>
          )}
        </div>
        {metodo !== 'conteo' && <input type="hidden" name="conteo_rubro" value={reglas.conteoRubro ?? ''} />}
        <div className="rp-fila">
          <label className="rp-campo rp-crece"><span>Microlote pendiente de laboratorio</span>
            <select name="pendiente_bloquea" defaultValue={String(reglas.pendienteBloquea)}>
              <option value="true">No se puede liquidar hasta tener resultado</option>
              <option value="false">Se puede liquidar</option>
            </select></label>
          <label className="rp-campo rp-corto"><span>Moneda de las liquidaciones</span>
            <select name="liquidacion_moneda" defaultValue={moneda}>{Object.entries(MONEDAS).map(([c, m]) => <option key={c} value={c}>{m.texto}</option>)}</select></label>
          <label className="rp-campo rp-corto"><span>Aviso si el tipo de cambio cargado tiene más de (días)</span>
            <input name="tipo_cambio_max_dias" inputMode="numeric" defaultValue={String(maxDias)} /></label>
        </div>
        <label className="rp-campo rp-crece"><span>Motivo del cambio</span>
          <input name="motivo" maxLength={300} placeholder="Obligatorio si cambia algo (al menos 5 letras)" /></label>
        <div className="rp-fila"><button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar reglas'}</button></div>
      </fieldset>
    </form>
  );
}

/**
 * Un descuento por calidad: rubro, umbral y forma. Porcentaje de kilos por cada punto: con 1 % desde 1 % y un análisis
 * de 4 %, se descuenta (4 − 1) × 1 = 3 % de los kg. Monto fijo por kg: si pasa el umbral, se descuenta el monto a todos los kg.
 */
export function FormularioDescuento({ accion, descuento, rubros, puede }: {
  accion: Accion; descuento: Descuento; rubros: { rubro: string; nombre: string }[]; puede: boolean;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const d = descuento;
  const [forma, setForma] = useState<FormaDescuento>(d.forma ?? 'monto_kg');
  const actual = (d.forma ?? 'monto_kg') === 'pct_kg_por_punto'
    ? (d.umbral != null && d.pct_por_punto != null
      ? `Activo: se descuenta ${pctTexto(d.pct_por_punto)} de los kg por cada punto que pase de ${numeroTexto(d.umbral)}.` : null)
    : (d.umbral != null && d.monto_kg != null
      ? `Activo: si pasa de ${numeroTexto(d.umbral)}, se descuentan ${precioTexto(d.monto_kg, d.moneda)} a todos los kg del microlote.` : null);
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <input type="hidden" name="regla" value={d.regla} />
      <div className="rp-seccion-titulo"><strong>{d.nombre}</strong>
        <small>{d.activo && actual ? actual : 'Inactivo: no descuenta nada.'}</small></div>
      {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
      <fieldset disabled={!puede} className="rp-columna">
        <div className="rp-fila">
          <label className="rp-campo rp-crece"><span>Rubro de la muestra</span>
            <select name="rubro" defaultValue={d.rubro ?? ''}>
              <option value="">— Sin elegir —</option>
              {rubros.map((r) => <option key={r.rubro} value={r.rubro}>{r.nombre}</option>)}
              {d.rubro && !rubros.some((r) => r.rubro === d.rubro) && <option value={d.rubro}>{d.rubro}</option>}
            </select></label>
          <label className="rp-campo rp-crece"><span>Forma</span>
            <select name="forma" value={forma} onChange={(e) => setForma(e.target.value as FormaDescuento)}>
              {Object.entries(FORMAS_DESCUENTO).map(([c, t]) => <option key={c} value={c}>{t}</option>)}
            </select></label>
        </div>
        <div className="rp-fila">
          <label className="rp-campo rp-corto"><span>{forma === 'pct_kg_por_punto' ? 'Desde (umbral)' : 'Umbral (más de)'}</span>
            <input name="umbral" inputMode="decimal" defaultValue={d.umbral != null ? numeroTexto(d.umbral) : ''} /></label>
          {forma === 'pct_kg_por_punto' ? (
            <label className="rp-campo rp-corto"><span>% de los kg por cada punto</span>
              <input name="pct_por_punto" inputMode="decimal" placeholder="Ej. 1" defaultValue={d.pct_por_punto != null ? numeroTexto(d.pct_por_punto) : ''} /></label>
          ) : (
            <>
              <label className="rp-campo rp-corto"><span>Descuento por kg</span>
                <input name="monto_kg" inputMode="decimal" defaultValue={d.monto_kg != null ? numeroTexto(d.monto_kg) : ''} /></label>
              <label className="rp-campo rp-corto"><span>Moneda</span>
                <select name="moneda" defaultValue={d.moneda}>{Object.entries(MONEDAS).map(([c, m]) => <option key={c} value={c}>{m.simbolo}</option>)}</select></label>
            </>
          )}
          <label className="rp-campo rp-corto"><span>Estado</span>
            <select name="activo" defaultValue={String(d.activo)}><option value="true">Activo</option><option value="false">Inactivo</option></select></label>
        </div>
        <label className="rp-campo rp-crece"><span>Motivo del cambio</span>
          <input name="motivo" maxLength={300} placeholder="Obligatorio si cambia algo (al menos 5 letras)" /></label>
        <div className="rp-fila"><button className="boton secundario" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar descuento'}</button></div>
      </fieldset>
    </form>
  );
}

/**
 * Descuento pactado con un productor para una regla, con vigencia: exento, o sus propios valores (porcentaje por punto o
 * monto por kg). Si el productor tiene uno abierto de esa regla que empezó antes, se cierra el día anterior.
 */
export function FormularioDescuentoPactado({ accion, productores, descuentos, hoy }: {
  accion: Accion; productores: { id: string; codigo: string; nombre: string }[]; descuentos: Descuento[]; hoy: string;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [tipo, setTipo] = useState<'exento' | FormaDescuento>('pct_kg_por_punto');
  const [desde, setDesde] = useState(hoy);
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <div className="rp-seccion-titulo"><strong>Descuento pactado nuevo</strong>
        <small>Vale para las boletas del productor con fecha dentro de la vigencia, en lugar del descuento general de esa regla. Lo ponen gerencia o el administrador, con motivo.</small></div>
      {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
      <div className="rp-fila">
        <label className="rp-campo rp-crece"><span>Productor <Req /></span>
          <select name="proveedor_id" required defaultValue="">
            <option value="" disabled>— Elija el productor —</option>
            {productores.map((p) => <option key={p.id} value={p.id}>{p.nombre}{p.codigo ? ` (${p.codigo})` : ''}</option>)}
          </select></label>
        <label className="rp-campo rp-corto"><span>Descuento <Req /></span>
          <select name="regla" required defaultValue={descuentos[0]?.regla ?? ''}>
            {descuentos.map((d) => <option key={d.regla} value={d.regla}>{d.nombre}</option>)}
          </select></label>
        <label className="rp-campo rp-crece"><span>Qué se pacta <Req /></span>
          <select name="tipo" value={tipo} onChange={(e) => setTipo(e.target.value as 'exento' | FormaDescuento)}>
            <option value="pct_kg_por_punto">{FORMAS_DESCUENTO.pct_kg_por_punto}</option>
            <option value="monto_kg">{FORMAS_DESCUENTO.monto_kg}</option>
            <option value="exento">Exento (no se le descuenta)</option>
          </select></label>
      </div>
      {tipo !== 'exento' && (
        <div className="rp-fila">
          <label className="rp-campo rp-corto"><span>{tipo === 'pct_kg_por_punto' ? 'Desde (umbral)' : 'Umbral (más de)'} <Req /></span>
            <input name="umbral" required inputMode="decimal" autoComplete="off" /></label>
          {tipo === 'pct_kg_por_punto' ? (
            <label className="rp-campo rp-corto"><span>% de los kg por cada punto <Req /></span>
              <input name="pct_por_punto" required inputMode="decimal" autoComplete="off" placeholder="Ej. 0,5" /></label>
          ) : (
            <>
              <label className="rp-campo rp-corto"><span>Descuento por kg <Req /></span>
                <input name="monto_kg" required inputMode="decimal" autoComplete="off" /></label>
              <label className="rp-campo rp-corto"><span>Moneda <Req /></span>
                <select name="moneda" defaultValue="USD">{Object.entries(MONEDAS).map(([c, m]) => <option key={c} value={c}>{m.texto}</option>)}</select></label>
            </>
          )}
        </div>
      )}
      <div className="rp-fila">
        <label className="rp-campo rp-corto"><span>Vale desde <Req /></span>
          <input type="date" name="vigente_desde" required value={desde} onChange={(e) => setDesde(e.target.value)} /></label>
        <label className="rp-campo rp-corto"><span>Hasta</span>
          <input type="date" name="vigente_hasta" min={desde} /></label>
        <label className="rp-campo rp-crece"><span>Motivo <Req /></span>
          <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Acuerdo de la campaña con el productor" /></label>
      </div>
      <div className="rp-fila"><button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar descuento pactado'}</button></div>
    </form>
  );
}

/** Cerrar un descuento pactado (o adelantar su cierre) en una fecha, con motivo. */
export function CerrarDescuentoPactado({ accion, id, desde }: { accion: Accion; id: string; desde: string }) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const [abierto, setAbierto] = useState(false);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  if (estado?.ok) return <span role="status" className="verde">{estado.mensaje}</span>;
  if (!abierto) return <button type="button" className="boton secundario boton-chico" onClick={() => setAbierto(true)}>Cerrar</button>;
  return (
    <form ref={formulario} action={enviar} className="rp-columna">
      <input type="hidden" name="id" value={id} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <label className="rp-campo"><span>Hasta <Req /></span><input type="date" name="vigente_hasta" required min={desde} /></label>
      <label className="rp-campo"><span>Motivo <Req /></span><input name="motivo" required minLength={5} maxLength={300} /></label>
      <div className="rp-fila">
        <button className="boton boton-chico" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Cerrar descuento'}</button>
        <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cancelar</button>
      </div>
    </form>
  );
}

/** Límite de granos por onza de un calibre (o exento), para la reclasificación por conteo. */
export function FormularioCalibre({ accion, calibre, puede }: { accion: Accion; calibre: CalibreLiquidacion; puede: boolean }) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  return (
    <form ref={formulario} action={enviar} className="rp-fila">
      <input type="hidden" name="clase_id" value={calibre.clase_id} />
      <fieldset disabled={!puede} className="rp-fila">
        <strong className="rp-corto">{calibre.codigo}</strong>
        <label className="rp-campo rp-corto"><span>Límite (granos/onza)</span>
          <input name="limite_conteo" inputMode="decimal" defaultValue={calibre.limite_conteo != null ? numeroTexto(calibre.limite_conteo) : ''} placeholder="Sin límite" /></label>
        <label className="rp-campo rp-corto"><span>Exento</span>
          <select name="exento" defaultValue={String(calibre.exento)}><option value="false">No</option><option value="true">Sí (se paga como se declaró)</option></select></label>
        <label className="rp-campo rp-crece"><span>Motivo</span><input name="motivo" maxLength={300} placeholder="Si cambia algo" /></label>
        <button className="boton secundario boton-chico" disabled={pendiente}>{pendiente ? '…' : 'Guardar'}</button>
      </fieldset>
      {estado && <span role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'verde' : 'rojo'}>{estado.mensaje}</span>}
    </form>
  );
}
