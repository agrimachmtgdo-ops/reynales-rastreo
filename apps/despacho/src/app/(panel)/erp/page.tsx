import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { hoyLaPaz, kilos, leerYo, num } from '@/lib/erp';
import { ESTADOS_CARTERA, NOMBRE_MONEDA, conFiltros, filtrarCartera, totalCartera, volverSeguro, type Moneda } from '@/lib/carteras';
import { leerCarteraProveedores } from '@/lib/carterasServidor';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from './Pestanas';
import FiltrosCartera from './FiltrosCartera';
import { avisoVisto } from './acciones';

export const dynamic = 'force-dynamic';

const ORDEN: Moneda[] = ['BOB', 'USD'];

/**
 * Finanzas › Cuentas por pagar: la cartera consolidada de proveedores. Solo deuda reconocida en el libro; lo que todavía
 * no tiene precio o liquidación va aparte, con el enlace a la pantalla donde se resuelve. Los cargos del ERP están en
 * Usuarios y permisos.
 */
export default async function PaginaCuentasPorPagar({ searchParams }: {
  searchParams: Promise<{ ok?: string; error?: string; q?: string; moneda?: string; estado?: string; origen?: string }>;
}) {
  const { ok, error, q, moneda, estado, origen } = await searchParams;
  const filtros = { q, moneda, estado, origen };
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Cuentas por pagar" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.registra) return <><AvisoLectura /><SinAcceso titulo="Cuentas por pagar" /></>;
  await supabase.rpc('erp_soya_sincronizar');
  const hoy = hoyLaPaz();
  const [{ filas: todas, saldos }, avisos, sinTercero, fletes, estiba] = await Promise.all([
    leerCarteraProveedores(supabase, hoy),
    yo.cargo === 'gerente_general' ? supabase.rpc('erp_avisos_pendientes') : Promise.resolve({ data: [] }),
    supabase.rpc('erp_soya_sin_tercero'),
    supabase.rpc('erp_fletes_pendientes'),
    supabase.rpc('erp_estiba_pendientes'),
  ]);
  const filas = filtrarCartera(todas, filtros);
  const origenes = [...new Set(todas.flatMap((f) => f.origenes))].sort();
  const kgSinPrecio = saldos.reduce((a, s) => a + num(s.soya_kg_sin_precio), 0);
  const lotesSinPrecio = saldos.reduce((a, s) => a + num(s.soya_lotes_sin_precio), 0);
  const avisosLista = (avisos.data ?? []) as { id: string; texto: string; creado_en: string }[];
  const sinT = (sinTercero.data ?? []) as { proveedor: string; camiones: number; kilos: number }[];
  const viajes = (fletes.data ?? []) as unknown[];
  const cargas = (estiba.data ?? []) as { cuadrilla_id: string | null }[];
  const sinCuadrilla = cargas.filter((c) => !c.cuadrilla_id).length;
  const conFiltro = Object.values(filtros).some(Boolean);
  const volver = volverSeguro(conFiltros('/erp', filtros), '/erp');
  const corte = new Date().toLocaleString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false });

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Cuentas por pagar" ayuda={`Corte ${corte}`}>
        {yo.registra && <Link href={conFiltros('/erp/pagos', { nuevo: '1', volver })} className="boton erp-boton-link">Registrar pago</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>Es un solo libro por tercero. La deuda nace al recibir la compra, al aprobar el precio de un lote de soya o la liquidación de fletes y estiba, y baja cuando un pago se marca como pagado.</p>
        <p>Solo las compras tienen plazo: su deuda se reparte en vencido y por vencer. La soya, los fletes y la estiba van en «Sin fecha». El saldo ya descuenta los anticipos entregados; «Anticipo a favor» es lo entregado de más.</p>
        <p>«Registrar pago» abre el formulario único de Tesorería y vuelve a esta misma vista.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />
      <p className="mensaje-aviso" role="status"><strong>Cobertura incompleta.</strong> Con datos: soya, compras, fletes y estiba registrados en el ERP. Sin fuente: servicios que no se registran como compra. Que un proveedor no aparezca no significa que no se le deba.</p>

      {avisosLista.length > 0 && (
        <section className="erp-aviso espera" aria-label="Avisos de cuentas bancarias">
          <strong>Cambios de cuenta bancaria</strong>
          <ul className="erp-lista-simple">
            {avisosLista.map((a) => (
              <li key={a.id}>
                <span>{fechaCorta(a.creado_en)} · {a.texto}</span>
                <form action={avisoVisto}><input type="hidden" name="id" value={a.id} /><input type="hidden" name="volver" value="/erp" />
                  <button className="boton boton-chico secundario">Visto</button></form>
              </li>
            ))}
          </ul>
        </section>
      )}
      {sinT.length > 0 && (
        <div className="erp-aviso error" role="alert">
          Hay camiones de soya cerrados en báscula cuyo proveedor no está ligado a un tercero, y no entran a ningún lote:{' '}
          {sinT.map((s) => `${s.proveedor} (${s.camiones} camiones, ${kilos(num(s.kilos))})`).join('; ')}.
        </div>
      )}

      <FiltrosCartera accion="/erp" valores={filtros} buscar="Buscar proveedor" estados={ESTADOS_CARTERA} origenes={origenes} />

      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">{conFiltro ? 'Ningún proveedor coincide con el filtro.' : 'El libro no tiene deudas ni anticipos.'}</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla erp-cartera">
              <thead><tr><th>Proveedor</th><th>Origen</th><th className="num">Doc.</th><th className="num">Saldo</th><th className="num">Vencido</th><th className="num">Por vencer</th><th className="num">Sin fecha</th><th className="num">Anticipo a favor</th><th>Próximo</th></tr></thead>
              {ORDEN.filter((m) => filas.some((f) => f.moneda === m)).map((m) => {
                const t = totalCartera(filas, m);
                return (
                  <tbody key={m}>
                    <tr className="erp-cartera-moneda"><th colSpan={9} scope="rowgroup">{NOMBRE_MONEDA[m]}</th></tr>
                    {filas.filter((f) => f.moneda === m).map((f) => (
                      <tr key={f.tercero_id}>
                        <td><Link href={conFiltros(`/erp/proveedores/${f.tercero_id}`, filtros)}><strong>{f.nombre}</strong></Link></td>
                        <td>{f.origenes.join(', ') || '—'}</td>
                        <td className="num">{f.documentos}</td>
                        <td className="num"><strong>{monto(f.saldo, m)}</strong></td>
                        <td className={`num${f.vencido > 0 ? ' erp-vencido' : ''}`}>{monto(f.vencido, m)}</td>
                        <td className="num">{monto(f.porVencer, m)}</td>
                        <td className="num">{monto(f.sinFecha, m)}</td>
                        <td className="num">{monto(f.anticipo, m)}</td>
                        <td>{f.proximo ? fechaCorta(f.proximo) : f.saldo === 0 ? <span className="ayuda">Sin deuda</span> : f.sinFecha > 0 ? <span className="erp-falta">Falta fecha</span> : '—'}</td>
                      </tr>
                    ))}
                    <tr className="erp-cartera-total">
                      <td colSpan={2}>Total {m === 'USD' ? 'USD' : 'Bs'}</td><td className="num">{t.documentos}</td><td className="num">{monto(t.saldo, m)}</td><td className="num">{monto(t.vencido, m)}</td>
                      <td className="num">{monto(t.porVencer, m)}</td><td className="num">{monto(t.sinFecha, m)}</td><td className="num">{monto(t.anticipo, m)}</td>
                      <td>{t.terceros} {t.terceros === 1 ? 'tercero' : 'terceros'}</td>
                    </tr>
                  </tbody>
                );
              })}
            </table>
          </div>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Pendientes de precio o liquidación</h2><span className="ayuda">Todavía no son deuda aprobada.</span></div>
        <div className="erp-tabla-envoltura">
          <table className="erp-tabla">
            <tbody>
              <tr><td><strong>Soya sin precio</strong></td><td>{lotesSinPrecio} {lotesSinPrecio === 1 ? 'lote' : 'lotes'}, {kilos(kgSinPrecio)}</td><td>Compras y Acopio</td><td><Link href="/erp/soya">Ver soya por lote</Link></td></tr>
              <tr><td><strong>Viajes por liquidar</strong></td><td>{viajes.length} {viajes.length === 1 ? 'viaje cumplido' : 'viajes cumplidos'}</td><td>Logística</td><td><Link href="/erp/fletes">Ver liquidación de fletes</Link></td></tr>
              <tr><td><strong>Cargas de estiba</strong></td><td>{cargas.length - sinCuadrilla} por liquidar{sinCuadrilla > 0 ? ` y ${sinCuadrilla} sin cuadrilla` : ''}</td><td>Logística</td><td><Link href="/erp/estiba">Ver liquidación de estiba</Link></td></tr>
            </tbody>
          </table>
        </div>
      </section>
    </>
  );
}
