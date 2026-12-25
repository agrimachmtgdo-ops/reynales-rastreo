'use client';
import { useEffect, useMemo, useRef, useState, useTransition, type FormEvent, type ReactNode } from 'react';
import type { ResultadoFormulario } from '@/componentes/errorCampo';
import { guardarAvanceCierre, previsualizarCierreDia, registrarCierreDeclarado } from '@/app/planta/acciones';
import { CLASES_SALIDA } from '@/lib/balanceMasa';
import { TEXTO_ESTADO, balanceCaptura, estadoEscrito, pesoCierre, problemaCaptura, type ConceptoCierre, type Escrito, type FilaCaptura, type GrupoBalance, type ResumenCierre, type TramoSinTurno } from '@/lib/cierreCaptura';
import type { UnidadBorrador } from '@/lib/borradorMermas';
import BalanceDia from './BalanceDia';
import MovimientosCierre from './MovimientosCierre';
import RepartoVivo from './RepartoVivo';

export interface AvanceCierre { captura: FilaCaptura[]; novedades: string | null; guardado_en: string; guardado_por: string | null; hora: string }
interface Props {
  lineaId: string; fecha: string; fechaTexto: string; uid: string;
  conceptos: ConceptoCierre[]; etapas: { id: string; nombre: string }[]; unidades: Record<string, UnidadBorrador>;
  envasadoKg: number; planPct: number | null; medir: boolean; conPesaje: boolean;
  turnos: { turno_id: string; nombre: string; envasado_kg: number; guardado_en: string | null; cantidades: Record<string, number> }[];
  sinTurno: TramoSinTurno[]; personal: { id: string; nombre: string; puesto: string | null }[]; jefes: { id: string; nombre: string }[];
  silos: { id: string; texto: string }[]; siloPorDefecto: string; avance: AvanceCierre | null;
  antes: ReactNode; despues: ReactNode; control: ReactNode;
}
const ID = 'cierre-dia';
const kg = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const ERROR_ENVIO: ResultadoFormulario = { ok: false, mensaje: 'No se pudo completar por un error de conexión. Sus datos siguen en el formulario; intente de nuevo.' };

const destino = (c: ConceptoCierre) => (c.clase === 'reproceso' ? 'Vuelve a la línea · no suma' : c.silo ? `Ingresa a ${c.silo}` : 'Sin ingreso a inventario');
const subtotal = (g: GrupoBalance) => (g.faltan === 0 ? kg(g.kg) : g.kg > 0 ? `${kg(g.kg)} · faltan ${g.faltan}` : `${g.faltan} ${g.faltan === 1 ? 'pendiente' : 'pendientes'}`);

/**
 * Cierre del día de Yacuiba: cada concepto queda pendiente, en cero confirmado, con cantidad o sin respaldo. El avance se
 * guarda sin mover inventario; para registrar, primero se ven los movimientos y luego se confirman.
 */
export default function FormularioCierre(p: Props) {
  const { conceptos, etapas, medir, envasadoKg } = p;
  const form = useRef<HTMLFormElement>(null);
  const [uid] = useState(p.uid);
  const [escrito, setEscrito] = useState<Record<string, Escrito>>(() => Object.fromEntries(conceptos.map((c) => {
    const a = p.avance?.captura.find((x) => x.motivo_id === c.id);
    const punto = a?.etapa_id ?? c.etapa_id ?? '';
    return [c.id, { texto: a?.kg == null ? '' : a.kg.toLocaleString('es-BO', { maximumFractionDigits: 1 }), sinRespaldo: a?.estado === 'sin_respaldo', nota: a?.nota ?? '', etapa_id: etapas.some((e) => e.id === punto) ? punto : '' }];
  })));
  const [medidoTexto, setMedidoTexto] = useState('');
  const [intento, setIntento] = useState(false);
  const [estado, setEstado] = useState<ResultadoFormulario | null>(null);
  const [errores, setErrores] = useState<Record<string, string>>({});
  const [resumen, setResumen] = useState<ResumenCierre | null>(null);
  const [visto, setVisto] = useState(p.avance?.guardado_en ?? null);
  const [ocupado, empezar] = useTransition();

  const cambiar = (id: string, x: Partial<Escrito>) => setEscrito((s) => ({ ...s, [id]: { ...s[id]!, ...x } }));
  const filas = useMemo(() => new Map(conceptos.map((c) => [c.id, estadoEscrito(escrito[c.id]!)])), [conceptos, escrito]);
  const medidoKg = medir ? pesoCierre(medidoTexto) : null;
  const b = balanceCaptura(conceptos, filas, envasadoKg, medidoKg != null && medidoKg > 0 ? medidoKg : null, medir);
  // El reparto entre turnos lee el formulario: se le avisa cuando «Sin respaldo» quita o devuelve una cantidad.
  const sinRespaldo = conceptos.filter((c) => escrito[c.id]!.sinRespaldo).map((c) => c.id).join();
  useEffect(() => { form.current?.dispatchEvent(new Event('input')); }, [sinRespaldo]);

  const enfocar = (nombre: string) => { const c = form.current?.elements.namedItem(nombre); if (c instanceof HTMLElement) c.focus(); };
  /** Mensaje arriba y, si se sabe cuál es, junto al campo. Nada de lo escrito se borra. */
  const avisar = (r: ResultadoFormulario) => {
    setEstado(r);
    setErrores(!r.ok && r.campo ? { [r.campo]: r.errorCampo ?? r.mensaje } : {});
    if (r.campo) enfocar(r.campo); else form.current?.scrollIntoView?.({ block: 'start' });
  };
  const falla = (completa: boolean): boolean => {
    const x = problemaCaptura(conceptos, (id) => escrito[id]!, completa);
    if (!x) return false;
    setIntento(true);
    setErrores({});
    setEstado({ ok: false, mensaje: x.mensaje });
    enfocar(x.campo);
    return true;
  };
  const enviar = (accion: (d: FormData) => Promise<void>) => {
    const datos = new FormData(form.current!);
    setEstado(null);
    setErrores({});
    empezar(async () => { try { await accion(datos); } catch { setResumen(null); avisar(ERROR_ENVIO); } });
  };

  function revisar(e: FormEvent) {
    e.preventDefault();
    if (falla(true)) return;
    const vacios = Array.from(form.current!.querySelectorAll<HTMLInputElement | HTMLSelectElement>('input[required], select[required]')).filter((c) => c.value.trim() === '').map((c) => c.name);
    const sinPrueba = b.grupos.merma_real.kg > 0 && String(new FormData(form.current!).get('novedades') ?? '').trim().length < 10;
    if (vacios.length || sinPrueba) {
      setErrores({ ...Object.fromEntries(vacios.map((c) => [c, 'Dato obligatorio.'])), ...(sinPrueba ? { novedades: 'Escriba cómo se comprobó la merma real (pesaje, humedad, acta).' } : {}) });
      setEstado({ ok: false, mensaje: 'Complete los datos marcados.' });
      enfocar(vacios[0] ?? 'novedades');
      return;
    }
    enviar(async (d) => {
      const r = await previsualizarCierreDia(p.lineaId, p.fecha, d);
      if (r.ok && r.resumen) setResumen(r.resumen); else avisar(r);
    });
  }
  const guardar = () => {
    if (falla(false)) return;
    enviar(async (d) => {
      const r = await guardarAvanceCierre(p.lineaId, p.fecha, visto, d);
      if (r.ok && r.guardado_en) setVisto(r.guardado_en);
      avisar(r);
    });
  };
  const confirmar = () => {
    const huella = resumen!.huella;
    enviar(async (d) => {
      const r = await registrarCierreDeclarado(p.lineaId, p.fecha, huella, d);
      setResumen(null);
      avisar(r);
    });
  };
  const inv = (campo: string) => (errores[campo] ? { 'aria-invalid': true as const, 'aria-describedby': `error-${campo}` } : {});
  const falta = (campo: string) => errores[campo] && <span id={`error-${campo}`} className="error-campo">{errores[campo]}</span>;

  let n = 1;
  const clases = CLASES_SALIDA.filter((g) => conceptos.some((c) => c.clase === g.id));
  return (
    <div className="cd-columnas cd-captura">
      <div className="cd-principal">
        <div className="cd-tira" aria-hidden="true">
          <span>Envasado <strong>{kg(envasadoKg)}</strong></span>
          <span>Confirmados <strong>{b.confirmados} de {b.total}</strong></span>
          <span>Consumo <strong>{b.completo ? kg(b.medido ?? b.calculado) : 'Pendiente'}</strong></span>
        </div>
        {p.antes}
        <form ref={form} id={ID} className="cd-form" onSubmit={revisar} noValidate
          onChange={(ev) => { const c = (ev.target as unknown as { name?: string }).name; if (c && errores[c]) setErrores(({ [c]: _, ...resto }) => resto); }}>
          <input type="hidden" name="uid" value={uid} />
          {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
          {p.avance && !estado && <p className="mensaje-aviso">Avance guardado{p.avance.guardado_por ? ` por ${p.avance.guardado_por}` : ''} el {p.avance.hora}. El día sigue sin cerrar y el inventario no cambió.</p>}
          <p className="cd-guia">Escriba los kg pesados de cada concepto. Escriba <strong>0</strong> solo si comprobó que no hubo; vacío queda pendiente.</p>
          {clases.map((g) => (
            <section key={g.id} className="cd-tarjeta">
              <h2>{++n}. {g.titulo} <small>· {g.destino}</small><span className="cd-subtotal">{subtotal(b.grupos[g.id])}</span></h2>
              <div className="cd-conceptos">
                {conceptos.filter((c) => c.clase === g.id).map((c) => {
                  const e = escrito[c.id]!;
                  const x = filas.get(c.id)!;
                  const error = x.error && (intento || !e.sinRespaldo) ? x.error : intento && x.estado === 'pendiente' ? 'Escriba los kg, o 0 si comprobó que no hubo.' : errores[`merma_${c.id}`] ?? errores[`nota_${c.id}`] ?? null;
                  const idError = error ? `error-${c.id}` : undefined;
                  return (
                    <div key={c.id} className="cd-concepto" data-estado={x.error ? 'error' : x.estado}>
                      <label className="cd-nombre" htmlFor={`merma-${c.id}`}>{c.nombre}<small>{destino(c)}</small></label>
                      <span className="cd-kg">
                        <input id={`merma-${c.id}`} name={`merma_${c.id}`} inputMode="decimal" autoComplete="off" placeholder={e.sinRespaldo ? '—' : 'Pendiente'}
                          value={e.sinRespaldo ? '' : e.texto} disabled={e.sinRespaldo} onChange={(ev) => cambiar(c.id, { texto: ev.target.value })}
                          aria-invalid={error && !e.sinRespaldo ? true : undefined} aria-describedby={idError} aria-label={`${c.nombre}, kg`} /><small>kg</small>
                      </span>
                      {etapas.length > 0 && (
                        <select name={`etapa_${c.id}`} value={e.etapa_id} onChange={(ev) => cambiar(c.id, { etapa_id: ev.target.value })} aria-label={`Punto de proceso de ${c.nombre}`}>
                          <option value="">Punto sin indicar</option>
                          {etapas.map((t) => <option key={t.id} value={t.id}>{t.nombre}{t.id === c.etapa_id ? ' (configurado)' : ''}</option>)}
                        </select>
                      )}
                      <span className={`rp-pildora ${x.estado === 'pendiente' ? 'oro' : x.estado === 'sin_respaldo' ? 'rojo' : ''}`}>{TEXTO_ESTADO[x.estado]}</span>
                      <label className="cd-sin"><input type="checkbox" name={`sin_${c.id}`} checked={e.sinRespaldo} onChange={(ev) => cambiar(c.id, { sinRespaldo: ev.target.checked })} />Sin respaldo</label>
                      {e.sinRespaldo && (
                        <input className="cd-nota-sin" name={`nota_${c.id}`} value={e.nota} maxLength={200} autoComplete="off" onChange={(ev) => cambiar(c.id, { nota: ev.target.value })}
                          placeholder="Qué falta y quién lo investiga" aria-label={`Qué falta para respaldar ${c.nombre}`} aria-invalid={error ? true : undefined} aria-describedby={idError} />
                      )}
                      {error && <span id={idError} className="error-campo">{error}</span>}
                    </div>
                  );
                })}
              </div>
            </section>
          ))}
          {medir && (
            <section className="cd-tarjeta">
              <h2>{++n}. Soya medida <small>· obligatoria</small></h2>
              <div className="cd-tres">
                <label>Kg que salieron del silo
                  <span className="cd-kg"><input name="consumo_kg" inputMode="decimal" autoComplete="off" required value={medidoTexto} onChange={(e) => setMedidoTexto(e.target.value)} {...inv('consumo_kg')} /><small>kg</small></span>{falta('consumo_kg')}
                </label>
                <label>Cómo se midió
                  <select name="consumo_fuente" defaultValue="tolva">
                    <option value="tolva">Báscula de tolva</option>
                    <option value="nivel_silo">Nivel del silo (altura)</option>
                    <option value="bascula">Báscula</option>
                    <option value="otro">Otra forma (escríbala)</option>
                  </select>
                </label>
                <label>Nota de la medición (opcional)<input name="consumo_nota" maxLength={300} autoComplete="off" /></label>
              </div>
              <small className="ayuda">Lo medido es lo que se descuenta del silo. La diferencia con lo calculado queda pendiente de investigación.</small>
            </section>
          )}
          {p.conPesaje && (
            <RepartoVivo formId={ID} motivos={Object.fromEntries(conceptos.map((c) => [c.id, { nombre: c.nombre, unidad: p.unidades[c.id] ?? 'bolsa', reproceso: c.clase === 'reproceso' }]))} turnos={p.turnos} />
          )}
          <section className="cd-tarjeta">
            <h2>{++n}. Respaldo y firma del jefe de día</h2>
            <div className="cd-tres">
              {p.conPesaje && <label>Quién pesó
                <select name="pesado_por" required defaultValue="" {...inv('pesado_por')}>
                  <option value="">Elija…</option>
                  {p.personal.map((x) => <option key={x.id} value={x.id}>{x.nombre}{x.puesto ? ` · ${x.puesto}` : ''}</option>)}
                </select>{falta('pesado_por')}
              </label>}
              {p.conPesaje && <label>Hora del pesaje<input type="datetime-local" name="pesado_en" required min={`${p.fecha}T00:00`} {...inv('pesado_en')} />{falta('pesado_en')}</label>}
              <label>Silo del que salió la soya
                <select name="silo_id" defaultValue={p.siloPorDefecto} required {...inv('silo_id')}>
                  <option value="">Elija…</option>
                  {p.silos.map((s) => <option key={s.id} value={s.id}>{s.texto}</option>)}
                </select>{falta('silo_id')}
              </label>
              <label className="cd-ancho">Novedades <small>{b.grupos.merma_real.kg > 0 ? 'Obligatorio: cómo se comprobó la merma real' : 'Opcional, salvo que haya merma real'}</small>
                <textarea name="novedades" rows={2} maxLength={500} defaultValue={p.avance?.novedades ?? ''} placeholder="Por ejemplo: polvo pesado en balanza de piso." {...inv('novedades')} />{falta('novedades')}
              </label>
              <label>Jefe de día<select name="jefe_id" required defaultValue="" {...inv('jefe_id')}><option value="">Elija…</option>{p.jefes.map((j) => <option key={j.id} value={j.id}>{j.nombre}</option>)}</select>{falta('jefe_id')}</label>
              <label>PIN<input name="pin" type="password" inputMode="numeric" autoComplete="off" pattern="[0-9]{4,8}" required {...inv('pin')} />{falta('pin')}</label>
            </div>
            {p.conPesaje && <small className="ayuda">Si la misma persona pesó y registra, el día lo aprueba gerencia o el administrador.</small>}
          </section>
          <div className="cd-acciones">
            <button type="button" className="boton secundario" onClick={guardar} disabled={ocupado}>Guardar avance</button>
            <button className="boton" disabled={ocupado}>{ocupado && !resumen ? 'Revisando…' : 'Revisar movimientos'}</button>
          </div>
        </form>
        {p.despues}
      </div>
      <aside className="cd-lateral">
        <BalanceDia b={b} envasadoKg={envasadoKg} medir={medir} planPct={p.planPct} />
        {p.control}
      </aside>
      <MovimientosCierre r={resumen} fecha={p.fechaTexto} envasadoKg={envasadoKg} conceptos={conceptos} sinTurno={p.sinTurno} ocupado={ocupado} volver={() => setResumen(null)} confirmar={confirmar} />
    </div>
  );
}
