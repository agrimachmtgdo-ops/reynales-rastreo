'use client';
import { useId } from 'react';
import { CampoFechaHora } from './CampoHora';
import IconoTrazo from './IconoTrazo';
import { cuantos } from '@/lib/cargaLocal';
import { bs } from '@/lib/estiba';
import {
  cantidadDe, MODALIDADES_CARGA, participanteNuevo, type Estibaje, type GrupoCarga, type Modalidad, type OpcionesEstiba, type Participante, type RevisionEstibaje, type TrabajoAnotado,
} from '@/lib/estibaLocal';
import './estibaje.css';

const QUITAR = 'M6 6l12 12M18 6L6 18';
const siguiente = (lista: { clave: number }[]) => Math.max(-1, ...lista.map((x) => x.clave)) + 1;

/**
 * «Estibaje de la carga»: quién cargó los sacos y qué trabajos adicionales hizo. Vale para la carga de una venta local y para
 * identificar una que quedó sin anotar. Se pide por producto, nunca por lote. Los montos solo salen a quien puede verlos.
 */
export default function EstibajeCarga({ valor, poner, revision, grupos, opciones, titulo = 'Estibaje de la carga', soloTrabajos = false, ayudaObservaciones }: {
  valor: Estibaje; poner: (f: (v: Estibaje) => Estibaje) => void; revision: RevisionEstibaje; grupos: GrupoCarga[]; opciones: OpcionesEstiba;
  titulo?: string; /** Todos los sacos ya están identificados: solo se agregan trabajos. */ soloTrabajos?: boolean; ayudaObservaciones?: string;
}) {
  const base = useId();
  const mixta = valor.modalidad === 'mixta';
  const cambiar = (clave: number, c: Partial<Participante>) => poner((v) => ({ ...v, participantes: v.participantes.map((p) => (p.clave === clave ? { ...p, ...c } : p)) }));
  const trabajo = (clave: number, c: Partial<TrabajoAnotado>) => poner((v) => ({ ...v, trabajos: v.trabajos.map((t) => (t.clave === clave ? { ...t, ...c } : t)) }));
  const elegir = (m: Estibaje['modalidad']) => poner((v) => ({
    ...v, modalidad: m,
    participantes: m === 'mixta'
      ? [{ ...participanteNuevo(0, v.modalidad && v.modalidad !== 'mixta' ? v.modalidad : 'cuadrilla'), cuadrilla: v.participantes[0]?.cuadrilla ?? '' }, participanteNuevo(1)]
      : [{ ...participanteNuevo(0, m), cuadrilla: '' }],
  }));
  const cuadrillas = (tipo?: 'planta' | 'externa') => opciones.cuadrillas.filter((q) => !tipo || q.tipo === tipo);
  const jefe = (id: string) => opciones.cuadrillas.find((q) => q.id === id)?.jefe;
  const unSoloProducto = grupos.length === 1 ? grupos[0]! : null;

  /** Los datos que pide cada modalidad: cuadrilla, responsable o equipo. */
  const quien = (p: Participante, m: Modalidad | '', k: number) => {
    const cual = mixta ? ` del participante ${k + 1}` : '';
    return (
      <>
        {m === 'cuadrilla' || (m === 'planta' && cuadrillas('planta').length > 0) ? (
          <label>{m === 'cuadrilla' ? 'Cuadrilla *' : 'Cuadrilla de planta'}
            <select value={p.cuadrilla} onChange={(e) => cambiar(p.clave, { cuadrilla: e.target.value })} aria-label={`Cuadrilla${cual}`}>
              <option value="">{m === 'cuadrilla' ? (cuadrillas('externa').length ? 'Elija la cuadrilla…' : 'No hay cuadrillas externas activas') : 'Sin cuadrilla: escriba el responsable'}</option>
              {cuadrillas(m === 'cuadrilla' ? 'externa' : 'planta').map((q) => <option key={q.id} value={q.id}>{q.nombre}</option>)}
            </select>
            {p.cuadrilla ? <small>Jefe: {jefe(p.cuadrilla) ?? 'sin anotar'}</small> : null}
          </label>
        ) : null}
        {m === 'mecanizada' ? (
          <label>Equipo usado *<input value={p.metodo} maxLength={80} placeholder="Ej. montacargas" autoComplete="off" onChange={(e) => cambiar(p.clave, { metodo: e.target.value })} aria-label={`Equipo usado${cual}`} /></label>
        ) : null}
        {m ? (
          <label>{m === 'planta' && !p.cuadrilla ? 'Responsable *' : m === 'cuadrilla' ? 'Responsable, si no fue el jefe' : 'Responsable'}
            <input value={p.responsable} maxLength={80} autoComplete="off" onChange={(e) => cambiar(p.clave, { responsable: e.target.value })} aria-label={`Responsable${cual}`} />
          </label>
        ) : null}
      </>
    );
  };

  return (
    <section className="estibaje" aria-labelledby={`${base}-t`}>
      <h3 id={`${base}-t`}>{titulo}</h3>
      {!soloTrabajos ? (
        <>
          <div className="estibaje-campos">
            <label>Quién hizo la carga *
              <select value={valor.modalidad} onChange={(e) => elegir(e.target.value as Estibaje['modalidad'])}>
                <option value="">Elija la modalidad…</option>
                {MODALIDADES_CARGA.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
              </select>
              {valor.modalidad && valor.modalidad !== 'mixta' && valor.modalidad !== 'cuadrilla' ? <small>No genera pago de estiba.</small> : null}
            </label>
            {!mixta && valor.modalidad && valor.participantes[0] ? quien(valor.participantes[0], valor.modalidad as Modalidad, 0) : null}
          </div>

          {!mixta && valor.modalidad ? (
            <ul className="estibaje-sacos">
              {grupos.map((g) => <li key={g.clave}><span>{g.producto} · {cuantos(g.sacos, g.presentacion)}</span></li>)}
            </ul>
          ) : null}

          {mixta ? (
            <>
              {valor.participantes.map((p, k) => (
                <div key={p.clave} className="estibaje-fila" role="group" aria-label={`Participante ${k + 1}`}>
                  <div className="estibaje-campos">
                    <label>Participante {k + 1} *
                      <select value={p.modalidad} onChange={(e) => cambiar(p.clave, { modalidad: e.target.value as Modalidad | '', cuadrilla: '', metodo: '' })}>
                        <option value="">Elija la modalidad…</option>
                        {MODALIDADES_CARGA.filter((m) => m.id !== 'mixta').map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                      </select>
                      {p.modalidad && p.modalidad !== 'cuadrilla' ? <small>No genera pago de estiba.</small> : null}
                    </label>
                    {quien(p, p.modalidad, k)}
                    {grupos.map((g) => (
                      <label key={g.clave} className="estibaje-cantidad">{g.presentacion === 'granel' ? 'Kilos' : 'Sacos'}{unSoloProducto ? ' *' : ` de ${g.producto}`}
                        <input inputMode="numeric" autoComplete="off" value={cantidadDe(valor, p, g)} onChange={(e) => cambiar(p.clave, { cantidades: { ...p.cantidades, [g.clave]: e.target.value } })}
                          aria-label={`${g.presentacion === 'granel' ? 'Kilos' : 'Sacos'} de ${g.producto} del participante ${k + 1}`} />
                      </label>
                    ))}
                  </div>
                  <button type="button" className="estibaje-quitar" hidden={valor.participantes.length <= 2} onClick={() => poner((v) => ({ ...v, participantes: v.participantes.filter((x) => x.clave !== p.clave) }))} aria-label={`Quitar el participante ${k + 1}`} title="Quitar"><IconoTrazo d={QUITAR} tamano={16} /></button>
                </div>
              ))}
              <div className="estibaje-pie">
                <button type="button" className="boton secundario boton-chico" onClick={() => poner((v) => ({ ...v, participantes: [...v.participantes, participanteNuevo(siguiente(v.participantes))] }))}>Agregar participante</button>
                <ul className="estibaje-sacos" aria-live="polite">
                  {grupos.map((g) => {
                    const f = revision.faltan[g.clave] ?? 0;
                    return <li key={g.clave}><span>{unSoloProducto ? 'Cargados' : g.producto}: {cuantos(g.sacos, g.presentacion)}</span> <strong className={f === 0 ? 'estibaje-bien' : 'estibaje-mal'}>{f === 0 ? 'repartidos completos' : f > 0 ? `faltan ${cuantos(f, g.presentacion)}` : `sobran ${cuantos(-f, g.presentacion)}`}</strong></li>;
                  })}
                </ul>
              </div>
            </>
          ) : null}
        </>
      ) : null}

      {opciones.trabajos.length > 0 ? (
        <>
          {valor.trabajos.map((t, k) => {
            const elegido = opciones.trabajos.find((x) => x.id === t.trabajo);
            return (
              <div key={t.clave} className="estibaje-fila" role="group" aria-label={`Trabajo adicional ${k + 1}`}>
                <div className="estibaje-campos">
                  <label>Trabajo adicional *
                    <select value={t.trabajo} onChange={(e) => trabajo(t.clave, { trabajo: e.target.value })}>
                      <option value="">Elija el trabajo…</option>
                      {opciones.trabajos.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
                    </select>
                  </label>
                  <label>Cuadrilla *
                    <select value={t.cuadrilla} onChange={(e) => trabajo(t.clave, { cuadrilla: e.target.value })}>
                      <option value="">Elija la cuadrilla…</option>
                      {cuadrillas().map((q) => <option key={q.id} value={q.id}>{q.nombre}{q.tipo === 'planta' ? ' (planta, no cobra)' : ''}</option>)}
                    </select>
                  </label>
                  {elegido?.unidad === 'saco' ? (
                    <label className="estibaje-cantidad">Sacos *<input inputMode="numeric" autoComplete="off" value={t.cantidad} onChange={(e) => trabajo(t.clave, { cantidad: e.target.value })} /></label>
                  ) : elegido ? <p className="estibaje-nota">Se paga una vez por el servicio.</p> : null}
                </div>
                <button type="button" className="estibaje-quitar" onClick={() => poner((v) => ({ ...v, trabajos: v.trabajos.filter((x) => x.clave !== t.clave) }))} aria-label={`Quitar el trabajo adicional ${k + 1}`} title="Quitar"><IconoTrazo d={QUITAR} tamano={16} /></button>
              </div>
            );
          })}
          <div className="estibaje-pie">
            <button type="button" className="boton secundario boton-chico" onClick={() => poner((v) => ({ ...v, trabajos: [...v.trabajos, { clave: siguiente(v.trabajos), trabajo: '', cuadrilla: valor.participantes[0]?.cuadrilla ?? '', cantidad: '' }] }))}>Agregar trabajo adicional</button>
            <span className="estibaje-nota">Solo si se hizo: envasado, traslado, apilado…</span>
          </div>
        </>
      ) : <p className="estibaje-nota">No hay trabajos adicionales en el catálogo. El administrador los crea, con su precio, en Estiba › Tarifas y trabajos.</p>}

      <div className="estibaje-campos">
        <label>Fecha y hora del trabajo
          <CampoFechaHora etiqueta="Trabajo" defaultValue={valor.efectiva} parcial onChange={(efectiva) => poner((v) => ({ ...v, efectiva }))} />
          <small>{ayudaObservaciones ? 'Vacía: la hora en que se registró la carga.' : 'Vacía: la hora en que lo registre.'}</small>
        </label>
        <label className="estibaje-ancho">Observaciones{ayudaObservaciones ? ' *' : ''}
          <input value={valor.observaciones} maxLength={300} autoComplete="off" onChange={(e) => poner((v) => ({ ...v, observaciones: e.target.value }))} />
          {ayudaObservaciones ? <small>{ayudaObservaciones}</small> : null}
        </label>
      </div>

      {revision.sinTarifa.length > 0 ? (
        <p className="mensaje-aviso">Falta la tarifa de {revision.sinTarifa.join(', ')}. Puede registrar el trabajo, pero no se podrá liquidar hasta que el administrador la cargue.</p>
      ) : revision.estimado !== null && (revision.pagan > 0 || revision.estimado > 0) ? (
        <p className="estibaje-nota">A cuenta de la cuadrilla: <strong>{bs(revision.estimado)}</strong>. No se suma a la nota ni a la deuda del cliente.</p>
      ) : null}
    </section>
  );
}
