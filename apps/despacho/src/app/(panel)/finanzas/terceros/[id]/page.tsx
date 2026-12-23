import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor, hayLecturasFallidas } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { CLASE_PARTIDA, ROLES, desdePorDefecto, diasAtraso, leerEstadoCuenta, textoSaldo, type Moneda } from '@/lib/finanzas';
import PestanasFinanzas from '../../Pestanas';
import { guardarCuentaTercero } from '../../pagos/acciones';

export const dynamic = 'force-dynamic';

const fechaValida = (v: string | undefined) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);

interface PartidaAbierta {
  id: string; lado: 'cobrar' | 'pagar'; clase: string; documento: string | null; descripcion: string | null;
  fecha: string; vence_el: string | null; moneda: Moneda; monto: number; saldo: number; estado: string;
}

/** Finanzas › Terceros › ficha (F1): partidas abiertas y estado de cuenta de un tercero, con Excel. */
interface CuentaTercero {
  id: string; banco: string; numero: string; titular: string | null; moneda: Moneda; vigente: boolean;
  registrado_por: string | null; registrado_en: string; reemplazada_en: string | null;
}

export default async function PaginaTercero({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<{ desde?: string; hasta?: string; ok?: string; error?: string }>;
}) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tercero</h1><p>Los saldos de terceros los ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const hoy = hoyLaPaz();
  const hasta = fechaValida(sp.hasta) ?? hoy;
  const desde = fechaValida(sp.desde) ?? desdePorDefecto(hasta);
  const [ter, roles, abiertas, ec, cts] = await Promise.all([
    supabase.from('terceros').select('id, nombre, documento').eq('id', id).maybeSingle(),
    supabase.rpc('fin_tercero_roles', { p_tercero: id }),
    supabase.from('partidas').select('id, lado, clase, documento, descripcion, fecha, vence_el, moneda, monto, saldo, estado')
      .eq('tercero_id', id).in('estado', ['abierta', 'parcial']).order('vence_el', { ascending: true, nullsFirst: false }).order('fecha'),
    supabase.rpc('fin_estado_cuenta', { p_tercero: id, p_desde: desde, p_hasta: hasta }),
    supabase.rpc('fin_tercero_cuentas', { p_tercero: id }),
  ]);
  if (!ter.data) notFound();
  const t = ter.data as { id: string; nombre: string; documento: string | null };
  const partidas = ((abiertas.data ?? []) as PartidaAbierta[]).map((p) => ({ ...p, monto: Number(p.monto), saldo: Number(p.saldo) }));
  const movimientos = leerEstadoCuenta(ec.data);
  // F4: cuenta bancaria a la que se le paga (con historial). Si la migración de pagos falta, no se muestra.
  const cuentas = cts.error ? null : ((cts.data ?? []) as CuentaTercero[]);
  const vigente = cuentas?.find((c) => c.vigente) ?? null;
  const monedas = [...new Set([...partidas.map((p) => p.moneda), ...movimientos.map((m) => m.moneda)])].sort();
  const saldoMoneda = (m: Moneda) => Math.round(partidas.filter((p) => p.moneda === m)
    .reduce((a, p) => a + (p.lado === 'cobrar' ? p.saldo : -p.saldo), 0) * 100) / 100;

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo"><Link href="/finanzas/terceros">Finanzas · Terceros</Link></p>
          <h1>{t.nombre}</h1>
          <p className="ayuda">
            {t.documento ? `NIT / CI ${t.documento} · ` : ''}
            {((roles.data ?? []) as string[]).map((r) => ROLES[r] ?? r).join(', ') || 'Sin papel asignado'}
          </p>
        </div>
      </div>
      <PestanasFinanzas activa="terceros" />
      {(abiertas.error || ec.error) && <div className="mensaje-error">No se pudo leer todo el estado de cuenta. Vuelva a intentar.</div>}
      {sp.ok && <div className="teso-aviso" role="status">{sp.ok}</div>}
      {sp.error && <div className="mensaje-error" role="alert">{sp.error}</div>}

      <section className="cxp-tarjetas" aria-label="Saldo">
        {monedas.length === 0 && <div className="tarjeta cxp-cifra"><span className="ayuda">Saldo</span><strong>{hayLecturasFallidas() ? 'Sin comprobar' : 'Al día'}</strong><span className="ayuda">Sin deudas abiertas</span></div>}
        {(monedas as Moneda[]).map((m) => {
          const s = saldoMoneda(m);
          return (
            <div key={m} className="tarjeta cxp-cifra">
              <span className="ayuda">{textoSaldo(s)} ({m === 'USD' ? 'USD' : 'Bs'})</span>
              <strong className={s < 0 ? 'cxp-cifra-rojo' : undefined}>{monto(Math.abs(s), m)}</strong>
              <span className="ayuda">{partidas.filter((p) => p.moneda === m).length} partida(s) abierta(s)</span>
            </div>
          );
        })}
      </section>

      <section className="tarjeta teso-tabla-tarjeta">
        <div className="teso-tabla-cabeza"><h2>Deudas abiertas</h2><span className="ayuda">Lo que falta cobrar o pagar, documento por documento</span></div>
        {partidas.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No hay deudas abiertas con este tercero.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Documento</th><th>Tipo</th><th>Fecha</th><th>Vence</th><th className="num">Monto</th><th className="num">Falta</th></tr></thead>
              <tbody>
                {partidas.map((p) => {
                  const atraso = diasAtraso(p.vence_el, hoy);
                  return (
                    <tr key={p.id}>
                      <td><strong>{p.documento ?? '—'}</strong>{p.descripcion && <div className="ayuda">{p.descripcion}</div>}</td>
                      <td><span className={`teso-chip ${p.lado === 'cobrar' ? 'rol-proveedor' : 'rol-transportista'}`}>{p.lado === 'cobrar' ? 'Nos debe' : 'Le debemos'}</span> {CLASE_PARTIDA[p.clase] ?? p.clase}</td>
                      <td>{fechaCorta(p.fecha)}</td>
                      <td className={atraso > 0 ? 'cxp-vencido' : undefined}>{p.vence_el ? fechaCorta(p.vence_el) : '—'}{atraso > 0 && ` · ${atraso} d`}</td>
                      <td className="num">{monto(p.monto, p.moneda)}</td>
                      <td className="num"><strong>{monto(p.saldo, p.moneda)}</strong></td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="tarjeta teso-tabla-tarjeta">
        <div className="teso-tabla-cabeza">
          <h2>Estado de cuenta</h2>
          <form className="teso-buscar" action={`/finanzas/terceros/${id}`}>
            <label>Desde <input type="date" name="desde" defaultValue={desde} /></label>
            <label>Hasta <input type="date" name="hasta" defaultValue={hasta} /></label>
            <button type="submit" className="boton secundario">Ver</button>
            <a href={`/finanzas/terceros/${id}/exportar?desde=${desde}&hasta=${hasta}`}>Excel</a>
          </form>
        </div>
        {movimientos.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Sin movimientos en el período.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Fecha</th><th>Movimiento</th><th>Documento</th><th className="num">Debe</th><th className="num">Haber</th><th className="num">Saldo</th></tr></thead>
              <tbody>
                {movimientos.map((m, i) => (
                  <tr key={i} className={m.tipo === 'Saldo anterior' ? 'teso-grupo' : undefined}>
                    <td>{fechaCorta(m.fecha)}</td>
                    <td>{m.tipo}{m.detalle && <div className="ayuda">{m.detalle}</div>}</td>
                    <td>{m.documento ?? ''}</td>
                    <td className="num">{m.debe ? monto(m.debe, m.moneda) : ''}</td>
                    <td className="num">{m.haber ? monto(m.haber, m.moneda) : ''}</td>
                    <td className="num"><strong>{monto(m.saldo, m.moneda)}</strong></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        <p className="ayuda" style={{ padding: '8px 20px 16px' }}>Debe sube lo que el tercero nos debe; haber lo baja. Saldo positivo: nos debe; negativo: le debemos.</p>
      </section>

      {cuentas && (
        <section className="tarjeta teso-panel">
          <h2>Cuenta bancaria para pagarle</h2>
          {vigente
            ? <p><strong>{vigente.banco}</strong> · {vigente.numero} ({vigente.moneda}){vigente.titular ? ` · a nombre de ${vigente.titular}` : ''}<br />
                <span className="ayuda">Registrada el {fechaCorta(vigente.registrado_en.slice(0, 10))}{vigente.registrado_por ? ` por ${vigente.registrado_por}` : ''}</span></p>
            : <p className="ayuda">Sin cuenta registrada: no se le puede pagar por transferencia desde la propuesta semanal.</p>}
          <form action={guardarCuentaTercero} className="teso-form teso-form-2">
            <input type="hidden" name="tercero_id" value={t.id} />
            <label>Banco<input name="banco" required maxLength={80} defaultValue={vigente?.banco ?? ''} /></label>
            <label>Número de cuenta<input name="numero" required maxLength={40} defaultValue={vigente?.numero ?? ''} /></label>
            <label>A nombre de<input name="titular" maxLength={160} defaultValue={vigente?.titular ?? ''} /></label>
            <label>Moneda<select name="moneda" defaultValue={vigente?.moneda ?? 'BOB'}><option value="BOB">Bs</option><option value="USD">USD</option></select></label>
            <div className="teso-ancho">
              <p className="ayuda">Cambiar el banco o el número anula las firmas de las propuestas de pago abiertas con este tercero: hay que volver a firmar. Confirme el cambio con el proveedor por teléfono antes de guardarlo.</p>
              <button className="boton secundario">{vigente ? 'Guardar cambios' : 'Registrar la cuenta'}</button>
            </div>
          </form>
          {cuentas.filter((c) => !c.vigente).length > 0 && (
            <ul className="ayuda">
              {cuentas.filter((c) => !c.vigente).map((c) => <li key={c.id}>Antes: {c.banco} · {c.numero} ({c.moneda}), reemplazada el {fechaCorta((c.reemplazada_en ?? '').slice(0, 10))}</li>)}
            </ul>
          )}
        </section>
      )}
    </div>
    </>
  );
}
