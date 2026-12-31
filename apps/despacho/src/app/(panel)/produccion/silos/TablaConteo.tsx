'use client';
import Link from 'next/link';
import { startTransition, useActionState, useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from 'react';
import CamposFirma from '@/app/planta/CamposFirma';
import FormularioAccion from '@/componentes/FormularioAccion';
import { useErrorCampo, type ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { leerKg } from '@/lib/pesos';
import {
  alturaTexto, diferenciaPct, ESTADO_CONTEO, estadoSilo, grupoSilo, GRUPOS_SILO, kgConSigno, pctConSigno, puedeCerrarLote,
  casosPorContar, casoVinculado, resumenConteo, semaforoConteo, type CasoInventario, type SiloConteo,
} from '@/lib/conteoSilos';
import type { EstimadoReal } from '@/lib/estimado';
import { anularCierreLote, registrarCierreLote, registrarConteos } from './acciones';
import MedidaAltura from './MedidaAltura';
import ResumenCierreLote from './ResumenCierreLote';

export interface EstimadoSilo { ahora: EstimadoReal | null; cierre: EstimadoReal | null; fechaCierre: string | null }

const kg = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
const fechaCorta = (f: string) => new Date(f).toLocaleDateString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'America/La_Paz' });

/**
 * Obs. 45, 46 y 47 · Conteo de silos (diseño Subframe «Conteo de silos»): tabla compacta agrupada (harina, soya,
 * galpones y descarte, otros) con la diferencia y el semáforo mientras se escribe; a la derecha el resultado y la firma.
 * Los silos de harina muestran estimado y envasado en su fila; el cierre de lote sale del menú ⋮ de un silo contado en 0.
 */
export default function TablaConteo({ casos, casoPedido, silos, deProducto, estimados, tolerancia, jefes, operaPlanta, apruebaTurnos, esAdmin }: {
  casos: CasoInventario[]; casoPedido: string | null; silos: SiloConteo[]; deProducto: string[]; estimados: Record<string, EstimadoSilo>; tolerancia: number;
  jefes: { id: string; nombre: string }[]; operaPlanta: boolean; apruebaTurnos: boolean; esAdmin: boolean;
}) {
  const accionSegura = useCallback(async (previo: Resultado | null, datos: FormData): Promise<Resultado> => {
    try { return await registrarConteos(previo, datos); } catch {
      return { ok: false, mensaje: 'No se pudo guardar (sin conexión o error inesperado). Lo escrito sigue en la tabla; intente de nuevo.' };
    }
  }, []);
  const [estado, enviar, pendiente] = useActionState(accionSegura, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [escrito, setEscrito] = useState<Record<string, string>>({});
  const [porAltura, setPorAltura] = useState<Record<string, number | null>>({});
  const [vuelta, setVuelta] = useState(0);
  const [abiertos, setAbiertos] = useState<Record<string, boolean>>({});
  const [modal, setModal] = useState<{ tipo: 'cierre' | 'anular'; silo: SiloConteo } | null>(null);
  const productos = useMemo(() => new Set(deProducto), [deProducto]);
  const editable = (s: SiloConteo) => operaPlanta && s.conteo?.estado !== 'aprobado';

  // La tabla llega después que la página: quien viene desde Inventario físico con un silo señalado cae en su fila.
  useEffect(() => { if (location.hash.startsWith('#silo-')) document.getElementById(location.hash.slice(1))?.scrollIntoView({ block: 'center' }); }, []);

  useEffect(() => {
    if (!estado?.ok) return;
    formulario.current?.reset();
    setEscrito({}); setPorAltura({}); setVuelta((v) => v + 1);
  }, [estado]);

  const fijarAltura = useCallback((id: string, k: number | null) => setPorAltura((a) => (a[id] === k ? a : { ...a, [id]: k })), []);
  const contadoAhora = (s: SiloConteo): number | null => {
    if (porAltura[s.id] != null) return porAltura[s.id]!;
    const t = escrito[s.id]?.trim();
    if (!t) return null;
    const v = leerKg(t);
    return v == null || Number.isNaN(v) ? null : v;
  };
  const filas = silos.map((s) => {
    const sistema = Number(s.conteo && s.conteo.estado !== 'recontar' ? s.conteo.kg_sistema : s.saldo_kg);
    const ahora = contadoAhora(s);
    return { s, sistema, ahora, semaforo: s.a_ciegas ? null : semaforoConteo(Number(s.saldo_kg), ahora, Number(s.tolerancia_pct ?? tolerancia)), estado: estadoSilo(s), grupo: grupoSilo(s, productos.has(s.id)) };
  });
  const r = resumenConteo(filas);
  // Los silos de harina tienen su propio margen (5 %); si hay más de uno, el resumen no repite un solo número.
  const margenes = [...new Set(silos.map((s) => Number(s.tolerancia_pct ?? tolerancia)))];
  const hayEditables = silos.some(editable);
  const harinaEditable = silos.filter((s) => s.es_harina && editable(s));
  const turnoPendiente = harinaEditable.find((s) => s.turno_pendiente)?.turno_pendiente;

  function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const datos = new FormData(e.currentTarget);
    startTransition(() => enviar(datos));
  }

  return (
    <>
      <form ref={formulario} onSubmit={alEnviar} noValidate className="cn-reja">
        <section className="cn-tarjeta cn-tabla-tarjeta" aria-label="Silos">
          <table className="cn-tabla">
            <colgroup><col className="cn-c-silo" /><col className="cn-c-num" /><col className="cn-c-contado" /><col className="cn-c-num" /><col className="cn-c-estado" /><col className="cn-c-menu" /></colgroup>
            <thead><tr><th>Silo</th><th className="num">Sistema</th><th className="num">Contado</th><th className="num">Diferencia</th><th>Estado</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
            {GRUPOS_SILO.map((g) => {
              const delGrupo = filas.filter((f) => f.grupo === g.id);
              if (!delGrupo.length) return null;
              const vacio = (f: (typeof filas)[number]) => !f.s.a_ciegas && Number(f.s.saldo_kg) === 0 && !f.s.conteo && f.ahora == null;
              const ocultos = abiertos[g.id] ? [] : delGrupo.filter(vacio);
              const visibles = delGrupo.filter((f) => !ocultos.includes(f));
              const contadosG = delGrupo.filter((f) => f.ahora != null || (f.estado !== 'sin_contar' && f.estado !== 'recontar')).length;
              return (
                <tbody key={g.id}>
                  <tr className="cn-grupo"><th colSpan={6} scope="colgroup">{g.texto}<span>{contadosG} de {delGrupo.length}</span></th></tr>
                  {visibles.map((f) => (
                    <FilaSilo key={`${f.s.id}-${vuelta}`} casos={casosPorContar(casos, f.s.id)} casoPedido={casoPedido} vinculado={casoVinculado(casos, f.s.conteo?.id)} f={f} est={estimados[f.s.id]} tolerancia={Number(f.s.tolerancia_pct ?? tolerancia)} editable={editable(f.s)}
                      escrito={escrito[f.s.id] ?? ''} onEscribir={(t) => setEscrito((x) => ({ ...x, [f.s.id]: t }))} onAltura={fijarAltura}
                      operaPlanta={operaPlanta} apruebaTurnos={apruebaTurnos} esAdmin={esAdmin} deProducto={productos.has(f.s.id)}
                      onCerrar={() => setModal({ tipo: 'cierre', silo: f.s })} onAnular={() => setModal({ tipo: 'anular', silo: f.s })} />
                  ))}
                  {ocultos.length > 0 && (
                    <tr className="cn-vacios"><td colSpan={6}>
                      <button type="button" className="cn-enlace" onClick={() => setAbiertos((a) => ({ ...a, [g.id]: true }))}>
                        {ocultos.length === 1 ? `1 silo vacío (${ocultos[0]!.s.codigo})` : `${ocultos.length} silos vacíos (${ocultos.map((x) => x.s.codigo).join(', ')})`} · Ver
                      </button>
                    </td></tr>
                  )}
                </tbody>
              );
            })}
          </table>
          {silos.length === 0 && <p className="cn-ayuda cn-relleno">No hay silos activos. Créelos en Catálogos › Planta.</p>}
        </section>

        <aside className="cn-lateral">
          <section className="cn-tarjeta" aria-labelledby="cn-res">
            <h2 id="cn-res" className="cn-sobretitulo">Resultado del conteo</h2>
            <ul className="cn-resultado">
              <li><span className="cn-punto verde" />{margenes.length > 1 ? 'Dentro del margen de cada silo' : `Dentro de ±${tolerancia.toLocaleString('es-BO')} %`}<strong>{r.dentro}</strong></li>
              <li><span className="cn-punto rojo" />Fuera: el ajuste se aprueba con motivo<strong>{r.fuera}</strong></li>
              <li><span className="cn-punto gris" />Sin contar<strong>{r.sinContar}</strong></li>
            </ul>
          </section>
          <section id="cn-firma" className="cn-tarjeta cn-firmar" aria-labelledby="cn-firma-t">
            <h2 id="cn-firma-t" className="cn-sobretitulo">Firmar el conteo</h2>
            {hayEditables ? (<>
              <CamposFirma jefes={jefes} />
              {harinaEditable.length > 0 && <label className="cn-nota">Hora en que se midió la harina <small>(vacío: ahora)</small><input type="datetime-local" name="medido_en" /></label>}
              {turnoPendiente && <p className="cn-ayuda oro">Harina: {turnoPendiente.texto}. La diferencia se vuelve a calcular al cargarlo.</p>}
              <label className="cn-nota">Nota <small>(opcional)</small><input name="nota" maxLength={300} placeholder="Ej. medido con sonda" /></label>
              {estado && <div role="status" className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
              <button className="boton cn-boton" disabled={pendiente}>{pendiente ? 'Registrando…' : 'Registrar conteo'}</button>
              <p className="cn-ayuda">Puede guardar unos silos ahora y otros después.</p>
            </>) : <p className="cn-ayuda">{operaPlanta ? 'Todos los silos de la semana tienen el ajuste aprobado.' : 'Solo la planta, producción o el administrador registran el conteo.'}</p>}
          </section>
          {silos.some((s) => s.a_ciegas) && <p className="cn-consejo">La harina se cuenta a ciegas: escriba lo medido. El saldo y la diferencia aparecen al registrar.</p>}
          <p className="cn-consejo">¿Un silo quedó vacío? Cuente 0 y use el menú ⋮ de su fila para cerrar el lote.</p>
        </aside>

        {hayEditables && (
          <div className="cn-barra-movil">
            <span>{r.sinContar ? `Faltan ${r.sinContar} ${r.sinContar === 1 ? 'silo' : 'silos'}` : 'Todos contados'}{r.fuera ? ` · ${r.fuera} fuera de tolerancia` : ''}</span>
            <button type="button" className="boton cn-boton" onClick={() => {
              document.getElementById('cn-firma')?.scrollIntoView({ behavior: 'smooth', block: 'center' });
              (document.querySelector('#cn-firma select[name="jefe_id"]') as HTMLSelectElement | null)?.focus({ preventScroll: true });
            }}>Firmar el conteo</button>
          </div>
        )}
      </form>

      {modal && (
        <div className="cn-modal-fondo" role="presentation" onClick={(e) => { if (e.target === e.currentTarget) setModal(null); }}>
          <div className="cn-modal" role="dialog" aria-modal="true" aria-labelledby="cn-modal-t">
            {modal.tipo === 'cierre' ? (<>
              <h2 id="cn-modal-t">Cerrar lote de {modal.silo.codigo}</h2>
              <p>El silo se contó en 0 kg. El sistema tiene <strong>{kg(Number(modal.silo.saldo_kg))}</strong> en sus lotes: al confirmar quedan en 0 con un ajuste por esa diferencia (sale en el balance de la semana).</p>
              {modal.silo.desde_cierre && <ResumenCierreLote siloId={modal.silo.id}
                silos={[{ id: modal.silo.id, codigo: modal.silo.codigo, resumen: modal.silo.desde_cierre, estimado: estimados[modal.silo.id]?.ahora ?? null }]} />}
              <FormularioAccion accion={registrarCierreLote} boton={`Confirmar cierre · ${kg(Number(modal.silo.saldo_kg))}`}>
                <input type="hidden" name="silo" value={modal.silo.id} />
                <label>Motivo o nota<input name="motivo" required minLength={3} maxLength={300} placeholder="Ej. silo vaciado para limpieza" autoFocus /></label>
              </FormularioAccion>
            </>) : (<>
              <h2 id="cn-modal-t">Anular el cierre de lote de {modal.silo.codigo}</h2>
              <p>Cierre del {fechaCorta(modal.silo.ultimo_cierre!.hasta)} ({kgConSigno(modal.silo.ultimo_cierre!.diferencia_kg)}). Los lotes recuperan su saldo.</p>
              <FormularioAccion accion={anularCierreLote.bind(null, modal.silo.ultimo_cierre!.id)} boton="Anular cierre de lote" claseBoton="boton secundario">
                <label>Motivo<input name="motivo_anular" required minLength={3} maxLength={300} placeholder="Ej. el silo no estaba vacío" autoFocus /></label>
              </FormularioAccion>
            </>)}
            <button type="button" className="boton-cancelar cn-cerrar" onClick={() => setModal(null)}>Cerrar</button>
          </div>
        </div>
      )}
    </>
  );
}

function FilaSilo({ casos, casoPedido, vinculado, f, est, tolerancia, editable, escrito, onEscribir, onAltura, operaPlanta, apruebaTurnos, esAdmin, deProducto, onCerrar, onAnular }: {
  casos: CasoInventario[]; casoPedido: string | null; vinculado: CasoInventario | null;
  f: { s: SiloConteo; sistema: number; ahora: number | null; semaforo: 'dentro' | 'fuera' | null; estado: ReturnType<typeof estadoSilo> };
  est?: EstimadoSilo; tolerancia: number; editable: boolean; escrito: string; onEscribir: (t: string) => void;
  onAltura: (id: string, kg: number | null) => void; operaPlanta: boolean; apruebaTurnos: boolean; esAdmin: boolean; deProducto: boolean;
  onCerrar: () => void; onAnular: () => void;
}) {
  const { s, ahora, semaforo } = f;
  const co = s.conteo;
  const guardado = co && co.estado !== 'recontar' ? co : null;
  const ciego = !!s.a_ciegas;
  const difPct = ciego ? null : ahora != null ? diferenciaPct(Number(s.saldo_kg), ahora) : guardado?.diferencia_pct ?? null;
  const difKg = ciego ? null : ahora != null ? ahora - Number(s.saldo_kg) : guardado ? Number(guardado.diferencia_kg) : null;
  const tono = semaforo ?? (f.estado === 'por_aprobar' ? 'fuera' : f.estado === 'ok' || f.estado === 'aprobado' ? 'dentro' : null);
  const alAltura = useCallback((k: number | null) => onAltura(s.id, k), [onAltura, s.id]);
  const cerrable = apruebaTurnos && puedeCerrarLote(s);
  const menu = (deProducto && operaPlanta) || (apruebaTurnos && s.desde_cierre) || (esAdmin && s.ultimo_cierre);
  const e = est?.ahora;
  const detalle = [s.nombre, s.producto].filter(Boolean).join(' · ') || s.tipo;
  return (
    <tr id={`silo-${s.id}`} className={`cn-fila${tono === 'fuera' ? ' cn-fuera' : ''}`}>
      <td className="cn-silo">
        <strong className="cn-codigo">{s.codigo}</strong>
        <small>{detalle}{s.lotes.length ? ` · ${s.lotes.length} ${s.lotes.length === 1 ? 'lote' : 'lotes'}` : ''}</small>
        {e && <small className="cn-harina">Estimado {kg(Number(e.estimado_kg))} · Envasado {kg(Number(e.real_kg))}
          {est?.cierre ? ` · Último cierre ${kg(Number(est.cierre.estimado_kg))} → ${kg(Number(est.cierre.real_kg))}` : ''}</small>}
        {!e && s.ultimo_cierre && <small>Último cierre de lote {fechaCorta(s.ultimo_cierre.hasta)} · {kgConSigno(s.ultimo_cierre.diferencia_kg)}</small>}
        {vinculado && <small>El conteo guardado atiende la diferencia de {vinculado.jornada}</small>}
        {casos.length > 0 && (editable
          ? <label className="cn-caso">Este conteo es para
            <select name={`caso_${s.id}`} defaultValue={casos.some((x) => x.fila_id === casoPedido) ? casoPedido! : ''}>
              <option value="">Conteo semanal del silo</option>
              {casos.map((x) => <option key={x.fila_id} value={x.fila_id}>{x.jornada} · diferencia de inventario</option>)}
            </select></label>
          : operaPlanta && <small>Diferencia de {casos.map((x) => x.jornada).join(', ')} sin resolver: el conteo de esta semana ya se aprobó. Cuéntela la próxima semana.</small>)}
      </td>
      <td className="num" data-etiqueta="Sistema">{ciego ? <small>Se muestra después de contar</small> : kg(f.sistema)}{!ciego && co && Number(co.kg_sistema) !== Number(s.saldo_kg) ? <small>Hoy {kg(Number(s.saldo_kg))}</small> : null}</td>
      <td className="num cn-contado" data-etiqueta="Contado">
        {editable ? (<>
          <input type="hidden" name="silo" value={s.id} />
          {s.tabla?.length ? <MedidaAltura siloId={s.id} codigo={s.codigo} tabla={s.tabla} sistemaKg={ciego ? null : Number(s.saldo_kg)} onKg={alAltura}
            alturaAntes={guardado ? guardado.altura_m : null} anotarAntes={co?.altura_m != null ? !!co.solo_anotar : true} /> : null}
          <label><span className="solo-lector">Kg contados de {s.codigo}</span>
            <input name={`kg_${s.id}`} inputMode="decimal" autoComplete="off" className="cn-kg" value={escrito} onChange={(x) => onEscribir(x.target.value)}
              placeholder={guardado ? Math.round(Number(guardado.kg_contado)).toLocaleString('es-BO') : s.tabla?.length ? 'o kg' : 'kg'} />
          </label>
          {guardado && <small>Guardado {kg(Number(guardado.kg_contado))}{guardado.altura_m != null ? ` · ${alturaTexto(guardado.altura_m)}` : ''}</small>}
        </>) : guardado ? <>{kg(Number(guardado.kg_contado))}{guardado.altura_m != null ? <small>{alturaTexto(guardado.altura_m)}</small> : null}</> : '—'}
      </td>
      <td className={`num cn-dif${tono ? ` cn-${tono}` : ''}`} data-etiqueta="Diferencia">
        {difKg != null ? <>{pctConSigno(difPct)}<small>{kgConSigno(difKg)}</small></> : '—'}
      </td>
      <td data-etiqueta="Estado">
        {semaforo ? <span className={`cn-etiqueta ${semaforo === 'dentro' ? 'verde' : 'rojo'}`}>{semaforo === 'dentro' ? `Dentro de ±${tolerancia.toLocaleString('es-BO')} %` : 'Fuera: por aprobar'}</span>
          : <span className={`cn-etiqueta ${ESTADO_CONTEO[f.estado].clase}`}>{ESTADO_CONTEO[f.estado].texto}</span>}
        {!semaforo && !co && s.vaciado_en ? <small>Se vació el {fechaCorta(s.vaciado_en)} y volvió a llenarse: mídalo otra vez</small> : null}
        {!semaforo && co?.recontar_nota && co.estado === 'recontar' ? <small>{co.recontar_nota}</small> : null}
        {!semaforo && co?.estado === 'aprobado' && co.motivo ? <small>{co.motivo}</small> : null}
        {!semaforo && co && co.estado !== 'aprobado' && co.jefe ? <small>Firmó {co.jefe}</small> : null}
      </td>
      <td className="cn-menu-celda">
        {menu ? (
          <details className="cn-menu">
            <summary aria-label={`Acciones de ${s.codigo}`}>⋮</summary>
            <div className="cn-menu-lista">
              {deProducto && operaPlanta && <Link href={`/produccion/envasado?silo=${s.id}`}>Envasar desde {s.codigo}</Link>}
              {apruebaTurnos && s.desde_cierre && (cerrable
                ? <button type="button" onClick={(x) => { x.currentTarget.closest('details')?.removeAttribute('open'); onCerrar(); }}>Cerrar lote ({kg(Number(s.saldo_kg))} en sistema)</button>
                : <span className="cn-menu-apagado">Cerrar lote: primero cuente 0 kg y firme</span>)}
              {esAdmin && s.ultimo_cierre && <button type="button" onClick={(x) => { x.currentTarget.closest('details')?.removeAttribute('open'); onAnular(); }}>Anular el último cierre</button>}
            </div>
          </details>
        ) : null}
      </td>
    </tr>
  );
}
