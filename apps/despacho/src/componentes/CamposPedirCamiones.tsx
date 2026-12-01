'use client';
import { useEffect, useRef, useState } from 'react';

import { Req } from './Obligatorio';
import { nombreTipoTarifa, unidadesPorTonelada, type TipoTarifa } from '@/lib/tarifas';

export interface RutaPedido {
  origen: string;
  destinoFinal: string;
  incoterm: string;
  carga: string;
  toneladasTexto: string;
}
export interface VaHasta {
  puntos: { id: string; nombre: string }[];
  /** Punto elegido al abrir ('' = destino final). */
  defecto: string;
  ayuda: string | null;
  /** El envío ya tiene pedidos del tramo 1: todos van al mismo lugar, así que no se cambia aquí. */
  fijo?: boolean;
}

export interface TarifaAnterior {
  tarifa: number; tarifa_tipo: string; moneda: string; fecha: string; mismoDestino: boolean;
}

/** Fila del tarifario por ruta (Catálogos → Tarifas). */
export interface TarifaReferencia {
  transportista_id: string | null;
  origen_id: string | null;
  hasta_id: string;
  tarifa: number;
  tarifa_tipo: string;
  moneda: string;
  vigente_desde: string;
}

/** Lugares del pedido para buscar en el tarifario. */
export interface LugaresPedido {
  /** Tramo 1: fábrica de la misión (si ya existe); tramo 2: el punto de transbordo. */
  origenId: string | null;
  destinoId: string | null;
}

/** «bolsa» → «bolsas», «quintal» → «quintales». */
function pluralUnidad(nombre: string): string {
  const n = nombre.trim();
  return /[aeiouáéíóú]$/i.test(n) ? `${n}s` : `${n}es`;
}

function dinero(monto: number, moneda: string): string {
  return `${moneda === 'USD' ? 'US$' : 'Bs'} ${monto.toLocaleString('es-BO', { minimumFractionDigits: 0, maximumFractionDigits: 2 })}`;
}

/**
 * Campos de «Pedir camiones a un transportista»: transportista, camiones, presentación, tarifa en un solo
 * grupo (monto, moneda y forma de cobro) con el costo estimado al lado, y la nota plegada.
 * Los campos no son controlados: así el formulario se limpia solo al guardar bien.
 */
export default function CamposPedirCamiones({
  tramo = 1, ruta, vaHasta, transbordo = null,
  transportistas, abiertas, camionesSugeridos, presentacionEnvio, toneladasPorCamion, tipoCambio, anteriores,
  tipos, tarifario = [], lugares, alertaPct = 10,
}: {
  /** 1 = desde fábrica; 2 = desde el punto de transbordo. */
  tramo?: 1 | 2;
  ruta: RutaPedido;
  /** Solo tramo 1: «Este camión va hasta» (destino final o un punto de transbordo). */
  vaHasta?: VaHasta;
  /** Tramo 2: nombre del punto de transbordo de donde sale. */
  transbordo?: string | null;
  transportistas: { id: string; razon_social: string }[];
  abiertas: string[];
  camionesSugeridos: number;
  presentacionEnvio: string;
  toneladasPorCamion: number;
  tipoCambio: number | null;
  /** Última tarifa anotada por transportista (de preferencia, al mismo destino). */
  anteriores: Record<string, TarifaAnterior>;
  /** Formas de cobro del catálogo (las activas se ofrecen). */
  tipos: TipoTarifa[];
  /** Tarifario vigente (referencias por destino). */
  tarifario?: TarifaReferencia[];
  lugares: LugaresPedido;
  /** Avisa si la tarifa supera la de referencia en más de este porcentaje. */
  alertaPct?: number;
}) {
  const caja = useRef<HTMLDivElement>(null);
  const [v, setV] = useState({
    transportista: '', camiones: camionesSugeridos, tarifa: NaN, moneda: 'BOB', tipo: 'viaje', hasta: vaHasta?.defecto ?? '',
  });

  function leer() {
    const form = caja.current?.closest('form');
    if (!form) return;
    const d = new FormData(form);
    setV({
      transportista: String(d.get('transportista_id') ?? ''),
      camiones: Number(d.get('camiones') ?? 0),
      tarifa: Number(String(d.get('tarifa') ?? '').replace(/\s/g, '').replace(',', '.')),
      moneda: String(d.get('moneda') ?? 'BOB'),
      tipo: String(d.get('tarifa_tipo') ?? 'viaje'),
      hasta: String(d.get('hasta_id') ?? ''),
    });
  }

  // Tras «Registrar pedido» el formulario se limpia: se vuelve a calcular con los valores iniciales.
  useEffect(() => {
    const form = caja.current?.closest('form');
    if (!form) return;
    const alLimpiar = () => window.setTimeout(leer, 0);
    form.addEventListener('reset', alLimpiar);
    return () => form.removeEventListener('reset', alLimpiar);
  }, []);

  function usarAnterior(a: { tarifa: number; moneda: string; tarifa_tipo: string }) {
    const form = caja.current?.closest('form');
    if (!form) return;
    const campo = (n: string) => form.elements.namedItem(n) as HTMLInputElement | HTMLSelectElement | null;
    const t = campo('tarifa'); if (t) t.value = String(a.tarifa);
    const m = campo('moneda'); if (m) m.value = a.moneda;
    const p = campo('tarifa_tipo'); if (p) p.value = a.tarifa_tipo;
    leer();
  }

  const anterior = v.transportista ? anteriores[v.transportista] : undefined;
  const camiones = Number.isInteger(v.camiones) && v.camiones > 0 ? v.camiones : 0;
  const hayTarifa = Number.isFinite(v.tarifa) && v.tarifa > 0;
  // Por camión, o por peso: tarifa × toneladas del camión × unidades por tonelada (bolsas, quintales…).
  const porCamionDe = (tarifa: number, tipo: string) => {
    const u = unidadesPorTonelada(tipo, tipos);
    return u === null ? tarifa : tarifa * toneladasPorCamion * u;
  };
  const unidades = unidadesPorTonelada(v.tipo, tipos);
  const porCamion = porCamionDe(v.tarifa, v.tipo);
  const total = hayTarifa && camiones > 0 ? porCamion * camiones : null;
  const otra = total != null && tipoCambio
    ? (v.moneda === 'USD' ? dinero(total * tipoCambio, 'BOB') : dinero(total / tipoCambio, 'USD'))
    : null;
  const enBs = (monto: number, moneda: string) => (moneda === 'USD' ? monto * (tipoCambio ?? 6.96) : monto);

  // Tarifa de referencia: al lugar donde termina el camión; gana la del mismo transportista y la del mismo origen.
  const hastaId = v.hasta || lugares.destinoId;
  const referencia = hastaId
    ? tarifario
      .filter((r) => r.hasta_id === hastaId
        && (r.transportista_id === null || r.transportista_id === v.transportista)
        && (r.origen_id === null || r.origen_id === lugares.origenId))
      .sort((a, b) => Number(b.transportista_id !== null) - Number(a.transportista_id !== null)
        || Number(b.origen_id !== null) - Number(a.origen_id !== null)
        || b.vigente_desde.localeCompare(a.vigente_desde))[0] ?? null
    : null;
  const refPorCamionBs = referencia ? enBs(porCamionDe(Number(referencia.tarifa), referencia.tarifa_tipo), referencia.moneda) : null;
  const escritaPorCamionBs = hayTarifa ? enBs(porCamion, v.moneda) : null;
  const exceso = refPorCamionBs && escritaPorCamionBs ? (escritaPorCamionBs / refPorCamionBs - 1) * 100 : null;
  const textoRef = referencia ? `${dinero(Number(referencia.tarifa), referencia.moneda)} por ${nombreTipoTarifa(referencia.tarifa_tipo, tipos)}` : '';

  const puntoHasta = vaHasta?.puntos.find((x) => x.id === v.hasta)?.nombre ?? null;
  const desde = tramo === 2 ? (transbordo ?? 'Transbordo') : ruta.origen;
  const hasta = puntoHasta ?? ruta.destinoFinal;

  return (
    <div ref={caja} onChange={leer} onInput={leer} className="campos-pedir">
      {tramo === 2 && <input type="hidden" name="tramo" value="2" />}
      <p className="ruta-pedido">
        <span className="ruta-tramo">{desde} <span aria-hidden="true">→</span> {hasta}</span>
        {puntoHasta && <span className="ruta-transbordo">transbordo · luego sigue a {ruta.destinoFinal}</span>}
        {tramo === 2 && <span className="ruta-transbordo">tramo 2</span>}
        <span className="ruta-dato">{ruta.incoterm}</span>
        {tramo === 1 && <span className="ruta-dato">Carga {ruta.carga}</span>}
        <span className="ruta-dato">{ruta.toneladasTexto}</span>
      </p>
      <p className="subtitulo-pedir"><span aria-hidden="true">A</span>Quién y cuántos</p>
      <div className="fila-pedir">
        <label className="campo-transportista">Transportista <Req />
          <select name="transportista_id" required defaultValue="">
            <option value="">Seleccione…</option>
            {transportistas.map((t) => (
              <option key={t.id} value={t.id} disabled={abiertas.includes(t.id)}>
                {t.razon_social}{abiertas.includes(t.id) ? ' (ya tiene un pedido abierto)' : ''}
              </option>
            ))}
          </select>
        </label>
        <label className="campo-camiones">Camiones <Req />
          <input name="camiones" type="number" min={1} max={60} inputMode="numeric" required defaultValue={camionesSugeridos} />
        </label>
        <label className="campo-presentacion">{tramo === 2 ? 'Presentación en el transbordo' : 'Presentación en fábrica'}
          <input name="presentacion" type="datetime-local" />
          <span className="ayuda-campo">{tramo === 2 ? 'Vacío = día y hora a coordinar.' : `Vacío = la del envío (${presentacionEnvio}).`}</span>
        </label>
        {vaHasta && (
          <label className="campo-hasta">Este camión va hasta <Req />
            {vaHasta.fijo && <input type="hidden" name="hasta_id" value={vaHasta.defecto} />}
            <select name={vaHasta.fijo ? undefined : 'hasta_id'} defaultValue={vaHasta.defecto} disabled={vaHasta.fijo}>
              <option value="">Destino final: {ruta.destinoFinal}</option>
              {vaHasta.puntos.length > 0 && (
                <optgroup label="Transbordo en…">
                  {vaHasta.puntos.map((x) => <option key={x.id} value={x.id}>Transbordo en {x.nombre}</option>)}
                </optgroup>
              )}
            </select>
            {vaHasta.ayuda && <span className="ayuda-campo">{vaHasta.ayuda}</span>}
          </label>
        )}
      </div>

      <p className="subtitulo-pedir"><span aria-hidden="true">B</span>Tarifa del flete <small>(opcional)</small></p>
      <div className="fila-tarifa">
        <fieldset className="grupo-tarifa">
          <legend>Tarifa del flete <span className="opcional">(opcional)</span></legend>
          <div className="tarifa-unida">
            <input name="tarifa" inputMode="decimal" placeholder="Ej. 1500" aria-label="Monto de la tarifa" />
            <select name="moneda" defaultValue="BOB" aria-label="Moneda">
              <option value="BOB">Bs</option>
              <option value="USD">US$</option>
            </select>
            <select name="tarifa_tipo" defaultValue="viaje" aria-label="Tarifa por">
              {tipos.filter((t) => t.activo).map((t) => (
                <option key={t.clave} value={t.clave}>por {nombreTipoTarifa(t.clave, tipos)}</option>
              ))}
            </select>
          </div>
          {referencia && (
            <p className="sugerencia-tarifa">
              Tarifario{referencia.transportista_id ? ' de este transportista' : ''}: <strong>{textoRef}</strong>.{' '}
              <button type="button" className="boton-texto verde" onClick={() => usarAnterior(referencia)}>Usar esta tarifa</button>
            </p>
          )}
          {exceso !== null && exceso > alertaPct && (
            <p className="alerta-tarifa" role="alert">
              Esta tarifa es {Math.round(exceso)} % más alta que la del tarifario ({textoRef}). Revise antes de registrar.
            </p>
          )}
          {!referencia && anterior && (
            <p className="sugerencia-tarifa">
              Última tarifa {anterior.mismoDestino ? 'a este destino' : 'con este transportista'}:{' '}
              <strong>{dinero(anterior.tarifa, anterior.moneda)} por {nombreTipoTarifa(anterior.tarifa_tipo, tipos)}</strong>{' '}
              ({anterior.fecha}).{' '}
              <button type="button" className="boton-texto verde" onClick={() => usarAnterior(anterior)}>Usar esta tarifa</button>
            </p>
          )}
        </fieldset>
        <div className={`costo-estimado${total == null ? ' sin-tarifa' : ''}`} aria-live="polite">
          <span className="costo-estimado-titulo">Costo estimado</span>
          {total == null ? (
            <span className="costo-estimado-detalle">Escriba la tarifa para calcularlo.</span>
          ) : (
            <>
              <strong>{dinero(total, v.moneda)}</strong>
              <span className="costo-estimado-detalle">
                {camiones} × {dinero(porCamion, v.moneda)}
                {unidades !== null
                  ? ` (≈ ${(toneladasPorCamion * unidades).toLocaleString('es-BO', { maximumFractionDigits: 1 })} ${unidades === 1 ? 't' : pluralUnidad(tipos.find((t) => t.clave === v.tipo)?.nombre ?? 'unidad')} por camión)`
                  : ''}
                {otra ? ` · ≈ ${otra}` : ''}
              </span>
            </>
          )}
        </div>
      </div>

      <p className="subtitulo-pedir"><span aria-hidden="true">C</span>Nota para el transportista <small>(opcional · va en el WhatsApp)</small></p>
      <label className="campo-nota-transportista">
        <span className="cabeza-nota">Nota para el transportista <span className="opcional">Opcional · va en el mensaje de WhatsApp</span></span>
        <textarea name="nota" maxLength={500} rows={3}
          placeholder="Ej.: carpa y lona en buen estado, carrocería limpia y seca, no apilar más de 20 bolsas." />
      </label>
    </div>
  );
}
