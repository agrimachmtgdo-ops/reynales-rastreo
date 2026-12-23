'use client';
import Link from 'next/link';
import { useEffect, useMemo, useRef, useState } from 'react';
import { usePathname, useSearchParams } from 'next/navigation';
import BotonEnviar from '../Envio';
import { MEDIOS } from '@/lib/erp';
import type { AnticipoPendiente } from '@/lib/controlDocumental';
import { avisos, cifraCampo, disponible, enBs, leerCifra, quienAprueba, r2, type Moneda } from '@/lib/erpPagos';

export type TerceroPago = { id: string; nombre: string; documento: string | null; roles: string[]; cuenta: string | null };
export type DocumentoPago = {
  valor: string; origen: 'soya' | 'compra' | 'flete' | 'estiba' | 'apertura'; id: string; tercero_id: string; titulo: string; detalle: string;
  moneda: Moneda; monto: number; pagado: number;
};
export type SaldoTercero = { BOB: number; USD: number };
/** Pagos (no anticipos) por aprobar o por pagar: suman «en trámite». */
export type PagoEnTramite = { tercero_id: string; moneda: Moneda; monto: number; origen_id: string | null };

const ORIGEN: Record<DocumentoPago['origen'], string> = { soya: 'soya', compra: 'compra', flete: 'fletes', estiba: 'estiba', apertura: 'saldo inicial' };
const ORDEN_MEDIOS = ['transferencia', 'cheque', 'deposito', 'qr', 'efectivo'] as const;
const dinero = (n: number, m: Moneda) => `${m === 'USD' ? '$us' : 'Bs'} ${cifraCampo(n)}`;

/**
 * Registrar pago o anticipo (diseño «ERP 04 v3», aprobado 2026-12-16). Al elegir el tercero muestra cuánto se le debe,
 * lo que ya está en trámite y hasta cuánto se puede pagar; lista solo sus documentos; dice quién aprueba según el monto
 * y avisa del límite de efectivo antes de registrar. Guarda con la misma acción de siempre (erp_pago_registrar).
 */
export default function FormularioPago({ action, terceros, documentos, saldos, enTramite, anticipos = [], tc, cargo, hoy, inicial, volver = '/erp/pagos', origen: desde = 'Pagos y anticipos' }: {
  action: (f: FormData) => Promise<void>; terceros: TerceroPago[]; documentos: DocumentoPago[];
  saldos: Record<string, SaldoTercero>; enTramite: PagoEnTramite[]; anticipos?: AnticipoPendiente[]; tc: number | null; cargo: string | null; hoy: string;
  /** Lo que trae el enlace: a quién se le paga y si es un anticipo. */
  inicial?: { tercero?: string; tipo?: string; moneda?: string };
  /** Pantalla desde la que se abrió el formulario (la cartera, la ficha del proveedor…): se vuelve a ella. */
  volver?: string; origen?: string;
}) {
  const [tercero, setTercero] = useState(inicial?.tercero && terceros.some((x) => x.id === inicial.tercero) ? inicial.tercero : '');
  const [buscar, setBuscar] = useState('');
  const [otro, setOtro] = useState(false);
  const [beneficiario, setBeneficiario] = useState('');
  const [tipo, setTipo] = useState<'pago' | 'anticipo'>(inicial?.tipo === 'anticipo' ? 'anticipo' : 'pago');
  const [origen, setOrigen] = useState('');
  const [moneda, setMoneda] = useState<Moneda>(inicial?.moneda === 'USD' ? 'USD' : 'BOB');
  const [montoTxt, setMontoTxt] = useState('');
  const [medio, setMedio] = useState<string>('transferencia');
  const [fecha, setFecha] = useState(hoy);
  const nota = useRef<HTMLTextAreaElement>(null);

  // Borrador (16-dic-2026): si el servidor devuelve un error se vuelve aquí con ?error= y se recupera lo escrito.
  const pathname = usePathname();
  const params = useSearchParams();
  const error = params.get('error');
  const ruta = (() => { const q = new URLSearchParams(params.toString()); q.delete('ok'); q.delete('error'); const t = q.toString(); return t ? `${pathname}?${t}` : pathname; })();
  const clave = `erp-borrador:${ruta}`;
  useEffect(() => {
    try {
      const g = sessionStorage.getItem(clave);
      if (!error) { sessionStorage.removeItem(clave); return; }
      if (!g) return;
      const d = JSON.parse(g) as Record<string, string | boolean>;
      if (typeof d.tercero === 'string') setTercero(d.tercero);
      if (typeof d.otro === 'boolean') setOtro(d.otro);
      if (typeof d.beneficiario === 'string') setBeneficiario(d.beneficiario);
      if (d.tipo === 'pago' || d.tipo === 'anticipo') setTipo(d.tipo);
      if (typeof d.origen === 'string') setOrigen(d.origen);
      if (d.moneda === 'BOB' || d.moneda === 'USD') setMoneda(d.moneda);
      if (typeof d.monto === 'string') setMontoTxt(d.monto);
      if (typeof d.medio === 'string') setMedio(d.medio);
      if (typeof d.fecha === 'string') setFecha(d.fecha);
      if (typeof d.nota === 'string' && nota.current) nota.current.value = d.nota;
    } catch { /* sin borrador */ }
  }, [clave, error]);
  const guardarBorrador = () => {
    try {
      sessionStorage.setItem(clave, JSON.stringify({ tercero, otro, beneficiario, tipo, origen, moneda, monto: montoTxt, medio, fecha, nota: nota.current?.value ?? '' }));
    } catch { /* lleno o bloqueado */ }
  };

  const t = terceros.find((x) => x.id === tercero) ?? null;
  const b = otro ? terceros.find((x) => x.id === beneficiario) ?? null : t;
  const opciones = useMemo(() => {
    const q = buscar.trim().toLowerCase();
    return q ? terceros.filter((x) => x.nombre.toLowerCase().includes(q) || (x.documento ?? '').toLowerCase().includes(q) || x.id === tercero) : terceros;
  }, [buscar, terceros, tercero]);
  const choferes = useMemo(() => [...terceros].sort((x, y) => Number(y.roles.includes('chofer')) - Number(x.roles.includes('chofer'))), [terceros]);

  const porAplicar = anticipos.filter((a) => a.tercero_id === tercero).map((a) => ({ ...a, saldo: Number(a.saldo) }));
  const docs = documentos.filter((d) => d.tercero_id === tercero);
  const doc = docs.find((d) => d.valor === origen) ?? null;
  const saldo = t ? saldos[t.id]?.[moneda] ?? 0 : 0;
  const tramite = r2(enTramite.filter((p) => p.tercero_id === tercero && p.moneda === moneda).reduce((a, p) => a + p.monto, 0));
  const puede = disponible(saldo, tramite);
  const tramiteDoc = (d: DocumentoPago) => r2(enTramite.filter((p) => p.origen_id === d.id).reduce((a, p) => a + p.monto, 0));
  const pendienteDoc = (d: DocumentoPago) => Math.max(r2(d.monto - d.pagado - tramiteDoc(d)), 0);
  const tope = tipo === 'pago' ? (doc && doc.moneda === moneda ? Math.min(puede, pendienteDoc(doc)) : puede) : null;
  const monto = leerCifra(montoTxt);
  const montoBs = enBs(monto, moneda, tc);
  const lista = avisos({ tipo, monto, moneda, medio, tc, disponible: puede, tieneTercero: !!t, pendienteDocumento: doc ? pendienteDoc(doc) : null });
  const queda = tipo === 'pago' ? Math.max(r2(saldo - tramite - monto), 0) : null;

  const elegirTercero = (id: string) => { setTercero(id); setOrigen(''); };
  const elegirDocumento = (d: DocumentoPago | null) => {
    setOrigen(d?.valor ?? '');
    if (d) setMoneda(d.moneda);
  };

  return (
    <form action={action} className="erp-formulario" onSubmit={guardarBorrador}>
      <input type="hidden" name="volver" value={volver} />
      <input type="hidden" name="volver_error" value={ruta} />
      {error ? <div className="erp-toast error" role="alert">{error}</div> : null}
      <div className="erp-form-barra">
        <Link href={volver} className="erp-volver" aria-label={`Volver a ${desde}`}>←</Link>
        <Link href={volver}>{desde}</Link>
        <span aria-hidden="true">›</span>
        <h1 className="erp-form-h1">Registrar pago o anticipo</h1>
        <p className="erp-form-ayuda">Elija a quién se le paga: el sistema le muestra cuánto se le debe y qué documentos tiene pendientes.</p>
      </div>
      <div className="erp-form-cuerpo">
        <div className="erp-form-secciones">

          <section className="erp-seccion">
            <div className="erp-seccion-cabeza"><span className="erp-num">1</span><h2>A quién se le paga</h2></div>
            <div className="erp-campo">
              <label htmlFor="pago-tercero">Proveedor, transportista o cuadrilla</label>
              {terceros.length > 12 && (
                <input type="search" value={buscar} onChange={(e) => setBuscar(e.target.value)} placeholder="Buscar por nombre o NIT"
                  aria-label="Buscar proveedor, transportista o cuadrilla" className="pago-buscar" />
              )}
              <select id="pago-tercero" name="tercero" required value={tercero} onChange={(e) => elegirTercero(e.target.value)}>
                <option value="">Elija…</option>
                {opciones.map((x) => <option key={x.id} value={x.id}>{x.nombre}{x.documento ? '' : ' (falta NIT o CI)'}</option>)}
              </select>
              <small>¿No está en la lista? Regístrelo en <Link href="/erp/terceros">Terceros</Link>.</small>
            </div>
            {t && (
              <>
                <div className="pago-saldos" aria-live="polite">
                  <div><span>Le debemos</span><strong>{dinero(Math.max(saldo, 0), moneda)}</strong>
                    {saldo < 0 ? <small>Saldo a favor nuestro: {dinero(-saldo, moneda)}</small> : null}</div>
                  <div><span>Ya en trámite (por aprobar o por pagar)</span><strong>{dinero(tramite, moneda)}</strong></div>
                  <div className="destacado"><span>Puede pagar hasta</span><strong>{dinero(puede, moneda)}</strong></div>
                </div>
                {!t.documento && <p className="erp-aviso error">Este tercero no tiene NIT o CI: el sistema no deja registrar el pago. Complételo en Terceros.</p>}
              </>
            )}
            {b?.cuenta ? <p className="pago-cuenta">Cuenta para transferir{otro ? ` (de ${b.nombre})` : ''}: {b.cuenta}</p> : null}
            <label className="pago-casilla">
              <input type="checkbox" checked={otro} onChange={(e) => { setOtro(e.target.checked); setBeneficiario(''); }} />
              Lo recibe otra persona (por ejemplo, el chofer)
            </label>
            {otro && (
              <label className="erp-campo">Se entrega a
                <select name="beneficiario" required value={beneficiario} onChange={(e) => setBeneficiario(e.target.value)}>
                  <option value="">Elija…</option>
                  {choferes.map((x) => <option key={x.id} value={x.id}>{x.nombre}{x.roles.includes('chofer') ? ' · chofer' : ''}{x.documento ? '' : ' (falta NIT o CI)'}</option>)}
                </select>
              </label>
            )}
          </section>

          <section className="erp-seccion">
            <div className="erp-seccion-cabeza"><span className="erp-num">2</span><h2>Qué se paga</h2></div>
            <div className="pago-tipos" role="radiogroup" aria-label="Tipo">
              <label className={tipo === 'pago' ? 'activo' : undefined}>
                <input type="radio" name="tipo" value="pago" checked={tipo === 'pago'} onChange={() => setTipo('pago')} />
                <strong>Pago de deuda</strong>
                <span>Baja lo que se le debe.{t ? ` No puede pasar de ${dinero(puede, moneda)}.` : ''}</span>
              </label>
              <label className={tipo === 'anticipo' ? 'activo' : undefined}>
                <input type="radio" name="tipo" value="anticipo" checked={tipo === 'anticipo'} onChange={() => setTipo('anticipo')} />
                <strong>Anticipo</strong>
                <span>Se paga antes de la deuda y queda como saldo a favor nuestro.</span>
              </label>
            </div>
            {tipo === 'anticipo' && porAplicar.length > 0 ? (
              <div className="erp-aviso" role="status">
                <strong>{t?.nombre} ya tiene anticipos sin aplicar.</strong> Un anticipo nuevo necesita que Gerencia vea el motivo.
                {porAplicar.map((a) => <div key={`${a.documento}-${a.fecha}`}>{a.documento} del {a.fecha.split('-').reverse().join('/')}: {dinero(a.saldo, a.moneda)} por aplicar</div>)}
              </div>
            ) : null}
            <fieldset className="pago-documentos">
              <legend>Aplicar a <span className="erp-obligatorio">opcional</span>{t ? `: documentos aprobados de ${t.nombre}` : ''}</legend>
              {!t ? <p className="erp-vacio">Elija primero a quién se le paga.</p> : (
                <div className="pago-lista">
                  {docs.map((d) => {
                    const pend = pendienteDoc(d);
                    const td = tramiteDoc(d);
                    return (
                      <label key={d.valor} className={origen === d.valor ? 'activo' : undefined}>
                        <input type="radio" name="origen" value={d.valor} checked={origen === d.valor} onChange={() => elegirDocumento(d)} />
                        <span className="pago-doc"><strong>{d.titulo}</strong>
                          <small>{d.detalle}{td > 0 ? ` · ${dinero(td, d.moneda)} en trámite` : ''}{d.pagado > 0 ? ` · pagado ${dinero(d.pagado, d.moneda)}` : ''}</small></span>
                        <span className="num">{dinero(pend, d.moneda)}</span>
                      </label>
                    );
                  })}
                  <label className={origen === '' ? 'activo' : undefined}>
                    <input type="radio" name="origen" value="" checked={origen === ''} onChange={() => elegirDocumento(null)} />
                    <span className="pago-doc"><strong>Sin documento</strong><small>A cuenta de la deuda total{docs.length === 0 ? ' · no tiene documentos aprobados' : ''}</small></span>
                  </label>
                </div>
              )}
            </fieldset>
          </section>

          <section className="erp-seccion">
            <div className="erp-seccion-cabeza"><span className="erp-num">3</span><h2>Monto y cómo se paga</h2></div>
            <div className="pago-fila">
              <div className="erp-campo"><span>Moneda</span>
                <div className="erp-segmentado" role="radiogroup" aria-label="Moneda">
                  {(['BOB', 'USD'] as const).map((m) => (
                    <label key={m}><input type="radio" name="moneda" value={m} checked={moneda === m} onChange={() => setMoneda(m)} /><span>{m === 'BOB' ? 'Bolivianos' : 'Dólares'}</span></label>
                  ))}
                </div>
              </div>
              <label className="erp-campo pago-monto">Monto
                <input name="monto" required inputMode="decimal" placeholder="0,00" value={montoTxt} onChange={(e) => setMontoTxt(e.target.value)} />
                {tope !== null && t ? <small>Máximo {dinero(tope, moneda)}{doc && doc.moneda === moneda ? ` para ${doc.titulo}` : ''}</small> : null}
              </label>
              {tope !== null && tope > 0 && (
                <button type="button" className="boton secundario pago-todo" onClick={() => setMontoTxt(cifraCampo(tope))}>Pagar todo el saldo</button>
              )}
            </div>
            <div className="pago-fila">
              <div className="erp-campo"><span>Medio</span>
                <div className="erp-segmentado" role="radiogroup" aria-label="Medio">
                  {ORDEN_MEDIOS.map((k) => (
                    <label key={k}><input type="radio" name="medio" value={k} checked={medio === k} onChange={() => setMedio(k)} /><span>{MEDIOS[k]}</span></label>
                  ))}
                </div>
              </div>
              <label className="erp-campo pago-fecha">Fecha<input type="date" name="fecha" required value={fecha} onChange={(e) => setFecha(e.target.value)} /></label>
            </div>
            {lista.map((a) => <p key={a.texto} className={`erp-aviso ${a.tono}`} role={a.tono === 'error' ? 'alert' : undefined}>{a.texto}</p>)}
            <label className="erp-campo">Nota <span className="erp-obligatorio">opcional</span>
              <textarea ref={nota} name="nota" maxLength={300} rows={2} placeholder="Por ejemplo: viajes del 8 al 13 de diciembre" />
            </label>
          </section>
        </div>

        <aside className="erp-resumen">
          <h2>Resumen</h2>
          <div className="erp-resumen-fila"><span>A</span><span>{t?.nombre ?? '—'}</span></div>
          {otro && b ? <div className="erp-resumen-fila"><span>Se entrega a</span><span>{b.nombre}</span></div> : null}
          <div className="erp-resumen-fila"><span>Qué</span><span>{tipo === 'anticipo' ? 'Anticipo' : 'Pago'}{doc ? ` de ${ORIGEN[doc.origen]} · ${doc.titulo}` : ''}</span></div>
          <div className="erp-resumen-fila"><span>Medio</span><span>{MEDIOS[medio]} · {fecha ? fecha.split('-').reverse().join('/') : '—'}</span></div>
          <hr className="pago-linea" />
          <div className="erp-resumen-fila pago-total"><span>A pagar</span><span className="erp-total">{dinero(monto, moneda)}</span></div>
          {moneda === 'USD' && monto > 0 ? <small className="pago-equivale">Equivale a {dinero(r2(montoBs), 'BOB')} al tipo de cambio de hoy.</small> : null}
          {t && queda !== null ? <div className="erp-resumen-fila"><span>Deuda que queda</span><span>{dinero(queda, moneda)}</span></div> : null}
          {t && queda !== null && tramite > 0 ? <small className="pago-equivale">Ya descuenta {dinero(tramite, moneda)} que están en trámite.</small> : null}
          {t && tipo === 'anticipo' && monto > 0 ? <div className="erp-resumen-fila"><span>Queda a favor nuestro</span><span>{dinero(monto, moneda)}</span></div> : null}
          <p className="erp-nota-firma">✎ Queda por aprobar. <b>Lo aprueba {quienAprueba(montoBs, doc?.origen ?? null, cargo)}</b> en la propuesta del día
            (usted no, porque lo registra). La deuda baja al marcarlo pagado.</p>
          <div className="erp-resumen-botones">
            <BotonEnviar texto={tipo === 'anticipo' ? 'Registrar anticipo' : 'Registrar pago'} disabled={lista.some((a) => a.tono === 'error')} />
            <Link href={volver} className="erp-cancelar">Cancelar</Link>
          </div>
        </aside>
      </div>
    </form>
  );
}
