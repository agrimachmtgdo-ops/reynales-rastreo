import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { completasRpc } from '@/lib/paginar';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { estadoPago, MEDIOS, hoyLaPaz, kilos, leerYo, num } from '@/lib/erp';
import { MONEDAS_CARTERA, ORIGEN_DEUDA, conFiltros, totalCartera, volverSeguro, type Moneda } from '@/lib/carteras';
import { leerCarteraProveedores } from '@/lib/carterasServidor';
import { Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import { Chip, tonoEstado } from '../../Controles';

export const dynamic = 'force-dynamic';

type Pago = { id: string; numero: number; tipo: string; tercero_id: string; origen_tipo: string | null; fecha: string; moneda: Moneda; monto: number; medio: string; nota: string | null; estado: string; cuenta: string | null; referencia: string | null };
type Mov = { id: string; fecha: string; concepto: string; moneda: Moneda; monto: number; saldo: number };

/** Finanzas › Cuentas por pagar › ficha del proveedor: sus documentos, sus pagos y anticipos, y su libro. Solo consulta. */
export default async function PaginaProveedor({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string; error?: string; q?: string; moneda?: string; estado?: string; origen?: string }>;
}) {
  const { id } = await params;
  const { ok, error, q, moneda, estado, origen } = await searchParams;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const filtros = { q, moneda, estado, origen };
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Proveedor" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.registra) return <><AvisoLectura /><SinAcceso titulo="Proveedor" /></>;
  const [{ filas, saldos, documentos }, pagosR, libroR, tercerosR] = await Promise.all([
    leerCarteraProveedores(supabase, hoyLaPaz()),
    completasRpc(supabase, 'erp_pagos_lista', { p_estado: null }), supabase.rpc('erp_libro_tercero', { p_tercero: id }), supabase.rpc('erp_terceros', { p_buscar: null }),
  ]);
  const tercero = ((tercerosR.data ?? []) as { id: string; nombre: string; documento: string | null }[]).find((t) => t.id === id);
  const saldo = saldos.find((s) => s.tercero_id === id);
  if (!tercero && !saldo) notFound();
  const hoy = hoyLaPaz();
  const suyas = filas.filter((f) => f.tercero_id === id);
  const docs = documentos.filter((d) => d.tercero_id === id).sort((a, b) => Number(b.saldo > 0) - Number(a.saldo > 0) || (b.fecha ?? '').localeCompare(a.fecha ?? ''));
  const pagos = ((pagosR.data ?? []) as Pago[]).filter((p) => p.tercero_id === id);
  const movs = (libroR.data ?? []) as Mov[];
  const cifra = (f: (t: ReturnType<typeof totalCartera>) => number) => MONEDAS_CARTERA.map((m) => [m, f(totalCartera(suyas, m))] as const)
    .filter(([, v]) => v !== 0).map(([m, v]) => monto(v, m)).join(' · ') || '0,00';
  const volver = volverSeguro(conFiltros(`/erp/proveedores/${id}`, filtros), '/erp');
  const pagar = (tipo?: string) => conFiltros('/erp/pagos', { nuevo: '1', tercero: id, tipo, moneda: suyas[0]?.moneda, volver });

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={tercero?.nombre ?? saldo?.nombre ?? 'Proveedor'} ayuda={<Link href={conFiltros('/erp', filtros)}>← Volver a la cartera</Link>}>
        {yo.registra && <Link href={pagar('anticipo')} className="boton secundario erp-boton-link">Registrar anticipo</Link>}
        {yo.registra && <Link href={pagar()} className="boton erp-boton-link">Registrar pago</Link>}
      </Encabezado>
      <Resultado ok={ok} error={error} />
      <p className="erp-corte">{tercero?.documento ? `NIT o CI ${tercero.documento}` : 'Falta el NIT o CI'} · <Link href={`/erp/terceros/${id}`}>Datos y cuenta bancaria</Link> · Las monedas no se suman.</p>
      <div className="erp-cifras">
        <div className="erp-cifra"><span>Saldo por pagar</span><strong>{cifra((t) => t.saldo)}</strong></div>
        <div className={`erp-cifra${suyas.some((f) => f.vencido > 0) ? ' alerta' : ''}`}><span>Vencido</span><strong>{cifra((t) => t.vencido)}</strong></div>
        <div className="erp-cifra"><span>Por vencer</span><strong>{cifra((t) => t.porVencer)}</strong><small>Sin fecha {cifra((t) => t.sinFecha)}</small></div>
        <div className="erp-cifra"><span>Anticipo a favor</span><strong>{cifra((t) => t.anticipo)}</strong></div>
        {num(saldo?.soya_kg_sin_precio) > 0 && <div className="erp-cifra"><span>Soya sin precio, no es deuda</span><strong>{kilos(num(saldo?.soya_kg_sin_precio))}</strong><small><Link href="/erp/soya">Ver lotes</Link></small></div>}
      </div>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Documentos por pagar</h2></div>
        {docs.length === 0 ? <p className="erp-vacio">Sin documentos que hayan creado deuda.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Documento</th><th>Origen</th><th>Fecha</th><th>Vence</th><th className="num">Importe</th><th className="num">Pagado</th><th className="num">Saldo</th><th>Situación</th></tr></thead>
              <tbody>
                {docs.map((d) => {
                  const tramite = pagos.find((p) => ['registrado', 'aprobado'].includes(p.estado) && p.origen_tipo === d.origen);
                  return (
                    <tr key={`${d.origen}-${d.id}`}>
                      <td><Link href={d.enlace}><strong>{d.titulo}</strong></Link></td>
                      <td>{ORIGEN_DEUDA[d.origen]}<span className="erp-secundario">{d.detalle}</span></td>
                      <td>{d.fecha ? fechaCorta(d.fecha) : '—'}</td>
                      <td className={d.vence && d.vence < hoy && d.saldo > 0 ? 'erp-vencido' : undefined}>{d.vence ? fechaCorta(d.vence) : '—'}</td>
                      <td className="num">{monto(d.importe, d.moneda)}</td><td className="num">{monto(d.pagado, d.moneda)}</td><td className="num"><strong>{monto(d.saldo, d.moneda)}</strong></td>
                      <td>{d.saldo <= 0 ? <Chip tono="ok">Pagado</Chip> : tramite ? <Chip tono="espera">{`${tramite.tipo === 'anticipo' ? 'A' : 'P'}-${tramite.numero} en trámite`}</Chip> : d.vence && d.vence < hoy ? <Chip tono="error">Vencido</Chip> : d.vence ? 'Por vencer' : <span className="erp-falta">Falta fecha</span>}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Pagos y anticipos</h2><span className="ayuda">Se registran, se aprueban y se pagan en <Link href="/erp/pagos">Tesorería</Link>.</span></div>
        {pagos.length === 0 ? <p className="erp-vacio">Sin pagos ni anticipos.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Concepto</th><th>Fecha</th><th className="num">Importe</th><th>Estado</th></tr></thead>
              <tbody>
                {pagos.map((p) => (
                  <tr key={p.id}>
                    <td><strong>{p.tipo === 'anticipo' ? 'A' : 'P'}-{p.numero}</strong></td>
                    <td>{p.tipo === 'anticipo' ? 'Anticipo' : 'Pago'} · {MEDIOS[p.medio] ?? p.medio}{p.nota ? <span className="erp-secundario">{p.nota}</span> : null}</td>
                    <td>{fechaCorta(p.fecha)}</td><td className="num">{monto(num(p.monto), p.moneda)}</td>
                    <td><Chip tono={tonoEstado(p.estado)}>{estadoPago(p.estado)}</Chip>{['registrado', 'aprobado'].includes(p.estado) ? <span className="erp-secundario">No descuenta hasta ejecutarse</span> : null}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Libro del tercero</h2><span className="ayuda">De aquí sale el saldo.</span></div>
        {movs.length === 0 ? <p className="erp-vacio">Sin movimientos.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Fecha</th><th>Concepto</th><th className="num">Debe la empresa</th><th className="num">Pagado o anticipado</th><th className="num">Saldo</th></tr></thead>
              <tbody>
                {movs.map((m) => (
                  <tr key={m.id}>
                    <td>{fechaCorta(m.fecha)}</td><td>{m.concepto}</td>
                    <td className="num">{num(m.monto) > 0 ? monto(num(m.monto), m.moneda) : ''}</td>
                    <td className="num">{num(m.monto) < 0 ? monto(-num(m.monto), m.moneda) : ''}</td>
                    <td className="num"><strong>{monto(num(m.saldo), m.moneda)}</strong></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </>
  );
}
