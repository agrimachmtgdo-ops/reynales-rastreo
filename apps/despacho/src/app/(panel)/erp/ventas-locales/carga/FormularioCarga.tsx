'use client';
import { Fragment, useId, useState } from 'react';
import IconoTrazo from '@/componentes/IconoTrazo';
import { fechaCorta } from '@/lib/tesoreria';
import { cuantos, cupoLote, lotesDeLinea, revisarCarga, textoFalta, type FilaCarga, type LineaCarga, type LoteCarga } from '@/lib/cargaLocal';
import { PRESENTACIONES } from '@/lib/ventaLocal';
import BotonEnviar from '../../Envio';
import { cargarNota } from '../acciones';
import { ICONOS_VL } from '../iconos';

export type LoteOpcion = LoteCarga & { estado: string; vence: string | null };
type Fila = FilaCarga & { clave: number };

/** Lotes y cantidades de una nota: una fila por lote, las que hagan falta. Solo se registra cuando cada producto suma lo de la nota. */
export default function FormularioCarga({ id, codigo, volver, lineas, lotes }: {
  id: string; codigo: string; volver: string; lineas: LineaCarga[]; lotes: LoteOpcion[];
}) {
  const base = useId();
  const [filas, setFilas] = useState<Record<string, Fila[]>>(() => Object.fromEntries(lineas.map((l) => {
    const primero = lotesDeLinea(l, lotes).find((x) => cupoLote(x).cupo > 0);
    return [l.linea_id, [{ clave: 0, lote: primero?.id ?? '', cantidad: '' }]];
  })));
  const de = (linea: string) => filas[linea] ?? [];
  const cambiar = (linea: string, clave: number, c: Partial<FilaCarga>) =>
    setFilas((v) => ({ ...v, [linea]: (v[linea] ?? []).map((f) => (f.clave === clave ? { ...f, ...c } : f)) }));
  const agregar = (linea: string) =>
    setFilas((v) => ({ ...v, [linea]: [...(v[linea] ?? []), { clave: Math.max(-1, ...(v[linea] ?? []).map((f) => f.clave)) + 1, lote: '', cantidad: '' }] }));
  const quitar = (linea: string, clave: number) =>
    setFilas((v) => ({ ...v, [linea]: (v[linea] ?? []).filter((f) => f.clave !== clave) }));
  const r = revisarCarga(lineas, filas, lotes);

  return (
    // React vacía el formulario después de enviarlo; si la base rechaza la carga, lo contado debe seguir escrito.
    <form action={cargarNota} onReset={(e) => e.preventDefault()}>
      <input type="hidden" name="id" value={id} /><input type="hidden" name="codigo" value={codigo} />
      <input type="hidden" name="volver" value={volver} />
      <div className="erp-tabla-envoltura">
        <table className="erp-tabla vl-lotes">
          <thead><tr><th>Producto</th><th className="num">Cantidad de la nota</th><th>Lote</th><th className="num">Contado o pesado</th><th><span className="solo-lector">Quitar</span></th></tr></thead>
          <tbody>
            {lineas.map((l) => {
              const opciones = lotesDeLinea(l, lotes);
              const conSaldo = opciones.filter((x) => cupoLote(x).cupo > 0).length;
              const escritas = de(l.linea_id);
              const rl = r.lineas[l.linea_id]!;
              const nombreCantidad = l.presentacion === 'granel' ? 'Kilos pesados' : 'Sacos contados';
              return (
                <Fragment key={l.linea_id}>
                  {escritas.map((f, k) => {
                    const aviso = rl.avisos[k];
                    const idAviso = `${base}-${l.linea_id}-${f.clave}`;
                    const tomados = new Set(escritas.filter((x) => x.clave !== f.clave).map((x) => x.lote));
                    return (
                      <tr key={f.clave} className={k > 0 ? 'vl-fila-extra' : undefined}>
                        <td className="vl-l-producto">{k === 0 ? <>{l.producto}<span className="erp-secundario">{PRESENTACIONES[l.presentacion] ?? l.presentacion}</span><input type="hidden" name="linea" value={l.linea_id} /></> : null}</td>
                        <td className="num vl-l-nota">{k === 0 ? cuantos(Number(l.sacos), l.presentacion) : null}</td>
                        <td className="vl-l-lote">
                          <select name={`lote_${l.linea_id}`} value={opciones.some((x) => x.id === f.lote) ? f.lote : ''} onChange={(e) => cambiar(l.linea_id, f.clave, { lote: e.target.value })}
                            aria-label={`Lote ${k + 1} de ${l.producto}`}>
                            <option value="">{opciones.length ? 'Elija el lote…' : 'No hay lotes con saldo'}</option>
                            {opciones.map((x) => (
                              <option key={x.id} value={x.id} disabled={x.id !== f.lote && (tomados.has(x.id) || cupoLote(x).cupo === 0)}>
                                {x.codigo} · quedan {cuantos(Number(x.presentacion === 'granel' ? x.saldo_kg : x.saldo_unidades ?? 0), x.presentacion)}{x.estado !== 'liberado' ? ` · ${x.estado.replace('_', ' ')}` : ''}{x.vence ? ` · vence ${fechaCorta(x.vence)}` : ''}
                              </option>
                            ))}
                          </select>
                          {aviso ? <small id={idAviso} className="vl-falta" role="alert">{aviso}</small> : null}
                        </td>
                        <td className="num vl-l-cantidad">
                          <input name={`sacos_${l.linea_id}`} inputMode="numeric" autoComplete="off" className="vl-num" placeholder={k === 0 && escritas.length === 1 ? `de ${l.sacos}` : ''}
                            value={f.cantidad} onChange={(e) => cambiar(l.linea_id, f.clave, { cantidad: e.target.value })}
                            aria-label={`${nombreCantidad} del lote ${k + 1} de ${l.producto}`} aria-invalid={aviso ? true : undefined} aria-describedby={aviso ? idAviso : undefined} />
                        </td>
                        <td className="vl-l-quitar">
                          {k > 0 ? (
                            <button type="button" className="vl-quitar" onClick={() => quitar(l.linea_id, f.clave)} aria-label={`Quitar el lote ${k + 1} de ${l.producto}`} title="Quitar">
                              <IconoTrazo d={ICONOS_VL.basura} tamano={16} />
                            </button>
                          ) : null}
                        </td>
                      </tr>
                    );
                  })}
                  <tr className="vl-fila-extra vl-l-resumen">
                    <td colSpan={2} />
                    <td>
                      <button type="button" className="boton secundario boton-chico" onClick={() => agregar(l.linea_id)} disabled={escritas.length >= conSaldo}>Agregar lote</button>
                      {escritas.length >= conSaldo ? <span className="ayuda"> No hay más lotes con saldo</span> : null}
                    </td>
                    <td className="num" colSpan={2} aria-live="polite">
                      <strong className={rl.falta === 0 ? 'vl-completo' : 'vl-falta'}>{textoFalta(rl.falta, l.presentacion)}</strong>
                      <span className="erp-secundario">{cuantos(rl.total, l.presentacion)} de {cuantos(Number(l.sacos), l.presentacion)}</span>
                    </td>
                  </tr>
                </Fragment>
              );
            })}
          </tbody>
        </table>
      </div>
      <div className="vl-carga-pie">
        {r.completa ? null : <span className="ayuda">Se registra cuando cada producto suma lo de la nota.</span>}
        <BotonEnviar texto="Registrar carga" disabled={!r.completa} />
      </div>
    </form>
  );
}
