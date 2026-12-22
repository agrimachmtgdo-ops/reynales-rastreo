import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { randomUUID } from 'node:crypto';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { fechaCorta, monto, type Moneda } from '@/lib/tesoreria';
import { ESTADO_PROPUESTA, MEDIOS_PAGO, firmasPropuesta, porMoneda, type EstadoPropuesta } from '@/lib/pagos';
import PestanasFinanzas from '../../Pestanas';
import { anularPropuesta, firmarPropuesta, pagarPropuesta } from '../acciones';

export const dynamic = 'force-dynamic';

interface Propuesta {
  id: string; numero: string; semana: string; fecha_pago: string; nota: string | null; estado: EstadoPropuesta; total_bs: number;
  firmas_requeridas: number; requiere_propietario: boolean; preparada_por: string | null; motivo_anulacion: string | null;
}
interface Linea {
  id: string; documento: string; numero_proveedor: string | null; tercero_id: string; tercero: string; destino: string; moneda: Moneda;
  monto: number; monto_bs: number; vence_el: string; estado_documento: string; cuenta: string | null; cuenta_cambio: boolean;
  bancarizar: boolean; pago: string | null; pago_estado: string | null;
}
interface Firma { usuario: string | null; propietario: boolean; firmada_en: string; anulada_en: string | null; motivo: string | null }
interface Cuenta { id: string; banco: string; moneda: Moneda; ultimos4: string | null; clase: string }

/** Finanzas › Pagos › una propuesta: firmar, pagar por cuenta, anular (F4). */
export default async function PaginaPropuesta({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string; error?: string }>;
}) {
  const { id } = await params;
  const sp = await searchParams;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Pagos</h1><p>Los pagos los ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const { data: p0, error: ep } = await supabase.from('propuestas_pago').select('*').eq('id', id).maybeSingle();
  if (ep) return <><AvisoLectura /><section className="tarjeta"><h1>Pagos</h1><div className="mensaje-error">{mensajeLectura('esta información', ep)}</div></section></>;
  if (!p0) notFound();
  const p = { ...(p0 as Propuesta), total_bs: Number((p0 as Propuesta).total_bs) };
  const [lin, fir, cta, yo] = await Promise.all([
    supabase.rpc('fin_propuesta_lineas', { p_id: id }),
    supabase.rpc('fin_propuesta_firmas', { p_id: id }),
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4, clase').eq('activa', true).order('clase').order('banco'),
    supabase.auth.getUser(),
  ]);
  const lineas = ((lin.data ?? []) as Linea[]).map((l) => ({ ...l, monto: Number(l.monto), monto_bs: Number(l.monto_bs) }));
  const firmas = (fir.data ?? []) as Firma[];
  const vigentes = firmas.filter((f) => !f.anulada_en);
  const anuladas = firmas.filter((f) => f.anulada_en);
  const cuentas = (cta.data ?? []) as Cuenta[];
  const pendientes = lineas.filter((l) => !l.pago);
  const porPagar = porMoneda(pendientes, (l) => l.monto);
  const monedas = new Set(pendientes.map((l) => l.moneda));
  const esMia = p.preparada_por === yo.data.user?.id;
  const abierta = p.estado === 'por_firmar' || p.estado === 'firmada';
  const cambios = lineas.filter((l) => l.cuenta_cambio);
  const quien = firmasPropuesta(p.total_bs);

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo"><Link href="/finanzas/pagos">Finanzas · Pagos</Link></p>
          <h1>Propuesta {p.numero}</h1>
          <p className="ayuda">Pago previsto el {fechaCorta(p.fecha_pago)} · {ESTADO_PROPUESTA[p.estado]}{p.nota ? ` · ${p.nota}` : ''}</p>
        </div>
      </div>
      <PestanasFinanzas activa="pagos" />
      {sp.ok && <div className="teso-aviso" role="status">{sp.ok}</div>}
      {sp.error && <div className="mensaje-error" role="alert">{sp.error}</div>}
      {p.estado === 'anulada' && <div className="mensaje-error">Anulada: {p.motivo_anulacion}</div>}
      {cambios.length > 0 && abierta && <div className="mensaje-error">Cambió la cuenta bancaria de {[...new Set(cambios.map((c) => c.tercero))].join(', ')}: vuelva a cargar la página antes de firmar.</div>}

      <section className="cxp-tarjetas" aria-label="Resumen">
        <div className="tarjeta cxp-cifra"><span className="ayuda">Total en Bs</span><strong>{monto(p.total_bs, 'BOB')}</strong><span className="ayuda">{lineas.length} cuotas · {new Set(lineas.map((l) => l.tercero_id)).size} terceros</span></div>
        <div className="tarjeta cxp-cifra"><span className="ayuda">Firmas</span><strong>{vigentes.length} de {p.firmas_requeridas}</strong><span className="ayuda">{quien.texto}</span></div>
        {porPagar.map((t) => (
          <div key={t.moneda} className="tarjeta cxp-cifra"><span className="ayuda">Falta pagar ({t.moneda === 'USD' ? 'USD' : 'Bs'})</span><strong className="cxp-cifra-oro">{monto(t.monto, t.moneda)}</strong><span className="ayuda">{pendientes.filter((l) => l.moneda === t.moneda).length} cuotas</span></div>
        ))}
      </section>

      <section className="tarjeta teso-tabla-tarjeta">
        <div className="teso-tabla-cabeza"><h2>Qué se paga</h2></div>
        <div className="tabla-desplazable">
          <table className="teso-tabla">
            <thead><tr><th>Tercero</th><th>Documento</th><th>Vence</th><th>A la cuenta</th><th className="num">Monto</th><th>Aviso</th><th>Pago</th></tr></thead>
            <tbody>
              {lineas.map((l) => (
                <tr key={l.id}>
                  <td>{l.destino === 'retencion' ? `Retención de ${l.tercero}` : <Link href={`/finanzas/terceros/${l.tercero_id}`}>{l.tercero}</Link>}</td>
                  <td>{l.documento}{l.numero_proveedor ? ` · ${l.numero_proveedor}` : ''}</td>
                  <td>{fechaCorta(l.vence_el)}</td>
                  <td>{l.cuenta ?? <span className="ayuda">Sin cuenta: no se transfiere</span>}{l.cuenta_cambio && <strong> · cambió</strong>}</td>
                  <td className="num">{monto(l.monto, l.moneda)}</td>
                  <td className="ayuda">{[l.estado_documento === 'por_aprobar' ? 'Se aprueba con la firma' : null, l.bancarizar ? 'Por banco' : null].filter(Boolean).join(' · ')}</td>
                  <td>{l.pago ? `${l.pago}${l.pago_estado === 'anulado' ? ' (anulado)' : ''}` : '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      <section className="tarjeta teso-panel">
        <h2>Firmas</h2>
        {vigentes.length === 0 && <p className="ayuda">Todavía nadie firmó.</p>}
        <ul>
          {vigentes.map((f, i) => <li key={`v${i}`}>{f.usuario ?? 'Usuario'}{f.propietario ? ' (propietario)' : ''} · {fechaCorta(f.firmada_en.slice(0, 10))}</li>)}
          {anuladas.map((f, i) => <li key={`a${i}`} className="ayuda">Anulada: {f.usuario ?? 'Usuario'} · {f.motivo}</li>)}
        </ul>
        {p.estado === 'por_firmar' && (esMia
          ? <p className="ayuda">Usted armó esta propuesta: la firma otra persona.</p>
          : <form action={firmarPropuesta} className="teso-form-linea"><input type="hidden" name="id" value={p.id} /><button className="boton">Firmar la propuesta</button></form>)}
      </section>

      {p.estado === 'firmada' && pendientes.length > 0 && (
        <section className="tarjeta teso-panel">
          <h2>Pagar</h2>
          <p className="ayuda">Se paga lo que falta en la moneda de la cuenta elegida. Cada proveedor queda como un pago de Por pagar, «Por revisar» en el libro hasta que otra persona lo vea en el banco.</p>
          <form action={pagarPropuesta} className="teso-form teso-form-2">
            <input type="hidden" name="id" value={p.id} />
            <input type="hidden" name="clave" value={randomUUID()} />
            <label>Cuenta de salida
              <select name="cuenta_id" required>
                {cuentas.filter((c) => monedas.has(c.moneda)).map((c) => (
                  <option key={c.id} value={c.id}>{c.banco}{c.ultimos4 ? ` ••••${c.ultimos4}` : ''} ({c.moneda})</option>
                ))}
              </select>
            </label>
            <label>Medio
              <select name="medio" defaultValue="transferencia">
                {Object.entries(MEDIOS_PAGO).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
              </select>
            </label>
            <label>Fecha del pago<input type="date" name="fecha" defaultValue={hoyLaPaz()} max={hoyLaPaz()} required /></label>
            <label>Referencia<input name="referencia" maxLength={120} placeholder="N.º de operación o cheque" /></label>
            <div className="teso-ancho"><button className="boton">Registrar el pago</button></div>
          </form>
        </section>
      )}

      {abierta && (
        <section className="tarjeta teso-panel">
          <h2>{lineas.some((l) => l.pago) ? 'Cerrar sin pagar el resto' : 'Anular la propuesta'}</h2>
          <p className="ayuda">Las cuotas sin pagar quedan libres para otra propuesta. Lo ya pagado queda como está.</p>
          <form action={anularPropuesta} className="teso-form-linea">
            <input type="hidden" name="id" value={p.id} />
            <input name="motivo" required maxLength={300} placeholder="Motivo" aria-label="Motivo" />
            <button className="boton secundario">Anular</button>
          </form>
        </section>
      )}
    </div>
    </>
  );
}
