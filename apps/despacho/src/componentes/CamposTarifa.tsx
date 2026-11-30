'use client';
import { useEffect, useMemo, useRef, useState } from 'react';
import { Req } from './Obligatorio';
import { montoPorCamion, nombreTipoTarifa, type TipoTarifa } from '@/lib/tarifas';
import { TONELADAS_POR_CAMION } from '@/lib/pedidos';

export interface TarifaCampos {
  id: string;
  transportista_id: string | null;
  origen_id: string | null;
  hasta_id: string;
  tarifa: number;
  tarifa_tipo: string;
  moneda: string;
  vigente_desde: string;
  vigente_hasta: string | null;
  nota: string | null;
}
interface Lugar { id: string; nombre: string; tipo: string }
interface Transportista { id: string; razon_social: string }

const hoyLaPaz = () => new Intl.DateTimeFormat('en-CA', { timeZone: 'America/La_Paz' }).format(new Date());
const fecha = (d: string) => d.split('-').reverse().join('/');
const simbolo = (m: string) => (m === 'USD' ? 'US$' : 'Bs');
const cifra = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 2 });
/** «1.500», «1500,50» o «1500.5» → número (igual que el servidor). */
function leerMonto(t: string): number | null {
  const s = t.trim();
  if (!s) return null;
  const n = Number(/,\d{1,2}$/.test(s) ? s.replace(/\./g, '').replace(',', '.') : s.replace(/,/g, ''));
  return Number.isFinite(n) && n > 0 ? n : null;
}
/** «bolsa» → «bolsas», «quintal» → «quintales». */
const plural = (n: string) => (/[aeiouáéó]$/i.test(n) ? `${n}s` : `${n}es`);
/** Día anterior a una fecha aaaa-mm-dd. */
function diaAntes(d: string): string {
  const f = new Date(`${d}T12:00:00Z`);
  f.setUTCDate(f.getUTCDate() - 1);
  return f.toISOString().slice(0, 10);
}
/** Último día del mes de una fecha aaaa-mm-dd. */
function finDeMes(d: string): string {
  const [a = 2026, m = 1] = d.split("-").map(Number);
  return new Date(Date.UTC(a, m, 0)).toISOString().slice(0, 10);
}

/**
 * Campos de una tarifa del tarifario en tres secciones (Ruta, Precio, Vigencia).
 * Muestra en vivo cuánto cuesta un camión y avisa si la ruta ya tiene una tarifa abierta;
 * al agregar, ofrece cerrar la anterior el día antes de que empiece la nueva.
 */
export default function CamposTarifa({
  t, base, origenes, destinos, transportistas, tipos, tarifas,
}: {
  /** Tarifa que se corrige (edición). */
  t?: TarifaCampos;
  /** Valores iniciales de una tarifa nueva (por ejemplo, al renovar una existente). */
  base?: TarifaCampos;
  origenes: (Lugar & { pais?: string })[];
  destinos: Lugar[];
  transportistas: Transportista[];
  tipos: TipoTarifa[];
  /** Todo el tarifario, para avisar de tarifas repetidas. */
  tarifas: TarifaCampos[];
}) {
  const ini = t ?? base;
  const sufijo = t ? `-${t.id}` : '-nueva';
  const valores = () => ({
    origen: ini?.origen_id ?? '',
    hasta: ini?.hasta_id ?? '',
    transportista: ini?.transportista_id ?? '',
    monto: t ? String(t.tarifa).replace('.', ',') : '',
    moneda: ini?.moneda ?? 'BOB',
    tipo: ini?.tarifa_tipo ?? 'viaje',
    desde: t?.vigente_desde ?? hoyLaPaz(),
    hastaFecha: t?.vigente_hasta ?? '',
  });
  const [v, setV] = useState(valores);
  const campo = (k: keyof ReturnType<typeof valores>) => (e: { target: { value: string } }) => setV((x) => ({ ...x, [k]: e.target.value }));
  const raiz = useRef<HTMLDivElement>(null);

  // «Cancelar» y el guardado limpian el formulario con reset(): el resumen en vivo vuelve a los valores iniciales.
  useEffect(() => {
    const form = raiz.current?.closest('form');
    if (!form) return;
    const alLimpiar = () => setV(valores());
    form.addEventListener('reset', alLimpiar);
    return () => form.removeEventListener('reset', alLimpiar);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const nombreLugar = (id: string) => [...origenes, ...destinos].find((l) => l.id === id)?.nombre;
  const monto = leerMonto(v.monto);
  const tipo = tipos.find((x) => x.clave === v.tipo);
  const porPeso = tipo?.kg_por_unidad != null;
  const mismoLugar = !!v.origen && v.origen === v.hasta;
  const fechasAlReves = !!v.hastaFecha && !!v.desde && v.hastaFecha < v.desde;

  // Tarifas de la misma ruta y transportista que siguen abiertas el día que empieza esta.
  const parecidas = useMemo(() => {
    if (!v.hasta) return [];
    return tarifas.filter((x) =>
      x.id !== t?.id && x.hasta_id === v.hasta && (x.origen_id ?? '') === v.origen && (x.transportista_id ?? '') === v.transportista
      && (!x.vigente_hasta || x.vigente_hasta >= v.desde));
  }, [tarifas, t?.id, v.hasta, v.origen, v.transportista, v.desde]);
  // Solo se puede cerrar sola una tarifa que empezó antes que esta.
  const anterior = !t ? parecidas.find((x) => x.vigente_desde < v.desde) : undefined;
  const choques = parecidas.filter((x) => x !== anterior);

  const costoCamion = monto == null ? null : montoPorCamion(monto, v.tipo, TONELADAS_POR_CAMION, tipos);
  const porTonelada = costoCamion == null ? null : costoCamion / TONELADAS_POR_CAMION;
  const tiposVisibles = tipos.filter((x) => x.activo || x.clave === ini?.tarifa_tipo);

  return (
    <div ref={raiz} className="campos-tarifa">
      <fieldset className="seccion-form" aria-labelledby={`sec-ruta${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-ruta${sufijo}`}>Ruta</legend>
          <p>De dónde sale y hasta dónde llega. Deje origen o transportista en «Cualquiera» para una tarifa general.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-cliente">
          <label><span className="etiqueta-campo">Origen</span>
            <select name="origen_id" value={v.origen} onChange={campo('origen')}>
              <option value="">Cualquier origen</option>
              {origenes.map((l) => <option key={l.id} value={l.id}>{l.nombre}{l.tipo === 'fabrica' ? ' (fábrica)' : ''}</option>)}
            </select>
          </label>
          <label><span className="etiqueta-campo">Destino o punto de transbordo <Req /></span>
            <select name="hasta_id" required value={v.hasta} onChange={campo('hasta')}
              aria-invalid={mismoLugar || undefined} aria-describedby={mismoLugar ? `aviso-lugar${sufijo}` : undefined}>
              <option value="">Seleccione…</option>
              {destinos.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
            </select>
            {mismoLugar && <span className="error-campo" id={`aviso-lugar${sufijo}`}>El origen y el destino son el mismo lugar.</span>}
          </label>
          <label className="campo-ancho"><span className="etiqueta-campo">Transportista</span>
            <select name="transportista_id" value={v.transportista} onChange={campo('transportista')}>
              <option value="">Cualquier transportista</option>
              {transportistas.map((x) => <option key={x.id} value={x.id}>{x.razon_social}</option>)}
            </select>
            <span className="ayuda-campo">Si hay tarifa de un transportista y otra general, al pedir camiones gana la del transportista.</span>
          </label>
        </div>
      </fieldset>

      <fieldset className="seccion-form" aria-labelledby={`sec-precio${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-precio${sufijo}`}>Precio</legend>
          <p>Monto acordado y forma de cobro: por camión (viaje) o por peso (tonelada, bolsa, quintal).</p>
        </div>
        <div className="seccion-campos">
          <fieldset className="grupo-tarifa">
            <legend>Tarifa <Req /></legend>
            <div className="tarifa-unida">
              <input name="tarifa" inputMode="decimal" required placeholder="Ej. 1.500" aria-label="Monto de la tarifa"
                aria-describedby={`costo-camion${sufijo}`} value={v.monto} onChange={campo('monto')} autoComplete="off" />
              <select name="moneda" value={v.moneda} onChange={campo('moneda')} aria-label="Moneda">
                <option value="BOB">Bs</option>
                <option value="USD">US$</option>
              </select>
              <select name="tarifa_tipo" value={v.tipo} onChange={campo('tipo')} aria-label="Forma de cobro">
                {tiposVisibles.map((x) => <option key={x.clave} value={x.clave}>por {nombreTipoTarifa(x.clave, tipos)}</option>)}
              </select>
            </div>
          </fieldset>
          <p className={`costo-tarifa${costoCamion == null ? ' vacio' : ''}`} id={`costo-camion${sufijo}`} aria-live="polite">
            {costoCamion == null ? (
              v.monto.trim() ? 'Escriba un monto válido, por ejemplo 1.500 o 48,6.' : `Al escribir el monto verá cuánto cuesta un camión de ${TONELADAS_POR_CAMION} t.`
            ) : porPeso ? (
              <>Un camión de {TONELADAS_POR_CAMION} t cuesta <strong>{simbolo(v.moneda)} {cifra(costoCamion)}</strong>
                {' '}({cifra(TONELADAS_POR_CAMION * 1000 / tipo!.kg_por_unidad!)} {plural(tipo!.nombre)} × {simbolo(v.moneda)} {cifra(monto!)}).</>
            ) : (
              <>Cada camión cuesta <strong>{simbolo(v.moneda)} {cifra(costoCamion)}</strong>, unos {simbolo(v.moneda)} {cifra(porTonelada!)} por tonelada si lleva {TONELADAS_POR_CAMION} t.</>
            )}
          </p>
        </div>
      </fieldset>

      <fieldset className="seccion-form" aria-labelledby={`sec-vig${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-vig${sufijo}`}>Vigencia y nota</legend>
          <p>Desde cuándo vale el precio. Sin fecha de fin, vale hasta que lo cambie.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-cliente">
          <label><span className="etiqueta-campo">Vigente desde</span>
            <span className="campo-con-boton">
              <input name="vigente_desde" type="date" value={v.desde} onChange={campo('desde')} />
              <button type="button" className="boton secundario" onClick={() => setV((x) => ({ ...x, desde: hoyLaPaz() }))}>Hoy</button>
            </span>
          </label>
          <label><span className="etiqueta-campo">Vigente hasta <span className="opcional">(opcional)</span></span>
            <input name="vigente_hasta" type="date" value={v.hastaFecha} min={v.desde || undefined} onChange={campo('hastaFecha')}
              aria-invalid={fechasAlReves || undefined} aria-describedby={`ayuda-hasta${sufijo}`} />
            <span className="atajos-fecha">
              <button type="button" className="pastilla-atajo" aria-pressed={!v.hastaFecha} onClick={() => setV((x) => ({ ...x, hastaFecha: '' }))}>Sin fecha de fin</button>
              <button type="button" className="pastilla-atajo" onClick={() => setV((x) => ({ ...x, hastaFecha: finDeMes(x.desde || hoyLaPaz()) }))}>Fin de mes</button>
            </span>
            <span className={fechasAlReves ? 'error-campo' : 'ayuda-campo'} id={`ayuda-hasta${sufijo}`}>
              {fechasAlReves ? 'Termina antes de empezar: revise las fechas.' : v.hastaFecha ? `Vale del ${fecha(v.desde)} al ${fecha(v.hastaFecha)}.` : 'Vale hasta que la cambie o la cierre.'}
            </span>
          </label>
          <label className="campo-ancho"><span className="etiqueta-campo">Nota <span className="opcional">(opcional)</span></span>
            <input name="nota" maxLength={300} defaultValue={ini?.nota ?? ''} placeholder="Ej. acuerdo de noviembre, incluye estadía de 1 día" />
          </label>
        </div>
      </fieldset>

      {(v.hasta || monto != null) && (
        <div className="resumen-tarifa" aria-live="polite">
          <span className="resumen-ruta">{v.origen ? nombreLugar(v.origen) : 'Cualquier origen'} → {v.hasta ? nombreLugar(v.hasta) : '…'}</span>
          <span>{v.transportista ? transportistas.find((x) => x.id === v.transportista)?.razon_social : 'Cualquier transportista'}</span>
          {monto != null && <strong>{simbolo(v.moneda)} {cifra(monto)} por {nombreTipoTarifa(v.tipo, tipos)}</strong>}
        </div>
      )}

      {anterior && (
        <div className="aviso-tarifa">
          <p>
            Esta ruta ya tiene una tarifa abierta: <strong>{simbolo(anterior.moneda)} {cifra(anterior.tarifa)} por {nombreTipoTarifa(anterior.tarifa_tipo, tipos)}</strong>,
            {' '}desde el {fecha(anterior.vigente_desde)}{anterior.vigente_hasta ? ` hasta el ${fecha(anterior.vigente_hasta)}` : ' sin fecha de fin'}.
            {monto != null && anterior.moneda === v.moneda && anterior.tarifa_tipo === v.tipo && (
              <> La nueva es {monto >= anterior.tarifa ? `${cifra((monto / anterior.tarifa - 1) * 100)} % mayor` : `${cifra((1 - monto / anterior.tarifa) * 100)} % menor`}.</>
            )}
          </p>
          <label className="casilla" key={anterior.id}>
            <input type="checkbox" name="cerrar_anterior" value={anterior.id} defaultChecked />
            Cerrar la anterior el {fecha(diaAntes(v.desde))}, un día antes de que empiece esta
          </label>
        </div>
      )}
      {choques.length > 0 && (
        <div className="aviso-tarifa">
          <p>
            {t ? 'Otra tarifa' : 'Ya hay una tarifa'} de esta misma ruta y transportista vale en esas fechas
            {' '}({choques.map((x) => `${simbolo(x.moneda)} ${cifra(x.tarifa)} desde el ${fecha(x.vigente_desde)}`).join('; ')}).
            {' '}Se puede guardar igual, pero conviene corregir esa en lugar de tener dos.
          </p>
        </div>
      )}
    </div>
  );
}
