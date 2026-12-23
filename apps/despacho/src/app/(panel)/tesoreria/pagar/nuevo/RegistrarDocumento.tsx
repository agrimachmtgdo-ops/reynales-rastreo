'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useMemo, useState } from 'react';
import { useRouter } from 'next/navigation';
import Link from 'next/link';
import { subirConAvance } from '@/lib/subir';
import { CONDICION_TRIBUTARIA, leerMonto, monto as dinero, type Limites, type Moneda } from '@/lib/tesoreria';
import {
  PRIORIDAD, TIPO_DOCUMENTO_CXP, TIPO_RETENCION, calcularRetencion, quienAprueba, repartirCuotas, requiereBancarizar, sumaCuotas,
  venceRetencion, type Prioridad, type Retenciones, type TipoDocumentoCxp, type TipoRetencion,
} from '@/lib/cxp';
import { guardarDocumentoCxp, type RespuestaCxp } from '../acciones';

export interface TerceroCxp { id: string; nombre: string; roles: string[]; condicion_tributaria: string | null }
export interface ConceptoCxp { id: string; codigo: string; nombre: string; pide_centro: boolean; clave_sistema: string | null }
export interface CentroCxp { id: string; codigo: string; nombre: string }
export interface DocumentoInicial {
  id: string; numero: string; observacion: string | null; tercero_id: string; tipo: TipoDocumentoCxp; numero_proveedor: string | null;
  fecha: string; moneda: Moneda; monto: number; concepto_id: string; centro_id: string | null; descripcion: string | null;
  acuerdo: string | null; retencion_tipo: TipoRetencion; tiene_respaldo: boolean;
  cuotas: { monto: number; vence: string; prioridad: Prioridad; destino: 'proveedor' | 'retencion' }[];
}

type Estado = { tipo: 'ok' | 'error' | 'avance'; texto: string } | null;
interface FilaCuota { montoTxt: string; vence: string; prioridad: Prioridad }
const CORTA: Record<Moneda, string> = { USD: 'USD', BOB: 'Bs' };
const MODULOS = new Set(['materia_prima_mani', 'estiba']);
const aTexto = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

async function subirRespaldo(archivo: File, fecha: string, avisar: (t: string) => void): Promise<string> {
  const { prepararArchivo } = await import('@/lib/comprimir');
  avisar('Preparando el respaldo…');
  const listo = await prepararArchivo(archivo);
  const ruta = `cxp/${fecha.slice(0, 4)}/${crypto.randomUUID()}.${listo.extension}`;
  await subirConAvance(ruta, listo.blob, listo.tipo, (p) => avisar(`Subiendo el respaldo… ${p} %`), 'tesoreria');
  return ruta;
}

/**
 * E5a · Registrar documento por pagar (diseño «CxP - E5 registrar documento por pagar»):
 * 1 documento, 2 cuándo se paga (cuotas), 3 retención; al costado, quién aprueba, bancarización y otros módulos.
 */
export default function RegistrarDocumento({ terceros, conceptos, centros, hoy, tcHoy, limites, retenciones, umbralBanco, inicial }: {
  terceros: TerceroCxp[]; conceptos: ConceptoCxp[]; centros: CentroCxp[]; hoy: string; tcHoy: number | null;
  limites: Limites; retenciones: Retenciones; umbralBanco: number; inicial: DocumentoInicial | null;
}) {
  const router = useRouter();
  const [tercero, setTercero] = useState(inicial?.tercero_id ?? '');
  const [tipo, setTipo] = useState<TipoDocumentoCxp>(inicial?.tipo ?? 'factura');
  const [numero, setNumero] = useState(inicial?.numero_proveedor ?? '');
  const [fecha, setFecha] = useState(inicial?.fecha ?? hoy);
  const [moneda, setMoneda] = useState<Moneda>(inicial?.moneda ?? 'BOB');
  const [montoTxt, setMontoTxt] = useState(inicial ? aTexto(inicial.monto) : '');
  const [concepto, setConcepto] = useState(inicial?.concepto_id ?? '');
  const [centro, setCentro] = useState(inicial?.centro_id ?? '');
  const [descripcion, setDescripcion] = useState(inicial?.descripcion ?? '');
  const [acuerdo, setAcuerdo] = useState(inicial?.acuerdo ?? '');
  const [retTipo, setRetTipo] = useState<TipoRetencion>(inicial?.retencion_tipo ?? 'ninguna');
  const [retVence, setRetVence] = useState(inicial?.cuotas.find((c) => c.destino === 'retencion')?.vence ?? '');
  const [cuotas, setCuotas] = useState<FilaCuota[]>(() => {
    const prov = inicial?.cuotas.filter((c) => c.destino === 'proveedor') ?? [];
    return prov.length ? prov.map((c) => ({ montoTxt: aTexto(c.monto), vence: c.vence, prioridad: c.prioridad }))
      : [{ montoTxt: '', vence: hoy, prioridad: 'normal' }];
  });
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<Estado>(null);
  const [ocupado, setOcupado] = useState(false);

  const ter = terceros.find((t) => t.id === tercero) ?? null;
  const con = conceptos.find((c) => c.id === concepto) ?? null;
  const total = leerMonto(montoTxt);
  const ret = total ? calcularRetencion(total, retTipo, retenciones) : null;
  const neto = ret ? ret.neto : null;
  const filas = cuotas.map((c) => ({ monto: leerMonto(c.montoTxt) ?? 0, vence: c.vence, prioridad: c.prioridad }));
  const suma = sumaCuotas(filas);
  const falta = neto !== null ? Math.round((neto - suma) * 100) / 100 : null;
  const equivalente = total ? (moneda === 'USD' ? (tcHoy ? total * tcHoy : null) : total) : null;
  const control = equivalente !== null ? quienAprueba(equivalente, limites) : null;
  const banco = equivalente !== null && requiereBancarizar(equivalente, umbralBanco);
  const retValida = retTipo === 'ninguna' || retenciones[retTipo].validada;
  const modulo = con?.clave_sistema && MODULOS.has(con.clave_sistema);
  const conceptosLista = useMemo(() => conceptos.filter((c) => !c.clave_sistema || !MODULOS.has(c.clave_sistema)), [conceptos]);

  const cambiarCuota = (i: number, cambio: Partial<FilaCuota>) => setCuotas((cs) => cs.map((c, j) => (j === i ? { ...c, ...cambio } : c)));
  function repartir(n: number) {
    if (!neto) return setEstado({ tipo: 'error', texto: 'Escriba primero el monto del documento.' });
    setEstado(null);
    setCuotas(repartirCuotas(neto, n, cuotas[0]?.vence || fecha, 30).map((c) => ({ montoTxt: aTexto(c.monto), vence: c.vence, prioridad: c.prioridad })));
  }

  async function guardar() {
    setEstado(null);
    if (!ter) return setEstado({ tipo: 'error', texto: 'Elija a quién le debemos.' });
    if (tipo !== 'otro' && !numero.trim()) return setEstado({ tipo: 'error', texto: 'Escriba el número del documento.' });
    if (!total || total <= 0) return setEstado({ tipo: 'error', texto: 'Escriba el monto del documento.' });
    if (!con) return setEstado({ tipo: 'error', texto: 'Elija el concepto.' });
    if (con.pide_centro && !centro) return setEstado({ tipo: 'error', texto: 'Elija el centro de costo.' });
    if (!retValida) return setEstado({ tipo: 'error', texto: 'Esa retención todavía no la validó el contador.' });
    if (falta !== 0) return setEstado({ tipo: 'error', texto: `Las cuotas deben sumar ${dinero(neto ?? 0, moneda)}.` });
    if (!archivo && !inicial?.tiene_respaldo && !descripcion.trim()) {
      return setEstado({ tipo: 'error', texto: 'Adjunte el respaldo o escriba una descripción.' });
    }
    setOcupado(true);
    try {
      const ruta = archivo ? await subirRespaldo(archivo, fecha, (t) => setEstado({ tipo: 'avance', texto: t })) : null;
      setEstado({ tipo: 'avance', texto: 'Guardando…' });
      const r: RespuestaCxp = await guardarDocumentoCxp({
        tercero_id: ter.id, tipo, numero_proveedor: numero.trim() || null, fecha, moneda, monto: total, concepto_id: con.id,
        centro_id: centro || null, descripcion: descripcion.trim() || null, acuerdo: acuerdo.trim() || null, respaldo_ruta: ruta,
        retencion_tipo: retTipo, retencion_vence: retTipo !== 'ninguna' ? retVence || null : null, cuotas: filas,
      }, inicial?.id ?? null);
      if (!r.ok) return setEstado({ tipo: 'error', texto: r.mensaje });
      setEstado({ tipo: 'ok', texto: r.mensaje });
      if (inicial) { router.push('/tesoreria/pagar'); return; }
      setNumero(''); setMontoTxt(''); setDescripcion(''); setArchivo(null); setRetTipo('ninguna');
      setCuotas([{ montoTxt: '', vence: hoy, prioridad: 'normal' }]);
      router.refresh();
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo guardar.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <div className="cxp-registrar">
      <div className="cxp-principal">
        {inicial?.observacion && (
          <div className="teso-aviso" role="note"><p><strong>Observado:</strong> {inicial.observacion}</p></div>
        )}
        <section className="tarjeta teso-panel" aria-labelledby="cxp-paso-1">
          <h2 id="cxp-paso-1"><span className="cxp-paso">1</span> Documento</h2>
          <div className="teso-form teso-form-2">
            <label className="teso-ancho">A quién le debemos
              <select value={tercero} onChange={(e) => setTercero(e.target.value)} required>
                <option value="">Elija…</option>
                {terceros.map((t) => <option key={t.id} value={t.id}>{t.nombre}{t.roles.length ? ` · ${t.roles.join(', ')}` : ''}</option>)}
              </select>
              {ter && <span className="ayuda">Condición tributaria: {ter.condicion_tributaria ? CONDICION_TRIBUTARIA[ter.condicion_tributaria] ?? ter.condicion_tributaria : 'por definir'}. <Link href="/tesoreria?ver=terceros">Fichas de terceros</Link></span>}
            </label>
            <label>Tipo
              <select value={tipo} onChange={(e) => setTipo(e.target.value as TipoDocumentoCxp)}>
                {(Object.keys(TIPO_DOCUMENTO_CXP) as TipoDocumentoCxp[]).map((k) => <option key={k} value={k}>{TIPO_DOCUMENTO_CXP[k]}</option>)}
              </select></label>
            <label>Número del documento{tipo === 'otro' ? ' (opcional)' : ''}<input value={numero} maxLength={40} onChange={(e) => setNumero(e.target.value)} required={tipo !== 'otro'} /></label>
            <label>Fecha del documento<input type="date" value={fecha} max={hoy} onChange={(e) => setFecha(e.target.value)} required /></label>
            <div className="cxp-monto">
              <label>Moneda
                <select value={moneda} onChange={(e) => { setMoneda(e.target.value as Moneda); if (e.target.value === 'USD') setRetTipo('ninguna'); }}>
                  <option value="BOB">Bs</option><option value="USD">USD</option>
                </select></label>
              <label>Monto total<input inputMode="decimal" value={montoTxt} onChange={(e) => setMontoTxt(e.target.value)} placeholder="Ej. 12.500,00" required /></label>
            </div>
            <label>Concepto
              <select value={concepto} onChange={(e) => setConcepto(e.target.value)} required>
                <option value="">Elija…</option>
                {conceptosLista.map((c) => <option key={c.id} value={c.id}>{c.codigo} · {c.nombre}</option>)}
              </select></label>
            <label>Centro de costo{con && !con.pide_centro ? ' (opcional)' : ''}
              <select value={centro} onChange={(e) => setCentro(e.target.value)}>
                <option value="">Elija…</option>
                {centros.map((c) => <option key={c.id} value={c.id}>{c.codigo} · {c.nombre}</option>)}
              </select></label>
            <label className="teso-ancho">Descripción<input value={descripcion} maxLength={300} onChange={(e) => setDescripcion(e.target.value)} placeholder="Qué se compró o qué servicio se recibió" /></label>
            <label>Acuerdo o contrato (opcional)<input value={acuerdo} maxLength={60} onChange={(e) => setAcuerdo(e.target.value)} placeholder="Para sumar documentos del mismo acuerdo" /></label>
            <label>Respaldo (foto o PDF){inicial?.tiene_respaldo ? ' · ya tiene uno' : ''}<input className="teso-archivo" type="file" accept="application/pdf,image/jpeg,image/png,image/webp" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} /></label>
          </div>
          {modulo && <p className="mensaje-error">Ese concepto se paga desde su propio módulo.</p>}
        </section>

        <section className="tarjeta teso-panel" aria-labelledby="cxp-paso-2">
          <h2 id="cxp-paso-2"><span className="cxp-paso">2</span> Cuándo se paga</h2>
          <p className="ayuda">Cada cuota con la fecha que dice el documento o el contrato. Si después se cambia la fecha, la del contrato se conserva.</p>
          <div className="cxp-repartir">
            <span className="ayuda">Repartir {neto ? dinero(neto, moneda) : 'el neto'} en</span>
            {[1, 2, 3, 4].map((n) => <button key={n} type="button" className="boton secundario boton-chico" onClick={() => repartir(n)}>{n === 1 ? '1 cuota' : `${n} cuotas cada 30 días`}</button>)}
          </div>
          <div className="tabla-desplazable">
            <table className="teso-tabla cxp-cuotas">
              <thead><tr><th>#</th><th>Vence</th><th className="num">Monto ({CORTA[moneda]})</th><th>Prioridad</th><th><span className="sr-only">Quitar</span></th></tr></thead>
              <tbody>
                {cuotas.map((c, i) => (
                  <tr key={i}>
                    <td>{i + 1}</td>
                    <td><input type="date" aria-label={`Vencimiento de la cuota ${i + 1}`} value={c.vence} min={fecha} onChange={(e) => cambiarCuota(i, { vence: e.target.value })} /></td>
                    <td className="num"><input inputMode="decimal" aria-label={`Monto de la cuota ${i + 1}`} value={c.montoTxt} onChange={(e) => cambiarCuota(i, { montoTxt: e.target.value })} /></td>
                    <td>
                      <select aria-label={`Prioridad de la cuota ${i + 1}`} value={c.prioridad} onChange={(e) => cambiarCuota(i, { prioridad: e.target.value as Prioridad })}>
                        {(Object.keys(PRIORIDAD) as Prioridad[]).map((p) => <option key={p} value={p}>{PRIORIDAD[p]}</option>)}
                      </select>
                    </td>
                    <td>{cuotas.length > 1 && <button type="button" className="boton secundario boton-chico" onClick={() => setCuotas((cs) => cs.filter((_, j) => j !== i))}>Quitar</button>}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="cxp-cuadre">
            <button type="button" className="boton secundario boton-chico" onClick={() => setCuotas((cs) => [...cs, { montoTxt: falta && falta > 0 ? aTexto(falta) : '', vence: cs[cs.length - 1]?.vence ?? fecha, prioridad: 'normal' }])}>Agregar cuota</button>
            <span className={falta === 0 ? 'teso-chip' : 'teso-chip teso-chip-oro'} role="status">
              {falta === null ? 'Escriba el monto' : falta === 0 ? `Cuadra: ${dinero(suma, moneda)}` : falta > 0 ? `Falta ${dinero(falta, moneda)}` : `Sobra ${dinero(-falta, moneda)}`}
            </span>
          </div>
        </section>

        <section className="tarjeta teso-panel" aria-labelledby="cxp-paso-3">
          <h2 id="cxp-paso-3"><span className="cxp-paso">3</span> Retención</h2>
          <div className="teso-form teso-form-2">
            <label>Retención
              <select value={retTipo} onChange={(e) => setRetTipo(e.target.value as TipoRetencion)} disabled={moneda === 'USD'}>
                {(Object.keys(TIPO_RETENCION) as TipoRetencion[]).map((k) => (
                  <option key={k} value={k} disabled={k !== 'ninguna' && !retenciones[k].validada}>
                    {TIPO_RETENCION[k]}{k !== 'ninguna' && !retenciones[k].validada ? ' (falta que el contador la valide)' : k !== 'ninguna' ? ` · ${retenciones[k].iue + retenciones[k].it} %` : ''}
                  </option>
                ))}
              </select></label>
            {retTipo !== 'ninguna' && (
              <label>Se paga al SIN hasta<input type="date" value={retVence || venceRetencion(fecha)} min={fecha} onChange={(e) => setRetVence(e.target.value)} /></label>
            )}
          </div>
          {ret && retTipo !== 'ninguna' ? (
            <p className="ayuda">Se retiene {dinero(ret.monto, moneda)} ({ret.tasa} %). Al proveedor se le paga {dinero(ret.neto, moneda)}; la retención queda como deuda con Impuestos Nacionales.</p>
          ) : (
            <p className="ayuda">Solo se aplica una retención que el contador ya validó (lo anotan administración o gerencia en «Por pagar»). {moneda === 'USD' ? 'En dólares no se retiene.' : ''}</p>
          )}
        </section>
      </div>

      <aside className="cxp-lateral" aria-label="Controles del documento">
        <section className="tarjeta teso-panel">
          <h2>Quién aprueba</h2>
          <ul className="cxp-niveles">
            <li className={control?.aprobaciones === 0 ? 'activo' : undefined}>Menos de Bs {limites.una_aprobacion.toLocaleString('es-BO')}: basta registrarlo</li>
            <li className={control?.aprobaciones === 1 ? 'activo' : undefined}>Bs {limites.una_aprobacion.toLocaleString('es-BO')} – {limites.dos_aprobaciones.toLocaleString('es-BO')}: una aprobación</li>
            <li className={control?.aprobaciones === 2 && !control.propietario ? 'activo' : undefined}>Bs {limites.dos_aprobaciones.toLocaleString('es-BO')} – {limites.propietario.toLocaleString('es-BO')}: dos personas distintas</li>
            <li className={control?.propietario ? 'activo' : undefined}>Desde Bs {limites.propietario.toLocaleString('es-BO')}: además el propietario</li>
          </ul>
          <p className="ayuda">{control ? control.texto : 'Escriba el monto para ver quién lo aprueba.'} Quien registra no aprueba lo suyo.</p>
          {moneda === 'USD' && !tcHoy && <p className="ayuda">Sin tipo de cambio del día: la base usa el último cargado.</p>}
        </section>
        <section className={`tarjeta teso-panel${banco ? ' cxp-banco' : ''}`}>
          <h2>Bancarización</h2>
          <p className="ayuda">{banco
            ? `Desde Bs ${umbralBanco.toLocaleString('es-BO')} se paga por banco (transferencia, cheque o depósito), no en efectivo.`
            : `Desde Bs ${umbralBanco.toLocaleString('es-BO')} se paga por banco. Las cuotas de un mismo acuerdo se suman: anote el acuerdo si hay varios documentos.`}</p>
        </section>
        <section className="tarjeta teso-panel">
          <h2>¿Ya está en otro módulo?</h2>
          <p className="ayuda">El maní (Acopio) y la estiba se pagan en su módulo: no se cargan aquí. La soya y los fletes llegarán aquí más adelante; por ahora regístrelos como documento.</p>
          <p className="ayuda">Si el número de documento ya existe para ese proveedor, el sistema no lo deja guardar dos veces.</p>
        </section>
      </aside>

      <div className="cxp-pie tarjeta">
        {estado && <p className={estado.tipo === 'error' ? 'mensaje-error' : estado.tipo === 'ok' ? 'mensaje-ok' : 'ayuda'} role={estado.tipo === 'error' ? 'alert' : 'status'}>{estado.texto}</p>}
        <div className="teso-pie">
          <span className="ayuda">{control && control.aprobaciones > 0 ? 'Será deuda cuando lo aprueben.' : 'Será deuda desde que lo guarde.'}</span>
          <div className="botones">
            <Link className="boton secundario" href="/tesoreria/pagar">Cancelar</Link>
            <button type="button" className="boton" disabled={ocupado || Boolean(modulo)} onClick={guardar}>
              {ocupado ? 'Guardando…' : control && control.aprobaciones > 0 ? (inicial ? 'Corregir y enviar a aprobación' : 'Guardar y enviar a aprobación') : (inicial ? 'Guardar corrección' : 'Guardar')}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
