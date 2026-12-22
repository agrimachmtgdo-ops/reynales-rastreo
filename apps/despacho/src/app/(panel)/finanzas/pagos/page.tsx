import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADO_PROPUESTA, leerPagables, porMoneda, semanaDe, type EstadoPropuesta } from '@/lib/pagos';
import PestanasFinanzas from '../Pestanas';
import { crearPropuesta } from './acciones';

export const dynamic = 'force-dynamic';

interface Propuesta {
  id: string; numero: string; semana: string; fecha_pago: string; estado: EstadoPropuesta; total_bs: number; lineas: number;
  terceros: number; pagadas: number; firmas_requeridas: number; firmas: number; firmas_anuladas: number; preparada_por: string | null;
}

/** Finanzas › Pagos (F4): la propuesta de pagos de la semana. Se arma, la firma otra persona y se paga. */
export default async function PaginaPagos({ searchParams }: { searchParams: Promise<{ hasta?: string; ok?: string; error?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Pagos</h1><p>Los pagos los ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const hoy = hoyLaPaz();
  const { domingo } = semanaDe(hoy);
  const hasta = sp.hasta && /^\d{4}-\d{2}-\d{2}$/.test(sp.hasta) ? sp.hasta : domingo;
  const [pg, pr] = await Promise.all([supabase.rpc('fin_pagables', { p_hasta: hasta }), supabase.rpc('fin_propuestas', { p_estado: null })]);
  if (pg.error || pr.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Pagos</h1><div className="mensaje-error">{mensajeLectura('esta información', pg.error ?? pr.error)}</div></section></>;
  }
  const pagables = leerPagables(pg.data);
  const libres = pagables.filter((p) => !p.en_propuesta);
  const propuestas = ((pr.data ?? []) as Propuesta[]).map((p) => ({ ...p, total_bs: Number(p.total_bs) }));
  const abiertas = propuestas.filter((p) => p.estado === 'por_firmar' || p.estado === 'firmada');
  const totalLibre = porMoneda(libres, (p) => p.saldo);

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Finanzas · Pagos</p>
          <h1>Propuesta de pagos de la semana</h1>
          <p className="ayuda">Una vez por semana se arma la lista de lo que se paga, la firma otra persona (gerencia desde Bs 20.000, el propietario desde Bs 100.000) y se paga. Si cambia la cuenta bancaria de un proveedor, la firma se anula.</p>
        </div>
      </div>
      <PestanasFinanzas activa="pagos" />
      {sp.ok && <div className="teso-aviso" role="status">{sp.ok}</div>}
      {sp.error && <div className="mensaje-error" role="alert">{sp.error}</div>}

      <section className="cxp-tarjetas" aria-label="Resumen">
        {totalLibre.map((t) => (
          <div key={t.moneda} className="tarjeta cxp-cifra"><span className="ayuda">Vence hasta el {fechaCorta(hasta)} sin propuesta ({t.moneda === 'USD' ? 'USD' : 'Bs'})</span>
            <strong className="cxp-cifra-oro">{monto(t.monto, t.moneda)}</strong><span className="ayuda">{libres.filter((l) => l.moneda === t.moneda).length} cuotas</span></div>
        ))}
        {abiertas.map((p) => (
          <div key={p.id} className="tarjeta cxp-cifra"><span className="ayuda">{p.numero} · {ESTADO_PROPUESTA[p.estado]}</span>
            <strong>{monto(p.total_bs, 'BOB')}</strong><span className="ayuda"><Link href={`/finanzas/pagos/${p.id}`}>{p.estado === 'por_firmar' ? `Firmas ${p.firmas} de ${p.firmas_requeridas}` : `${p.pagadas} de ${p.lineas} pagadas`}</Link></span></div>
        ))}
        {totalLibre.length === 0 && abiertas.length === 0 && <div className="tarjeta cxp-cifra"><span className="ayuda">Esta semana</span><strong>Nada por pagar</strong><span className="ayuda">hasta el {fechaCorta(hasta)}</span></div>}
      </section>

      <section className="tarjeta teso-tabla-tarjeta">
        <div className="teso-tabla-cabeza">
          <h2>Armar la propuesta · vence hasta el {fechaCorta(hasta)}</h2>
          <form className="teso-form-linea" method="get"><label>Hasta <input type="date" name="hasta" defaultValue={hasta} /></label><button className="boton secundario">Ver</button></form>
        </div>
        {libres.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No hay cuotas de Por pagar sin propuesta hasta esa fecha.</p> : (
          <form action={crearPropuesta}>
            <div className="tabla-desplazable">
              <table className="teso-tabla">
                <thead><tr><th>Pagar</th><th>Vence</th><th>Tercero</th><th>Documento</th><th>Cuenta</th><th className="num">Saldo</th><th>Aviso</th></tr></thead>
                <tbody>
                  {libres.map((p) => (
                    <tr key={p.cuota_id}>
                      <td><input type="checkbox" name="cuota" value={p.cuota_id} defaultChecked aria-label={`Pagar ${p.documento}`} /></td>
                      <td className={p.vence_el < hoy ? 'cxp-vencido' : undefined}>{fechaCorta(p.vence_el)}</td>
                      <td>{p.destino === 'retencion' ? `Retención de ${p.tercero}` : <Link href={`/finanzas/terceros/${p.tercero_id}`}>{p.tercero}</Link>}</td>
                      <td>{p.documento}{p.numero_proveedor ? ` · ${p.numero_proveedor}` : ''}</td>
                      <td>{p.cuenta ?? <span className="ayuda">Sin cuenta registrada</span>}</td>
                      <td className="num">{monto(p.saldo, p.moneda)}</td>
                      <td className="ayuda">{[p.estado_documento === 'por_aprobar' ? 'Se aprueba con la firma' : null, p.requiere_bancarizar ? 'Por banco' : null].filter(Boolean).join(' · ')}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <div className="teso-form teso-form-2" style={{ padding: '16px 20px' }}>
              <label>Fecha de pago<input type="date" name="fecha_pago" defaultValue={hoy} required /></label>
              <label>Nota<input name="nota" maxLength={300} placeholder="Opcional" /></label>
              <div className="teso-ancho"><button className="boton">Armar la propuesta con lo marcado</button></div>
            </div>
          </form>
        )}
        {pagables.length > libres.length && <p className="ayuda" style={{ padding: '0 20px 16px' }}>{pagables.length - libres.length} cuota(s) ya están en una propuesta abierta.</p>}
      </section>

      <section className="tarjeta teso-tabla-tarjeta">
        <div className="teso-tabla-cabeza"><h2>Propuestas · {propuestas.length}</h2></div>
        {propuestas.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Todavía no se armó ninguna propuesta.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Número</th><th>Pago</th><th>Estado</th><th className="num">Total Bs</th><th className="num">Terceros</th><th>Firmas</th><th>Armó</th></tr></thead>
              <tbody>
                {propuestas.map((p) => (
                  <tr key={p.id}>
                    <td><Link href={`/finanzas/pagos/${p.id}`}>{p.numero}</Link></td>
                    <td>{fechaCorta(p.fecha_pago)}</td>
                    <td>{ESTADO_PROPUESTA[p.estado]}</td>
                    <td className="num">{monto(p.total_bs, 'BOB')}</td>
                    <td className="num">{p.terceros}</td>
                    <td>{p.firmas} de {p.firmas_requeridas}{p.firmas_anuladas ? ` · ${p.firmas_anuladas} anulada(s)` : ''}</td>
                    <td>{p.preparada_por ?? '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
    </>
  );
}
