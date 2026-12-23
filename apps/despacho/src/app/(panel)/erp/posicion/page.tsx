import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { cambio, CLASES_FIRMA, avisoCobertura, kilos, leerYo, num, type CuentaPropia, type Moneda } from '@/lib/erp';
import { resumenRegularizacion, type AnticipoPendiente, type Regularizacion } from '@/lib/controlDocumental';
import { totalCartera } from '@/lib/carteras';
import { leerCarteraClientes, leerCarteraProveedores } from '@/lib/carterasServidor';
import { leerAprobaciones } from '@/lib/aprobacionesServidor';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip } from '../Controles';

export const dynamic = 'force-dynamic';

type Plazos = { vencido: number; periodo: number; despues: number; sin_fecha: number; a_favor?: number; anticipos_dados?: number };
type Posicion = {
  hoy: string; dias: number; hasta: string; tc: number | null; proximo_pago: string; dia_pagos: number | null;
  cuentas: { nombre: string; clase: string; moneda: Moneda; caja_chica: boolean; saldo: number }[];
  totales: { BOB: number; USD: number; total_bs: number };
  cobrar: Record<Moneda, Plazos>; pagar: Record<Moneda, Plazos>;
  flujo: { fecha: string; tipo: 'entrada' | 'salida'; concepto: string; moneda: Moneda; monto: number; enlace: string }[];
  cheques: { numero: number; cliente: string; cheque: string | null; banco: string | null; fecha: string | null; moneda: Moneda; importe: number }[];
  soya: { lotes: number; kg: number };
};

const MONEDAS: Moneda[] = ['BOB', 'USD'];

/** Finanzas › Resumen financiero (posición diaria): cuánto hay, cuánto entra y sale en los próximos 7 o 30 días, y con qué saldo se queda cada día. */
export default async function PaginaPosicion({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; dias?: string }> }) {
  const { ok, error, dias } = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: yoBase }, { data: crudo, error: eP }] = await Promise.all([
    supabase.rpc('erp_yo'), supabase.rpc('erp_posicion', { p_dias: dias === '30' ? 30 : 7 }),
  ]);
  if (!leerYo(yoBase).registra) return <><AvisoLectura /><SinAcceso titulo="Resumen financiero" /></>;
  if (eP && (eP.code === 'PGRST202' || eP.code === '42883')) return <><AvisoLectura /><FaltaMigracion error={eP} titulo="Resumen financiero" /></>;
  if (eP || !crudo) return <><AvisoLectura /><Encabezado titulo="Resumen financiero" /><Resultado error={eP ? detalleError(eP) : 'No se pudo leer la posición.'} /></>;
  const p = crudo as Posicion;
  const [ctas, concil, clientes, prov, firmas, porFacturar, reg, antic] = await Promise.all([
    supabase.rpc('erp_cuentas_propias'), supabase.rpc('erp_conciliaciones_lista'), leerCarteraClientes(supabase, p.hoy), leerCarteraProveedores(supabase, p.hoy),
    leerAprobaciones(supabase), supabase.rpc('erp_camiones_por_facturar'),
    supabase.rpc('erp_regularizacion_lista'), supabase.rpc('erp_anticipos_pendientes'),
  ]);
  const cobrar = { BOB: totalCartera(clientes, 'BOB'), USD: totalCartera(clientes, 'USD') };
  const pagar = { BOB: totalCartera(prov.filas, 'BOB'), USD: totalCartera(prov.filas, 'USD') };
  const docs = reg.error || antic.error ? null : resumenRegularizacion((reg.data ?? []) as Regularizacion[], (antic.data ?? []) as AnticipoPendiente[]);
  const importes = (x: [Moneda, number][]) => x.map(([m, v]) => monto(v, m)).join(' · ') || '—';
  const camiones = ((porFacturar.data ?? []) as unknown[]).length;
  const decidir = firmas.filter((f) => f.puedo_aprobar);
  const otras = firmas.length - decidir.length;
  const cobertura = ctas.error ? 'No se pudo comprobar si las cuentas tienen su saldo inicial aprobado.'
    : avisoCobertura((ctas.data ?? []) as CuentaPropia[], concil.error ? null : new Set(((concil.data ?? []) as { cuenta_id: string; cerrada_en: string | null }[]).filter((x) => x.cerrada_en).map((x) => x.cuenta_id)));

  // Saldo que va quedando día por día, por moneda (parte de lo que hay hoy en todas las cuentas).
  const corrido: Record<Moneda, number> = { BOB: num(p.totales.BOB), USD: num(p.totales.USD) };
  const filas = p.flujo.map((x) => {
    corrido[x.moneda] += x.tipo === 'entrada' ? num(x.monto) : -num(x.monto);
    return { ...x, saldo: corrido[x.moneda] };
  });
  const minimo = (m: Moneda) => Math.min(num(p.totales[m]), ...filas.filter((x) => x.moneda === m).map((x) => x.saldo));
  const entra = (m: Moneda) => filas.filter((x) => x.moneda === m && x.tipo === 'entrada').reduce((s, x) => s + num(x.monto), 0);
  const sale = (m: Moneda) => filas.filter((x) => x.moneda === m && x.tipo === 'salida').reduce((s, x) => s + num(x.monto), 0);
  const conMovimiento = MONEDAS.filter((m) => num(p.totales[m]) !== 0 || filas.some((x) => x.moneda === m));

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Resumen financiero" ayuda={`Hoy ${fechaCorta(p.hoy)}, con lo previsto hasta el ${fechaCorta(p.hasta)}.`}>
        <nav className="segmento-estado" aria-label="Período">
          <Link href="/erp/posicion" aria-current={p.dias === 7 ? 'page' : undefined}>7 días</Link>
          <Link href="/erp/posicion?dias=30" aria-current={p.dias === 30 ? 'page' : undefined}>30 días</Link>
        </nav>
      </Encabezado>
      <ComoFunciona>
        <p>Los saldos salen de lo registrado en cada cuenta. Entran las facturas que vencen en el período; salen los pagos aprobados en la fecha de su propuesta (o en el próximo día de pagos) y las compras recibidas que vencen.</p>
        <p>Lo vencido y lo que no tiene fecha se muestra aparte y no se suma al flujo. Los cheques en cartera ya están dentro de lo que nos deben: se listan aparte con su fecha de cobro. Los dólares se pasan a bolivianos al tipo de cambio de hoy, solo para el total.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />
      {cobertura && <p className="mensaje-aviso" role="status">{cobertura} La previsión parte de ese saldo.</p>}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tabla-envoltura">
          <table className="erp-tabla erp-tabla-resumen">
            <thead><tr><th>Concepto</th><th className="num">USD</th><th className="num">Bs</th><th className="num">Vencido USD</th><th className="num">Vencido Bs</th><th>Cobertura</th></tr></thead>
            <tbody>
              <tr><td><Link href="/erp/cuentas"><strong>Caja y bancos</strong></Link></td><td className="num"><strong>{monto(num(p.totales.USD), 'USD')}</strong></td><td className="num"><strong>{monto(num(p.totales.BOB), 'BOB')}</strong></td>
                <td className="num ayuda">No aplica</td><td className="num ayuda">No aplica</td><td className={cobertura ? 'erp-falta' : undefined}>{cobertura ? 'Incompleta: saldos sin comprobar' : 'Comprobada'}</td></tr>
              <tr><td><Link href="/erp/cobros"><strong>Cuentas por cobrar</strong></Link></td><td className="num"><strong>{monto(cobrar.USD.saldo, 'USD')}</strong></td><td className="num"><strong>{monto(cobrar.BOB.saldo, 'BOB')}</strong></td>
                <td className={`num${cobrar.USD.vencido > 0 ? ' erp-vencido' : ''}`}>{monto(cobrar.USD.vencido, 'USD')}</td><td className={`num${cobrar.BOB.vencido > 0 ? ' erp-vencido' : ''}`}>{monto(cobrar.BOB.vencido, 'BOB')}</td>
                <td className="erp-falta">Provisional{camiones > 0 ? `: ${camiones} ${camiones === 1 ? 'camión' : 'camiones'} sin factura` : ': regla de deuda por aprobar'}</td></tr>
              <tr><td><Link href="/erp"><strong>Cuentas por pagar</strong></Link></td><td className="num"><strong>{monto(pagar.USD.saldo, 'USD')}</strong></td><td className="num"><strong>{monto(pagar.BOB.saldo, 'BOB')}</strong></td>
                <td className={`num${pagar.USD.vencido > 0 ? ' erp-vencido' : ''}`}>{monto(pagar.USD.vencido, 'USD')}</td><td className={`num${pagar.BOB.vencido > 0 ? ' erp-vencido' : ''}`}>{monto(pagar.BOB.vencido, 'BOB')}</td>
                <td className="erp-falta">Incompleta: servicios sin fuente</td></tr>
            </tbody>
          </table>
        </div>
      </section>
      <p className="erp-corte">Las monedas no se suman. Los anticipos de clientes sin aplicar ({monto(cobrar.USD.anticipo, 'USD')} y {monto(cobrar.BOB.anticipo, 'BOB')}) no están descontados; los entregados a proveedores ya están en su saldo.</p>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Requieren una decisión</h2><Link href="/erp/firmas" className="ayuda">Ver aprobaciones</Link></div>
        {decidir.length === 0 ? <p className="erp-vacio">Nada espera su firma{otras > 0 ? `; ${otras} ${otras === 1 ? 'espera' : 'esperan'} la de otra persona` : ''}.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Asunto</th><th>Tercero</th><th className="num">Importe</th><th>Desde</th></tr></thead>
              <tbody>
                {decidir.slice(0, 8).map((f) => (
                  <tr key={`${f.clase}-${f.id}`}><td><Link href="/erp/firmas"><strong>{CLASES_FIRMA[f.clase] ?? f.clase}{f.numero ? ` ${f.numero}` : ''}</strong></Link></td><td>{f.tercero}</td>
                    <td className="num">{monto(num(f.monto), f.moneda)}</td><td>{fechaCorta(f.registrado_en)}</td></tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {docs && docs.abiertas + docs.anticipos > 0 ? (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Documentos de pagos por regularizar</h2><Link href="/erp/compras/regularizacion" className="ayuda">Ver regularización</Link></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Situación</th><th className="num">Cantidad</th><th className="num">Importe</th></tr></thead>
            <tbody>
              <tr><td>Pagos con documentación pendiente</td><td className="num">{docs.abiertas}</td><td className="num">{importes(docs.importe)}</td></tr>
              <tr><td>Fuera de plazo</td><td className={`num${docs.vencidas ? ' erp-vencido' : ''}`}>{docs.vencidas}</td><td className="num">{importes(docs.importeVencido)}</td></tr>
              <tr><td>Anticipos por aplicar o rendir</td><td className="num">{docs.anticipos}</td><td className="num">{importes(docs.importeAnticipos)}</td></tr>
            </tbody>
          </table></div>
        </section>
      ) : null}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Entran y salen en los próximos {p.dias} días</h2><span className="ayuda">Próximo día de pagos: {fechaCorta(p.proximo_pago)}{p.dia_pagos ? '' : ' (falta fijar el día)'}{p.tc ? ` · TC del día ${cambio(p.tc)}` : ''}</span></div>
        {conMovimiento.length > 0 && (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Moneda</th><th className="num">Hoy</th><th className="num">Entra</th><th className="num">Sale</th><th className="num">Al {fechaCorta(p.hasta)}</th><th className="num">Saldo más bajo</th></tr></thead>
              <tbody>
                {conMovimiento.map((m) => {
                  const bajo = minimo(m);
                  return (
                    <tr key={m}>
                      <td><strong>{m === 'USD' ? 'Dólares' : 'Bolivianos'}</strong></td>
                      <td className="num">{monto(num(p.totales[m]), m)}</td>
                      <td className="num">{monto(entra(m), m)}</td>
                      <td className="num">{monto(sale(m), m)}</td>
                      <td className="num"><strong>{monto(num(p.totales[m]) + entra(m) - sale(m), m)}</strong></td>
                      <td className="num">{bajo < 0 ? <Chip tono="error">{monto(bajo, m)}</Chip> : monto(bajo, m)}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
        {filas.length === 0 ? <p className="erp-vacio">No hay entradas ni salidas previstas en estos {p.dias} días.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Fecha</th><th>Concepto</th><th className="num">Entra</th><th className="num">Sale</th><th className="num">Queda</th></tr></thead>
              <tbody>
                {filas.map((x, i) => (
                  <tr key={i}>
                    <td>{fechaCorta(x.fecha)}</td>
                    <td><Link href={x.enlace}>{x.concepto}</Link></td>
                    <td className="num">{x.tipo === 'entrada' ? monto(num(x.monto), x.moneda) : ''}</td>
                    <td className="num">{x.tipo === 'salida' ? monto(num(x.monto), x.moneda) : ''}</td>
                    <td className="num">{x.saldo < 0 ? <Chip tono="error">{monto(x.saldo, x.moneda)}</Chip> : monto(x.saldo, x.moneda)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Por plazo de vencimiento</h2></div>
        <div className="erp-tabla-envoltura">
          <table className="erp-tabla">
            <thead><tr><th></th><th className="num">Vencido</th><th className="num">En {p.dias} días</th><th className="num">Después</th><th className="num">Sin fecha</th><th className="num">A cuenta</th></tr></thead>
            <tbody>
              {MONEDAS.map((m) => {
                const c = p.cobrar[m];
                return (
                  <tr key={`c-${m}`}>
                    <td><Link href="/erp/cobros"><strong>Nos deben · {m}</strong></Link></td>
                    <td className="num">{num(c.vencido) > 0 ? <Chip tono="error">{monto(num(c.vencido), m)}</Chip> : monto(0, m)}</td>
                    <td className="num">{monto(num(c.periodo), m)}</td>
                    <td className="num">{monto(num(c.despues), m)}</td>
                    <td className="num">{monto(num(c.sin_fecha), m)}</td>
                    <td className="num">{monto(num(c.a_favor), m)}<span className="erp-secundario">anticipos de clientes</span></td>
                  </tr>
                );
              })}
              {MONEDAS.map((m) => {
                const d = p.pagar[m];
                return (
                  <tr key={`p-${m}`}>
                    <td><Link href="/erp"><strong>Debemos · {m}</strong></Link></td>
                    <td className="num">{num(d.vencido) > 0 ? <Chip tono="error">{monto(num(d.vencido), m)}</Chip> : monto(0, m)}</td>
                    <td className="num">{monto(num(d.periodo), m)}</td>
                    <td className="num">{monto(num(d.despues), m)}</td>
                    <td className="num">{monto(num(d.sin_fecha), m)}<span className="erp-secundario">soya, fletes, estiba</span></td>
                    <td className="num">{monto(num(d.anticipos_dados), m)}<span className="erp-secundario">anticipos dados</span></td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Saldo de cada cuenta</h2><Link href="/erp/cuentas" className="ayuda">Ver movimientos</Link></div>
        {p.cuentas.length === 0 ? <p className="erp-vacio">Todavía no hay cuentas de la empresa registradas.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Cuenta</th><th>Tipo</th><th className="num">Saldo</th></tr></thead>
              <tbody>
                {p.cuentas.map((c, i) => (
                  <tr key={i}>
                    <td><strong>{c.nombre}</strong></td>
                    <td>{c.clase === 'banco' ? 'Banco' : c.caja_chica ? 'Caja chica' : 'Caja'} · {c.moneda}</td>
                    <td className="num">{num(c.saldo) < 0 ? <Chip tono="error">{monto(num(c.saldo), c.moneda)}</Chip> : monto(num(c.saldo), c.moneda)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {p.cheques.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Cheques en cartera</h2></div>
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Cobro</th><th>Cliente</th><th>Cheque</th><th>Fecha de cobro</th><th className="num">Importe</th></tr></thead>
              <tbody>
                {p.cheques.map((k) => (
                  <tr key={k.numero}>
                    <td><Link href="/erp/tesoreria/cobros?estado=en_cartera">Cobro {k.numero}</Link></td>
                    <td>{k.cliente}</td>
                    <td>{[k.cheque, k.banco].filter(Boolean).join(' · ') || '—'}</td>
                    <td>{k.fecha && k.fecha < p.hoy ? <Chip tono="espera">{fechaCorta(k.fecha)}</Chip> : fechaCorta(k.fecha)}</td>
                    <td className="num">{monto(num(k.importe), k.moneda)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}

      {num(p.soya.lotes) > 0 && (
        <div className="erp-aviso" role="status">
          {num(p.soya.lotes)} {num(p.soya.lotes) === 1 ? 'lote' : 'lotes'} de soya sin precio aprobado ({kilos(num(p.soya.kg))}): serán deuda cuando se apruebe el precio. <Link href="/erp/soya">Ver lotes</Link>
        </div>
      )}
    </>
  );
}
