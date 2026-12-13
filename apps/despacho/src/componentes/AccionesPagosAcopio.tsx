'use client';
import { useActionState, useRef, useState } from 'react';
import { useErrorCampo, type ResultadoFormulario as Resultado } from './errorCampo';
import CampoCuentaPago from './CampoCuentaPago';
import type { CuentaPago } from '@/lib/tesoreria';
import { leerDecimal, numeroTexto } from '@/lib/acopioCalidad';
import { fechaCorta, MONEDAS, type Moneda } from '@/lib/acopioLiquidacion';
import {
  abonoCts, aCentavos, bandaTipoCambio, centavosTexto, cuentaPagable, MEDIOS, montoParaSaldar, numeroComprobante, sugerenciaFifo, TIPOS_PAGO,
  type CuentaAbierta, type Medio, type TipoCambioDelPago, type TipoPago,
} from '@/lib/acopioPagos';

type Accion = (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
const Req = () => <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></>;
const textoLiq = (n: number) => `L-${String(n).padStart(5, '0')}`;
/** Centavos a texto para un campo («123,45»). */
const aCampo = (cts: number) => (cts / 100).toFixed(2).replace('.', ',');

/**
 * Fase 1 · D · Tabla para repartir un pago (o lo disponible de un anticipo) entre las liquidaciones del productor: un
 * campo por liquidación con el monto en la moneda del pago y lo que se le abona en la suya. «Sugerir» llena las más
 * antiguas primero (cada una hasta su saldo). Las que tienen avisos sin resolver o están anuladas no se pagan.
 */
function Reparto({ cuentas, monedaPago, tipoCambio, disponible, montos, setMontos }: {
  cuentas: CuentaAbierta[]; monedaPago: Moneda; tipoCambio: number | null; disponible: number | null;
  montos: Record<string, string>; setMontos: (m: Record<string, string>) => void;
}) {
  const abiertas = cuentas.filter((c) => c.estado === 'vigente' && c.saldo_cts > 0);
  let total = 0;
  let invalido = false;
  const filas = abiertas.map((c) => {
    const texto = montos[c.id] ?? '';
    const cts = aCentavos(texto);
    const malo = cts !== null && Number.isNaN(cts);
    if (malo) invalido = true;
    const necesitaTc = c.moneda !== monedaPago && !(tipoCambio != null && tipoCambio > 0);
    // Lo que se abona, como la base: topado en el saldo si lo pasa por menos de un centavo de la moneda del pago.
    const credito = cts && !Number.isNaN(cts) && !necesitaTc ? abonoCts(cts, monedaPago, c.moneda, tipoCambio, c.saldo_cts) : null;
    if (cts && !Number.isNaN(cts)) total += cts;
    const tope = necesitaTc ? null : montoParaSaldar(c.saldo_cts, c.moneda, monedaPago, tipoCambio);
    return { c, texto, malo, credito, necesitaTc, tope, pasa: credito != null && credito > c.saldo_cts };
  });
  const sugerir = () => {
    if (disponible == null || disponible <= 0) return;
    const s = sugerenciaFifo(cuentas, disponible, monedaPago, tipoCambio);
    setMontos(Object.fromEntries(s.aplicaciones.map((a) => [a.cuenta_id, aCampo(a.monto_cts)])));
  };
  if (abiertas.length === 0) return <p className="rp-ayuda">El productor no tiene liquidaciones aprobadas con saldo.</p>;
  return (
    <div className="rp-columna">
      <div className="tabla-desplazable">
        <table className="tabla-importar">
          <thead><tr><th>Liquidación</th><th>Fecha</th><th>Vence</th><th className="numero">Saldo</th><th className="numero">Aplicar ({MONEDAS[monedaPago].simbolo})</th><th className="numero">Se abona</th></tr></thead>
          <tbody>
            {filas.map(({ c, texto, malo, credito, necesitaTc, tope, pasa }) => (
              <tr key={c.id}>
                <td>{textoLiq(c.numero)}</td>
                <td>{fechaCorta(c.fecha)}</td>
                <td>{c.vence_el ? fechaCorta(c.vence_el) : '—'}</td>
                <td className="numero">{centavosTexto(c.saldo_cts, c.moneda)}</td>
                <td className="numero">
                  {!cuentaPagable(c) ? <small className="rojo">Con avisos sin resolver: no se paga</small>
                    : necesitaTc ? <small className="rp-ayuda">En {MONEDAS[c.moneda].simbolo}: falta el tipo de cambio</small>
                      : <input name={`aplicar_${c.id}`} inputMode="decimal" autoComplete="off" aria-invalid={malo || pasa ? true : undefined}
                        aria-label={`Monto para ${textoLiq(c.numero)}`} value={texto} placeholder={tope ? aCampo(tope) : ''}
                        onChange={(e) => setMontos({ ...montos, [c.id]: e.target.value })} />}
                </td>
                <td className="numero">{credito != null ? <span className={pasa ? 'rojo' : undefined}>{centavosTexto(credito, c.moneda)}{pasa ? ' (pasa el saldo)' : ''}</span> : '—'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <div className="rp-fila">
        {disponible != null && disponible > 0 && <button type="button" className="boton secundario boton-chico" onClick={sugerir}>Sugerir (las más antiguas primero)</button>}
        <button type="button" className="boton-cancelar" onClick={() => setMontos({})}>Limpiar</button>
        <small className="rp-ayuda">
          Aplicado: {centavosTexto(total, monedaPago)}
          {disponible != null && !invalido ? ` · ${total > disponible ? `pasa lo disponible (${centavosTexto(disponible, monedaPago)})` : `queda a favor: ${centavosTexto(disponible - total, monedaPago)}`}` : ''}
        </small>
      </div>
      {abiertas.some((c) => c.moneda !== monedaPago) && tipoCambio != null && (
        <small className="rp-ayuda">Lo que va a una liquidación en la otra moneda se convierte con el tipo de cambio del pago ({numeroTexto(tipoCambio)} Bs por USD) y se redondea una vez.
          Si lo pagado en dólares cubre una liquidación en bolivianos pasándose por menos de un centavo de dólar, se abona justo el saldo y la liquidación queda pagada.</small>
      )}
    </div>
  );
}

/**
 * Registrar un pago de liquidaciones o un anticipo: fecha, monto, moneda, medio, referencia y, si va a liquidaciones en
 * la otra moneda, el tipo de cambio (el cargado a la fecha del pago o uno escrito con motivo). La app registra el pago:
 * no mueve dinero.
 */
export function FormularioPago({ accion, proveedorId, cuentas, hoy, tipoCambioHoy, decide, cuentasPago = [], inicioLibro = null }: {
  accion: Accion; proveedorId: string; cuentas: CuentaAbierta[]; hoy: string; tipoCambioHoy: TipoCambioDelPago | null; decide: boolean;
  /** E2b: cuentas o cajas de donde puede salir el pago; inicioLibro = fecha desde la que se exige (si todavía no llegó). */
  cuentasPago?: CuentaPago[]; inicioLibro?: string | null;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [tipo, setTipo] = useState<TipoPago>(cuentas.some(cuentaPagable) ? 'pago' : 'anticipo');
  const [moneda, setMoneda] = useState<Moneda>(cuentas.find(cuentaPagable)?.moneda ?? 'BOB');
  const [medio, setMedio] = useState<Medio>('efectivo');
  const [monto, setMonto] = useState('');
  const vigente = !!tipoCambioHoy?.vigente && tipoCambioHoy.valor != null;
  const banda = bandaTipoCambio(tipoCambioHoy);
  const [fuente, setFuente] = useState<'tipos_cambio' | 'manual'>('tipos_cambio');
  const [tc, setTc] = useState('');
  const [montos, setMontos] = useState<Record<string, string>>({});
  const tcLeido = leerDecimal(tc);
  const tcUsado = fuente === 'tipos_cambio' ? (vigente ? tipoCambioHoy!.valor : null) : tcLeido == null || Number.isNaN(tcLeido) ? null : tcLeido;
  const fueraBanda = fuente === 'manual' && tcUsado != null && (!banda || tcUsado < banda[0] || tcUsado > banda[1]);
  const atras = tipoCambioHoy?.atrasDias ?? 7;
  const montoCts = aCentavos(monto);
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <input type="hidden" name="proveedor_id" value={proveedorId} />
      <div className="rp-seccion-titulo"><strong>Registrar un pago o anticipo</strong>
        <small>Lo registra tesorería con el comprobante del banco o el recibo en la mano. La app no mueve dinero: deja constancia de lo pagado.</small></div>
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <div className="rp-fila">
        <label className="rp-campo rp-corto"><span>Qué es <Req /></span>
          <select name="tipo" value={tipo} onChange={(e) => setTipo(e.target.value as TipoPago)}>
            {Object.entries(TIPOS_PAGO).map(([c, t]) => <option key={c} value={c}>{t}</option>)}
          </select></label>
        <label className="rp-campo rp-corto"><span>Fecha <Req /></span>
          <input type="date" name="fecha" required defaultValue={hoy} max={hoy} aria-describedby="ayuda-fecha-pago" /></label>
        <label className="rp-campo rp-corto"><span>Monto <Req /></span>
          <input name="monto" required inputMode="decimal" autoComplete="off" value={monto} onChange={(e) => setMonto(e.target.value)} placeholder="Ej. 1500,00" /></label>
        <label className="rp-campo rp-corto"><span>Moneda <Req /></span>
          <select name="moneda" value={moneda} onChange={(e) => { setMoneda(e.target.value as Moneda); setMontos({}); }}>
            {Object.entries(MONEDAS).map(([c, m]) => <option key={c} value={c}>{m.texto}</option>)}
          </select></label>
      </div>
      <div className="rp-fila">
        <label className="rp-campo rp-corto"><span>Medio <Req /></span>
          <select name="medio" value={medio} onChange={(e) => setMedio(e.target.value as Medio)}>
            {Object.entries(MEDIOS).map(([c, m]) => <option key={c} value={c}>{m.texto}</option>)}
          </select></label>
        <label className="rp-campo rp-crece"><span>{MEDIOS[medio].referencia ?? 'Referencia (recibo)'}{medio !== 'efectivo' && <Req />}</span>
          <input name="referencia" required={medio !== 'efectivo'} minLength={2} maxLength={60} autoComplete="off"
            pattern={medio === 'efectivo' ? undefined : '.*[0-9A-Za-z].*[0-9A-Za-z].*'} title="Al menos 2 letras o números"
            placeholder={medio === 'efectivo' ? 'Opcional: número de recibo' : 'Tal como figura en el comprobante'} /></label>
      </div>
      <CampoCuentaPago cuentas={cuentasPago} moneda={moneda} medio={medio} inicio={inicioLibro} />
      <small id="ayuda-fecha-pago" className="rp-ayuda">
        Tesorería registra con fecha de hasta {atras} día(s) atrás{decide ? '; usted también puede más atrás (queda marcado «fecha atrasada»)' : '; más atrás lo registra el administrador'}.
        Un pago no tiene fecha anterior a la aprobación de las liquidaciones que paga: lo entregado antes es un anticipo.
      </small>
      <div className="rp-fila">
        <label className="rp-campo rp-crece"><span>Tipo de cambio (Bs por USD)</span>
          <select name="tipo_cambio_fuente" value={fuente} onChange={(e) => setFuente(e.target.value as 'manual' | 'tipos_cambio')}>
            <option value="tipos_cambio">
              {vigente ? `El cargado a la fecha del pago (hoy: ${numeroTexto(tipoCambioHoy!.valor!)}, del ${fechaCorta(tipoCambioHoy!.fecha!)})`
                : tipoCambioHoy?.fecha ? `Sin tipo de cambio: el cargado es del ${fechaCorta(tipoCambioHoy.fecha)} (más de ${tipoCambioHoy.maxDias} días, no se usa)`
                  : 'Sin tipo de cambio: no hay uno cargado'}</option>
            <option value="manual">Escrito a mano para este pago</option>
          </select></label>
        {fuente === 'manual' && (
          <>
            <label className="rp-campo rp-corto"><span>Bs por USD <Req /></span>
              <input name="tipo_cambio" required inputMode="decimal" autoComplete="off" value={tc} onChange={(e) => setTc(e.target.value)} placeholder="Ej. 6,96" /></label>
            <label className="rp-campo rp-crece"><span>Por qué se escribe a mano <Req /></span>
              <input name="tipo_cambio_motivo" required minLength={5} maxLength={300} placeholder="Ej. Cambio pactado con el productor" /></label>
          </>
        )}
      </div>
      {fuente === 'tipos_cambio' && !vigente && (
        <small className="rp-ayuda">Sin un tipo de cambio cargado vigente, el pago solo va a liquidaciones en su misma moneda. Para pagar una en la otra moneda, escríbalo a mano.</small>
      )}
      {fuente === 'manual' && (
        <small className={fueraBanda ? 'rojo' : 'rp-ayuda'}>
          {banda
            ? `Tesorería escribe uno dentro de ±${numeroTexto(tipoCambioHoy!.toleranciaPct)} % del cargado (${numeroTexto(tipoCambioHoy!.valor!)}): de ${numeroTexto(Math.ceil(banda[0] * 10000) / 10000)} a ${numeroTexto(Math.floor(banda[1] * 10000) / 10000)}.`
            : 'No hay un tipo de cambio cargado vigente con el que compararlo.'}
          {fueraBanda && (decide ? ' Este queda marcado «fuera de banda».' : ' Fuera de la banda lo registra el administrador (o alguien de tesorería que también sea de gerencia).')}
        </small>
      )}
      <div className="rp-fila">
        <label className="rp-campo rp-crece"><span>Observaciones</span>
          <input name="observaciones" maxLength={300} placeholder="Opcional" /></label>
      </div>
      {tipo === 'pago' ? (
        <Reparto cuentas={cuentas} monedaPago={moneda} tipoCambio={tcUsado} montos={montos} setMontos={setMontos}
          disponible={montoCts != null && !Number.isNaN(montoCts) ? montoCts : null} />
      ) : (
        <small className="rp-ayuda">Un anticipo queda a favor de la empresa y se aplica después a las liquidaciones que se aprueben (botón «Aplicar» en la lista de pagos).</small>
      )}
      <div className="rp-fila"><button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : tipo === 'pago' ? 'Registrar pago' : 'Registrar anticipo'}</button></div>
    </form>
  );
}

/** Aplicar lo disponible de un anticipo (o lo que sobró de un pago) a liquidaciones aprobadas. */
export function AplicarPago({ accion, proveedorId, pago, cuentas }: {
  accion: Accion; proveedorId: string; pago: { id: string; numero: number; moneda: Moneda; disponible_cts: number; tipo_cambio: number | null };
  cuentas: CuentaAbierta[];
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const [abierto, setAbierto] = useState(false);
  const [montos, setMontos] = useState<Record<string, string>>({});
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  if (!abierto) return <button type="button" className="boton secundario boton-chico" onClick={() => setAbierto(true)}>Aplicar</button>;
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <input type="hidden" name="proveedor_id" value={proveedorId} />
      <input type="hidden" name="pago_id" value={pago.id} />
      <div className="rp-seccion-titulo"><strong>Aplicar {numeroComprobante(pago.numero)}</strong>
        <small>Disponible: {centavosTexto(pago.disponible_cts, pago.moneda)}{pago.tipo_cambio != null ? ` · tipo de cambio del pago ${numeroTexto(pago.tipo_cambio)}` : ' · sin tipo de cambio (solo liquidaciones en la misma moneda; gerencia o el administrador se lo pueden poner)'}</small></div>
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <Reparto cuentas={cuentas} monedaPago={pago.moneda} tipoCambio={pago.tipo_cambio} disponible={pago.disponible_cts} montos={montos} setMontos={setMontos} />
      <div className="rp-fila">
        <button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Aplicar'}</button>
        <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cancelar</button>
      </div>
    </form>
  );
}

/** Anular un pago o una aplicación, con motivo (gerencia o el administrador). */
export function AnularConMotivo({ accion, proveedorId, id, boton, ayuda }: { accion: Accion; proveedorId: string; id: string; boton: string; ayuda: string }) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const [abierto, setAbierto] = useState(false);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  if (!abierto) return <button type="button" className="boton secundario boton-chico" onClick={() => setAbierto(true)}>{boton}</button>;
  return (
    <form ref={formulario} action={enviar} className="rp-columna">
      <input type="hidden" name="proveedor_id" value={proveedorId} />
      <input type="hidden" name="id" value={id} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <label className="rp-campo rp-crece"><span>Motivo <Req /></span>
        <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Cheque rechazado por el banco" /></label>
      <small className="rp-ayuda">{ayuda}</small>
      <div className="rp-fila">
        <button className="boton peligro boton-chico" disabled={pendiente}>{pendiente ? 'Guardando…' : boton}</button>
        <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cancelar</button>
      </div>
    </form>
  );
}

/** Plazo de pago de las liquidaciones aprobadas (gerencia o el administrador, con motivo). */
export function FormularioPlazo({ accion, plazo }: { accion: Accion; plazo: number | null }) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <div className="rp-seccion-titulo"><strong>Plazo de pago</strong>
        <small>Días desde que se aprueba la liquidación hasta su vencimiento. Vale para las que se aprueben desde ahora; vacío = sin plazo.</small></div>
      {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
      <div className="rp-fila">
        <label className="rp-campo rp-corto"><span>Días</span>
          <input name="plazo_dias" inputMode="numeric" autoComplete="off" defaultValue={plazo ?? ''} placeholder="Sin plazo" /></label>
        <label className="rp-campo rp-crece"><span>Motivo <Req /></span>
          <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Política de pago de la campaña" /></label>
        <button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar plazo'}</button>
      </div>
    </form>
  );
}

/** Poner el tipo de cambio a un anticipo registrado sin él (gerencia o el administrador, con motivo). */
export function FijarTipoCambio({ accion, proveedorId, id, numero, oficial }: {
  accion: Accion; proveedorId: string; id: string; numero: number; oficial: { valor: number | null; fecha: string | null } | null;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const [abierto, setAbierto] = useState(false);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  if (!abierto) return <button type="button" className="boton secundario boton-chico" onClick={() => setAbierto(true)}>Poner tipo de cambio</button>;
  return (
    <form ref={formulario} action={enviar} className="rp-columna">
      <input type="hidden" name="proveedor_id" value={proveedorId} />
      <input type="hidden" name="id" value={id} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <label className="rp-campo rp-corto"><span>Bs por USD <Req /></span>
        <input name="tipo_cambio" required inputMode="decimal" autoComplete="off" placeholder="Ej. 6,96" /></label>
      <label className="rp-campo rp-crece"><span>Motivo <Req /></span>
        <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Tipo de cambio del día del anticipo" /></label>
      <small className="rp-ayuda">
        {numeroComprobante(numero)} se registró sin tipo de cambio: con él se puede aplicar a liquidaciones en la otra moneda. Queda escrito a mano, con el oficial al lado
        {oficial?.valor != null && oficial.fecha ? ` (el cargado a su fecha es ${numeroTexto(oficial.valor)} del ${fechaCorta(oficial.fecha)})` : ''}; una vez puesto no se cambia.
      </small>
      <div className="rp-fila">
        <button className="boton boton-chico" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar tipo de cambio'}</button>
        <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cancelar</button>
      </div>
    </form>
  );
}

/** Reglas de los pagos: banda del tipo de cambio escrito por tesorería y días hacia atrás (gerencia o el administrador). */
export function FormularioReglasPagos({ accion, toleranciaPct, atrasDias }: { accion: Accion; toleranciaPct: number; atrasDias: number }) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <div className="rp-seccion-titulo"><strong>Reglas de los pagos</strong>
        <small>Cuánto puede apartarse del tipo de cambio cargado uno que tesorería escribe a mano, y cuántos días hacia atrás puede fechar un pago. Fuera de eso registra el administrador (o alguien de tesorería que también sea de gerencia) y queda marcado.</small></div>
      {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
      <div className="rp-fila">
        <label className="rp-campo rp-corto"><span>Banda (±%) <Req /></span>
          <input name="tc_manual_tolerancia_pct" required inputMode="decimal" autoComplete="off" defaultValue={String(toleranciaPct).replace('.', ',')} /></label>
        <label className="rp-campo rp-corto"><span>Días hacia atrás <Req /></span>
          <input name="fecha_atras_dias" required inputMode="numeric" autoComplete="off" defaultValue={atrasDias} /></label>
        <label className="rp-campo rp-crece"><span>Motivo <Req /></span>
          <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Política de tesorería de la campaña" /></label>
        <button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar reglas'}</button>
      </div>
    </form>
  );
}
