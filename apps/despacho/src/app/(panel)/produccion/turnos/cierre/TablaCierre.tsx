'use client';
import { Fragment, useEffect, useRef, useState, useTransition, type FormEvent } from 'react';
import type { ResultadoFormulario } from '@/componentes/errorCampo';
import { declararConcepto, eliminarPesaje, guardarPesaje } from '@/app/planta/acciones';
import { CLASES_SALIDA, type ClaseSalida } from '@/lib/balanceMasa';
import { TEXTO_ESTADO, kgTexto as kg, netoPesaje, porcentajeDe, type BalanceCaptura, type CambioPesaje, type FilaCierre, type Pesaje } from '@/lib/cierreCaptura';

interface Edicion { lineaId: string; fecha: string; etapas: { id: string; nombre: string }[]; personal: { id: string; nombre: string; puesto: string | null }[] }
interface Props { titulo: string; filas: FilaCierre[]; b: BalanceCaptura; hoy: string; edita?: Edicion; falta?: string | null }

const pc = (n: number | null) => (n == null ? '—' : `${n.toLocaleString('es-BO')} %`);
const CLASE_ESTADO = { pendiente: 'oro', cero: 'gris', cantidad: '', sin_respaldo: 'rojo' } as const;
const USO: Record<ClaseSalida, string> = { subproducto_extrusion: 'extrusión', descarte_comercializable: 'venta', por_clasificar: 'lote aparte', merma_real: '', reproceso: '' };
const destino = (c: ClaseSalida, silo: string | null, aparte: boolean) => (c === 'reproceso' ? 'Vuelve a la línea' : silo ? `${silo}${USO[c] ? ` · ${USO[c]}` : ''}${aparte ? ' · lote aparte' : ''}` : 'Sin ingreso');
const partes = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString();
const horaTexto = (iso: string) => { const t = partes(iso); return `${t.slice(8, 10)}/${t.slice(5, 7)} ${t.slice(11, 16)}`; };
const ERROR_ENVIO: ResultadoFormulario = { ok: false, mensaje: 'No se guardó por un error de conexión. Lo escrito sigue aquí; intente de nuevo.' };

const valor = (v: CambioPesaje['antes']) => (!v ? '' : v.neto != null ? `${kg(Number(v.neto))}${v.recipiente ? ` · ${v.recipiente}` : ''}` : v.estado === 'cero' ? 'cero' : v.estado === 'sin_respaldo' ? `sin respaldo${v.nota ? ` (${v.nota})` : ''}` : '');
const ACCION: Record<string, string> = { pesaje_agregado: 'Agregó', pesaje_corregido: 'Corrigió', pesaje_eliminado: 'Eliminó', declarado: 'Declaró', declaracion_retirada: 'Retiró' };
const cambio = (h: CambioPesaje) => {
  const [a, d] = [valor(h.antes), valor(h.despues)];
  if (h.accion.startsWith('decl') && !!h.antes?.lote_aparte !== !!h.despues?.lote_aparte && (h.antes?.estado ?? null) === (h.despues?.estado ?? null)) {
    return h.despues?.lote_aparte ? 'Marcó lote aparte' : 'Quitó la marca de lote aparte';
  }
  return `${ACCION[h.accion] ?? h.accion} ${h.accion === 'pesaje_corregido' ? (a === d ? `la hora o quién pesó de ${d}` : `${a} por ${d}`) : (h.accion === 'declaracion_retirada' ? a : d || a) || 'el punto de proceso'}`;
};

/**
 * Subproductos, descartes y mermas del día: un renglón por concepto con sus pesajes, subtotal por destino y el detalle
 * desplegable. Cada pesaje se guarda al momento; sin `edita` solo se consulta (gerencia o un día ya registrado).
 */
export default function TablaCierre({ titulo, filas, b, hoy, edita, falta }: Props) {
  const [abiertos, setAbiertos] = useState<Record<string, boolean>>({});
  const [forma, setForma] = useState<{ motivo: string; pesaje: Pesaje | null } | null>(null);
  const [aviso, setAviso] = useState<{ motivo: string; ok: boolean; texto: string } | null>(null);
  const [ultimo, setUltimo] = useState({ pesado_en: '', pesado_por: '' });
  const [ocupado, empezar] = useTransition();
  const abrir = (id: string, si = true) => setAbiertos((s) => ({ ...s, [id]: si }));

  const hacer = (motivo: string, accion: () => Promise<ResultadoFormulario>, listo?: () => void) => {
    setAviso(null);
    empezar(async () => {
      let r: ResultadoFormulario;
      try { r = await accion(); } catch { r = ERROR_ENVIO; }
      setAviso({ motivo, ok: r.ok, texto: r.mensaje });
      if (r.ok) listo?.(); else abrir(motivo);
    });
  };
  const declarar = (x: FilaCierre, estado: 'cero' | 'sin_respaldo' | null, nota: string | null = null, etapa = x.etapa, aparte = x.aparte) =>
    hacer(x.id, () => declararConcepto(edita!.lineaId, edita!.fecha, x.id, { estado, nota, etapa_id: etapa || null, aparte }));

  const clases = CLASES_SALIDA.filter((g) => filas.some((c) => c.clase === g.id));
  return (
    <section className="cd-tarjeta cd-registro">
      <h2>{titulo}<span className="cd-subtotal">{b.confirmados} de {b.total} confirmados</span></h2>
      {edita && <p className="cd-guia">Pese cada subproducto por separado, antes de mezclarlo. Cada pesaje se guarda al momento, sin mover inventario: puede salir y continuar después. Lo que no tiene pesajes queda pendiente: si comprobó que no hubo, confírmelo con «En cero».</p>}
      {falta && <p role="alert" className="mensaje-error">{falta}</p>}
      <table className="cd-tabla cd-pesajes">
        <thead><tr><th>Concepto</th><th>Pesajes</th><th className="num">Peso neto</th><th className="num">%</th><th>Destino</th>{edita && <th>Acción</th>}</tr></thead>
        {clases.map((g) => {
          const lista = filas.filter((x) => x.clase === g.id);
          const total = b.grupos[g.id];
          const silos = [...new Set(lista.map((x) => x.silo).filter(Boolean))];
          return (
            <tbody key={g.id}>
              <tr className="cd-grupo">
                <th scope="rowgroup" colSpan={2}>{g.titulo}{silos.length > 0 && <small>Subtotal {silos.join(' y ')}</small>}</th>
                <td className="num cd-peso">{total.faltan < total.total || total.kg > 0 ? kg(total.kg) : 'Pendiente'}</td>
                <td className="num cd-pct">{g.id === 'reproceso' ? '—' : pc(total.faltan < total.total || total.kg > 0 ? porcentajeDe(b, total.kg) : null)}</td>
                <td className="cd-destino" colSpan={edita ? 2 : 1}>{total.faltan > 0 ? `${total.faltan} por confirmar` : g.id === 'merma_real' ? 'Sin ingreso a inventario' : g.id === 'reproceso' ? 'No suma al consumo' : ''}</td>
              </tr>
              {lista.map((x) => {
                const abierto = !!abiertos[x.id] || forma?.motivo === x.id;
                const n = x.pesajes.length;
                const conDetalle = !!edita || n > 0 || !!x.nota || x.historial.length > 0;
                return (
                  <Fragment key={x.id}>
                    <tr id={`concepto-${x.id}`} className="cd-concepto" data-estado={x.estado} data-falta={(falta && (x.estado === 'pendiente' || x.estado === 'sin_respaldo')) || undefined}>
                      <th scope="row" className="cd-nombre">{x.nombre}<span className={`rp-pildora ${CLASE_ESTADO[x.estado]}`}>{TEXTO_ESTADO[x.estado]}</span></th>
                      <td className="cd-cuantos">
                        {conDetalle ? (
                          <button type="button" className="cd-ver" aria-expanded={abierto} aria-controls={`detalle-${x.id}`} aria-label={`Detalle de ${x.nombre}: ${n} ${n === 1 ? 'pesaje' : 'pesajes'}`}
                            onClick={() => { if (abierto && forma?.motivo === x.id) setForma(null); abrir(x.id, !abierto); }}>{n} {n === 1 ? 'pesaje' : 'pesajes'}</button>
                        ) : `${n} pesajes`}
                      </td>
                      <td className="num cd-peso">{x.kg == null ? 'Pendiente' : kg(x.kg)}</td>
                      <td className="num cd-pct">{x.clase === 'reproceso' ? '—' : pc(porcentajeDe(b, x.kg))}</td>
                      <td className="cd-destino">{destino(x.clase, x.silo, x.aparte)}</td>
                      {edita && (
                        <td className="cd-accion">
                          <button type="button" id={`agregar-${x.id}`} className="boton secundario boton-chico" disabled={ocupado} aria-label={`Agregar pesaje de ${x.nombre}`}
                            onClick={() => { setAviso(null); setForma({ motivo: x.id, pesaje: null }); abrir(x.id); }}>+ Pesaje</button>
                          {x.estado === 'cero' ? <button type="button" className="boton secundario boton-chico" disabled={ocupado} aria-label={`Quitar el cero de ${x.nombre}`} onClick={() => declarar(x, null)}>Quitar cero</button>
                            : n === 0 && x.estado === 'pendiente' && <button type="button" className="boton secundario boton-chico" disabled={ocupado} aria-label={`Confirmar cero en ${x.nombre}`} onClick={() => declarar(x, 'cero')}>En cero</button>}
                        </td>
                      )}
                    </tr>
                    {abierto && (
                      <tr className="cd-fila-detalle">
                        <td colSpan={edita ? 6 : 5} id={`detalle-${x.id}`}>
                          <Detalle key={x.id} x={x} edita={edita} hoy={hoy} ocupado={ocupado} forma={forma?.motivo === x.id ? forma : null} ultimo={ultimo} aviso={aviso?.motivo === x.id ? aviso : null}
                            editar={(p) => { setAviso(null); setForma({ motivo: x.id, pesaje: p }); }} cerrar={() => { setForma(null); setAviso(null); }}
                            guardar={(id, version, d, listo) => hacer(x.id, () => guardarPesaje(edita!.lineaId, edita!.fecha, x.id, id, version, d), () => {
                              setUltimo({ pesado_en: String(d.get('pesado_en') ?? ''), pesado_por: String(d.get('pesado_por') ?? '') });
                              if (version == null) listo(); else setForma(null);
                            })}
                            eliminar={(p) => hacer(x.id, () => eliminarPesaje(edita!.lineaId, edita!.fecha, p.id, p.version))} declarar={(e, nota, etapa, aparte) => declarar(x, e, nota, etapa, aparte)} />
                        </td>
                      </tr>
                    )}
                  </Fragment>
                );
              })}
            </tbody>
          );
        })}
      </table>
    </section>
  );
}

function Detalle({ x, edita, hoy, ocupado, forma, ultimo, aviso, editar, cerrar, guardar, eliminar, declarar }: {
  x: FilaCierre; edita?: Edicion; hoy: string; ocupado: boolean; forma: { pesaje: Pesaje | null } | null; ultimo: { pesado_en: string; pesado_por: string }; aviso: { ok: boolean; texto: string } | null;
  editar: (p: Pesaje) => void; cerrar: () => void; guardar: (id: string, version: number | null, d: FormData, listo: () => void) => void; eliminar: (p: Pesaje) => void;
  declarar: (estado: 'cero' | 'sin_respaldo' | null, nota: string | null, etapa: string | null, aparte?: boolean) => void;
}) {
  const [borra, setBorra] = useState<string | null>(null);
  const [investiga, setInvestiga] = useState(false);
  const [nota, setNota] = useState(x.nota ?? '');
  const estado = x.estado === 'cero' || x.estado === 'sin_respaldo' ? x.estado : null;
  return (
    <div className="cd-detalle">
      {aviso && <p role={aviso.ok ? 'status' : 'alert'} className={aviso.ok ? 'mensaje-ok' : 'mensaje-error'}>{aviso.texto}</p>}
      {x.pesajes.length > 0 ? (
        <ul className="cd-lista-pesajes" aria-label={`Pesajes de ${x.nombre}`}>
          {x.pesajes.map((p) => (
            <li key={p.id}>
              <span className="cd-p-quien"><strong>{p.recipiente ?? 'Sin recipiente anotado'}</strong><small>{horaTexto(p.pesado_en)} · pesó {p.responsable}{p.lote ? ` · lote ${p.lote}` : ''}</small></span>
              <span className="cd-p-cuenta">{p.bruto == null ? 'Neto directo' : `${kg(p.bruto)} − ${kg(p.tara ?? 0)}`}</span>
              <strong className="cd-p-neto">{kg(p.neto)}</strong>
              {edita && (borra === p.id ? (
                <span className="cd-p-botones"><button type="button" className="boton peligro boton-chico" disabled={ocupado} onClick={() => { setBorra(null); eliminar(p); }}>Sí, eliminar</button><button type="button" className="boton secundario boton-chico" onClick={() => setBorra(null)}>No</button></span>
              ) : (
                <span className="cd-p-botones"><button type="button" className="boton secundario boton-chico" disabled={ocupado} aria-label={`Editar el pesaje de ${kg(p.neto)}`} onClick={() => editar(p)}>Editar</button>
                  <button type="button" className="boton secundario boton-chico" disabled={ocupado} aria-label={`Eliminar el pesaje de ${kg(p.neto)}`} onClick={() => setBorra(p.id)}>Eliminar</button></span>
              ))}
            </li>
          ))}
        </ul>
      ) : !forma && <p className="ayuda">{x.estado === 'cero' ? 'Cero confirmado: se comprobó que no hubo.' : 'Todavía no hay pesajes.'}</p>}
      {forma && edita && <FormaPesaje key={forma.pesaje?.id ?? 'nuevo'} x={x} p={forma.pesaje} edita={edita} hoy={hoy} ultimo={ultimo} ocupado={ocupado} cerrar={cerrar} guardar={guardar} />}
      {x.estado === 'sin_respaldo' && x.nota && <p className="mensaje-aviso">Sin respaldo: {x.nota}</p>}
      {edita && (
        <div className="cd-otros">
          {edita.etapas.length > 0 && (
            <label>Punto de proceso
              <select value={x.etapa ?? ''} disabled={ocupado} onChange={(e) => declarar(estado, x.nota, e.target.value || null)} aria-label={`Punto de proceso de ${x.nombre}`}>
                <option value="">Sin indicar</option>
                {edita.etapas.map((t) => <option key={t.id} value={t.id}>{t.nombre}{t.id === x.etapa_id ? ' (configurado)' : ''}</option>)}
              </select>
            </label>
          )}
          {(x.clase === 'subproducto_extrusion' || x.clase === 'descarte_comercializable') && (
            <label className="cd-aparte"><input type="checkbox" checked={x.aparte} disabled={ocupado} onChange={(e) => declarar(estado, x.nota, x.etapa, e.target.checked)} />No se mezcló con los demás: lote aparte</label>
          )}
          {x.estado === 'sin_respaldo' ? <button type="button" className="boton secundario boton-chico" disabled={ocupado} onClick={() => declarar(null, null, x.etapa)}>Quitar «sin respaldo»</button>
            : investiga ? (
              <form className="cd-investiga" onSubmit={(e) => { e.preventDefault(); if (nota.trim().length >= 5) { setInvestiga(false); declarar('sin_respaldo', nota.trim(), x.etapa); } }}>
                <label>Qué falta y quién lo investiga<input value={nota} minLength={5} maxLength={200} required autoComplete="off" onChange={(e) => setNota(e.target.value)} /></label>
                <button className="boton boton-chico" disabled={ocupado}>Marcar sin respaldo</button>
                <button type="button" className="boton secundario boton-chico" onClick={() => setInvestiga(false)}>Cancelar</button>
              </form>
            ) : <button type="button" className="boton secundario boton-chico" onClick={() => setInvestiga(true)}>Dato histórico sin respaldo</button>}
        </div>
      )}
      {x.historial.length > 0 && (
        <details className="cd-historial">
          <summary>Historial de cambios ({x.historial.length})</summary>
          <ul>{x.historial.map((h, i) => <li key={i}>{horaTexto(h.en)} · {h.por ?? 'Usuario retirado'}: {cambio(h)}</li>)}</ul>
        </details>
      )}
    </div>
  );
}

const enTexto = (n: number | null | undefined) => (n == null ? '' : n.toLocaleString('es-BO', { maximumFractionDigits: 1 }));

/** Un pesaje: bruto y tara (el neto se calcula) o el neto directo. Al guardar uno nuevo queda lista para el siguiente. */
function FormaPesaje({ x, p, edita, hoy, ultimo, ocupado, cerrar, guardar }: {
  x: FilaCierre; p: Pesaje | null; edita: Edicion; hoy: string; ultimo: { pesado_en: string; pesado_por: string }; ocupado: boolean; cerrar: () => void;
  guardar: (id: string, version: number | null, d: FormData, listo: () => void) => void;
}) {
  const vacio = { bruto: '', tara: '', neto: '', recipiente: '' };
  const [e, setE] = useState(() => (p ? { bruto: enTexto(p.bruto), tara: enTexto(p.tara), neto: p.bruto == null ? enTexto(p.neto) : '', recipiente: p.recipiente ?? '' } : vacio));
  const [id, setId] = useState(() => p?.id ?? crypto.randomUUID());
  const [errores, setErrores] = useState<Record<string, string>>({});
  const primero = useRef<HTMLInputElement>(null);
  useEffect(() => { primero.current?.focus(); }, [id]);
  const n = netoPesaje(e);
  const conBruto = e.bruto.trim() !== '' || e.tara.trim() !== '';
  const vivo = !n.incompleto && n.problema ? { [n.problema.campo]: n.problema.mensaje } : {};
  const mal: Record<string, string> = { ...errores, ...vivo };
  const inv = (c: string) => (mal[c] ? { 'aria-invalid': true as const, 'aria-describedby': `error-pesaje-${c}` } : {});
  const falta = (c: string) => mal[c] && <span id={`error-pesaje-${c}`} className="error-campo">{mal[c]}</span>;
  const cambia = (c: keyof typeof vacio, v: string) => { setErrores({}); setE((s) => ({ ...s, [c]: v })); };
  const enviar = (ev: FormEvent<HTMLFormElement>) => {
    ev.preventDefault();
    const d = new FormData(ev.currentTarget);
    const f: Record<string, string> = n.problema ? { [n.problema.campo]: n.problema.mensaje } : {};
    if (!d.get('pesado_en')) f.pesado_en = 'Anote la fecha y la hora.';
    if (!d.get('pesado_por')) f.pesado_por = 'Elija quién pesó.';
    setErrores(f);
    const c = Object.keys(f)[0];
    if (c) { (ev.currentTarget.elements.namedItem(c) as HTMLElement | null)?.focus(); return; }
    guardar(id, p?.version ?? null, d, () => { setE(vacio); setId(crypto.randomUUID()); });
  };
  const otros = Math.round((x.pesajes.filter((y) => y.id !== p?.id).reduce((s, y) => s + y.neto, 0) + (n.neto ?? 0)) * 10) / 10;
  return (
    <form className="cd-pesaje" onSubmit={enviar} noValidate aria-label={`${p ? 'Editar' : 'Agregar'} pesaje de ${x.nombre}`}>
      <label>Peso bruto<span className="cd-kg"><input ref={primero} name="bruto" inputMode="decimal" autoComplete="off" value={e.bruto} onChange={(v) => cambia('bruto', v.target.value)} {...inv('bruto')} /><small>kg</small></span>{falta('bruto')}</label>
      <label>Tara<span className="cd-kg"><input name="tara" inputMode="decimal" autoComplete="off" value={e.tara} onChange={(v) => cambia('tara', v.target.value)} {...inv('tara')} /><small>kg</small></span>{falta('tara')}</label>
      <label>Peso neto{conBruto ? '' : ' (directo)'}<span className="cd-kg"><input name="neto" inputMode="decimal" autoComplete="off" readOnly={conBruto} value={conBruto ? enTexto(n.neto) : e.neto} onChange={(v) => cambia('neto', v.target.value)} {...inv('neto')} /><small>kg</small></span>{falta('neto')}</label>
      <label>Recipiente o big bag<input name="recipiente" maxLength={60} autoComplete="off" value={e.recipiente} onChange={(v) => cambia('recipiente', v.target.value)} placeholder="Ej. BB-03" /></label>
      <label>Fecha y hora<input type="datetime-local" name="pesado_en" min={`${edita.fecha}T00:00`} max={`${hoy}T23:59`} defaultValue={p ? partes(p.pesado_en).slice(0, 16) : ultimo.pesado_en} {...inv('pesado_en')} />{falta('pesado_en')}</label>
      <label>Quién pesó
        <select name="pesado_por" defaultValue={p?.pesado_por ?? ultimo.pesado_por} {...inv('pesado_por')}>
          <option value="">Elija…</option>
          {p && !edita.personal.some((y) => y.id === p.pesado_por) && <option value={p.pesado_por}>{p.responsable}</option>}
          {edita.personal.map((y) => <option key={y.id} value={y.id}>{y.nombre}{y.puesto ? ` · ${y.puesto}` : ''}</option>)}
        </select>{falta('pesado_por')}
      </label>
      <div className="cd-pesaje-pie">
        <span aria-live="polite">{n.neto != null && <>Neto <strong>{kg(n.neto)}</strong> · total de {x.nombre} <strong>{kg(otros)}</strong></>}</span>
        <button type="button" className="boton secundario" onClick={cerrar} disabled={ocupado}>{p ? 'Cancelar' : 'Terminar'}</button>
        <button className="boton" disabled={ocupado}>{ocupado ? 'Guardando…' : p ? 'Guardar cambio' : 'Guardar pesaje'}</button>
      </div>
    </form>
  );
}
