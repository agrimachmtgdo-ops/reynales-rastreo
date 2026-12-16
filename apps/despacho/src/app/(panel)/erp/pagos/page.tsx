import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, MEDIOS, leerYo, nombreCuenta, num, type CuentaPropia } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, Menu, tonoEstado } from '../Controles';
import Confirmar from '../Confirmar';
import CifraViva from '../CifraViva';
import { BotonesResumen, Fila, NotaFirma, PaginaFormulario, Seccion, Segmentado } from '../Formulario';
import SelectTercero from '../SelectTercero';
import { anularPago, marcarPagado, marcarUrgente, registrarPago } from '../acciones';

export const dynamic = 'force-dynamic';

type Pago = {
  id: string; numero: number; tipo: string; tercero: string; beneficiario: string; origen_tipo: string | null; fecha: string;
  moneda: 'BOB' | 'USD'; monto: number; medio: string; nota: string | null; estado: string; registrado_por: string;
  aprobado_por: string | null; cuenta: string | null; referencia: string | null; motivo: string | null; puedo_aprobar: boolean; puedo_pagar: boolean;
};
type Origen = { valor: string; texto: string };
type Fase3 = { id: string; urgente: boolean; urgente_motivo: string | null; propuesta_id: string | null; propuesta_numero: number | null; propuesta_estado: string | null; cuenta_salida: string | null; firmable: boolean };

const FILTROS = [['', 'Todos'], ['registrado', 'Por aprobar'], ['aprobado', 'Por pagar'], ['pagado', 'Pagados']] as const;
const ORIGEN: Record<string, string> = { soya: 'Soya', compra: 'Compra', flete: 'Fletes', estiba: 'Estiba' };

/** ERP › Anticipos y pagos: se registran, se aprueban en dos niveles y solo al marcarse pagados bajan la deuda. */
export default async function PaginaPagos({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; estado?: string; nuevo?: string }> }) {
  const { ok, error, estado, nuevo } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <FaltaMigracion titulo="Anticipos y pagos" />;
  const yo = leerYo(yoCrudo);
  if (!yo.acceso) return <SinAcceso titulo="Anticipos y pagos" />;
  const registra = yo.registra || yo.fletes;
  const [{ data }, ters, lotes, compras, fletes, estiba, f3, ctas] = await Promise.all([
    supabase.rpc('erp_pagos_lista', { p_estado: estado || null }),
    registra ? supabase.rpc('erp_terceros', { p_buscar: null }) : Promise.resolve({ data: [] }),
    registra ? supabase.rpc('erp_soya_lotes') : Promise.resolve({ data: [] }),
    registra ? supabase.rpc('erp_compras_lista', { p_estado: 'recibida' }) : Promise.resolve({ data: [] }),
    registra ? supabase.rpc('erp_fletes_lista') : Promise.resolve({ data: [] }),
    yo.registra ? supabase.rpc('erp_estiba_lista') : Promise.resolve({ data: [] }),
    supabase.rpc('erp_pagos_fase3'),
    yo.paga ? supabase.rpc('erp_cuentas_propias') : Promise.resolve({ data: [] }),
  ]);
  const pagos = (data ?? []) as Pago[];
  // Fase 3: urgente, propuesta y cuenta de salida. Sin su migración, la pantalla sigue como en la fase 1.
  const fase3 = !f3.error;
  const extra = new Map(((f3.data ?? []) as Fase3[]).map((x) => [x.id, x]));
  const cuentas = ((ctas.data ?? []) as CuentaPropia[]).filter((c) => c.activa && c.fondo_fijo === null);
  type Doc = { id: string; numero: number; estado: string; proveedor?: string; transportista?: string; cuadrilla?: string; moneda?: string; monto?: number; total?: number };
  const origenes: Origen[] = [
    ...((lotes.data ?? []) as Doc[]).filter((d) => d.estado === 'aprobado').map((d) => ({ valor: `soya|${d.id}`, texto: `Soya L-${d.numero} · ${d.proveedor} · ${monto(num(d.monto), (d.moneda ?? 'BOB') as 'BOB')}` })),
    ...((compras.data ?? []) as Doc[]).map((d) => ({ valor: `compra|${d.id}`, texto: `Compra ${d.numero} · ${d.proveedor} · ${monto(num(d.total), (d.moneda ?? 'BOB') as 'BOB')}` })),
    ...((fletes.data ?? []) as Doc[]).filter((d) => d.estado === 'aprobada').map((d) => ({ valor: `flete|${d.id}`, texto: `Fletes F-${d.numero} · ${d.transportista} · ${monto(num(d.total), 'BOB')}` })),
    ...((estiba.data ?? []) as Doc[]).filter((d) => d.estado === 'aprobada').map((d) => ({ valor: `estiba|${d.id}`, texto: `Estiba E-${d.numero} · ${d.cuadrilla} · ${monto(num(d.total), 'BOB')}` })),
  ];
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });

  const terceros = (ters.data ?? []) as never[];

  if (nuevo === '1' && registra) {
    return (
      <PaginaFormulario volver="/erp/pagos" origen="Pagos y anticipos" titulo="Registrar pago o anticipo" action={registrarPago}
        ayuda="Un anticipo deja saldo a favor; un pago no puede pasar lo que se debe. Baja la deuda solo cuando se marca como pagado."
        resumen={<>
          <h2>Monto</h2>
          <CifraViva modo="campo" campo="monto" campoMoneda="moneda" grande />
          <Fila k="Estado al registrar" v="Por aprobar" />
          <Fila k="Desde Bs 50.000" v="Solo por banco" />
          <NotaFirma>Hasta Bs 20.000 aprueba el jefe adm. financiero; desde Bs 20.000, el Gerente General. Nadie aprueba lo que registró.</NotaFirma>
          <BotonesResumen texto="Registrar" volver="/erp/pagos" />
        </>}>
        <input type="hidden" name="volver" value="/erp/pagos" />
        <Seccion n={1} titulo="A quién">
          <div className="erp-rejilla">
            <div className="ancho"><Segmentado nombre="tipo" etiqueta="Tipo" opciones={[['pago', 'Pago de deuda'], ['anticipo', 'Anticipo']]} valor="pago" /></div>
            <div className="erp-campo"><SelectTercero terceros={terceros} etiqueta="Proveedor, transportista o cuadrilla" /></div>
            <div className="erp-campo"><SelectTercero terceros={terceros} nombre="beneficiario" etiqueta="Se entrega a (si es otro, p. ej. el chofer)" rol="chofer" requerido={false} /></div>
            <label className="erp-campo ancho">Aplicar a <span className="erp-obligatorio">opcional</span>
              <select name="origen" defaultValue="">
                <option value="">Sin documento (a cuenta)</option>
                {origenes.map((o) => <option key={o.valor} value={o.valor}>{o.texto}</option>)}
              </select>
              <small>Lote de soya aprobado, compra recibida o liquidación de fletes o estiba aprobada.</small>
            </label>
          </div>
        </Seccion>
        <Seccion n={2} titulo="Monto y medio">
          <div className="erp-rejilla">
            <Segmentado nombre="moneda" etiqueta="Moneda" opciones={[['BOB', 'Bolivianos'], ['USD', 'Dólares']]} valor="BOB" />
            <label className="erp-campo">Monto<input name="monto" required inputMode="decimal" placeholder="0,00" /></label>
            <label className="erp-campo">Medio<select name="medio">{Object.entries(MEDIOS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
            <label className="erp-campo">Fecha<input type="date" name="fecha" defaultValue={hoy} required /></label>
            <label className="erp-campo ancho">Nota <span className="erp-obligatorio">opcional</span><textarea name="nota" maxLength={300} rows={2} /></label>
          </div>
        </Seccion>
      </PaginaFormulario>
    );
  }

  return (
    <>
      <Encabezado titulo="Pagos y anticipos" ayuda="Se registran, se aprueban y bajan la deuda solo cuando se marcan como pagados.">
        {registra && <Link href="/erp/pagos?nuevo=1" className="boton erp-boton-link">Registrar pago</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>Un anticipo deja saldo a favor; un pago no puede pasar lo que se debe. Hasta Bs 20.000 aprueba el Jefe administrativo financiero; desde Bs 20.000, el Gerente General. Nadie aprueba lo que registró.</p>
        <p>Los pagos se firman en la <Link href="/erp/propuestas">propuesta del día de pagos</Link>. El que no puede esperar se marca como urgente, con su motivo, y lleva las mismas firmas.</p>
        <p>Desde Bs 50.000 se paga por banco. El pago lo hacen el Gerente General o el Jefe administrativo financiero: eligen la cuenta de la que sale el dinero y anotan la referencia.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      <div className="erp-filtros">
        <nav className="segmento-estado" aria-label="Filtrar por estado">
          {FILTROS.map(([k, v]) => (
            <Link key={k} href={k ? `/erp/pagos?estado=${k}` : '/erp/pagos'} aria-current={(estado ?? '') === k ? 'page' : undefined}>{v}</Link>
          ))}
        </nav>
      </div>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        {pagos.length === 0 ? <p className="erp-vacio">No hay anticipos ni pagos con ese filtro.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Fecha</th><th>A quién</th><th>Concepto</th><th className="num">Monto</th><th>Estado</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
              <tbody>
                {pagos.map((p) => {
                  const codigo = `${p.tipo === 'anticipo' ? 'A' : 'P'}-${p.numero}`;
                  const puedeAnular = ['registrado', 'aprobado'].includes(p.estado) && (yo.registra || p.puedo_pagar);
                  const x = extra.get(p.id);
                  const firmable = !fase3 || !!x?.firmable;
                  const puedeUrgente = fase3 && p.estado === 'registrado' && yo.registra && !x?.urgente && x?.propuesta_estado !== 'presentada';
                  const salidas = cuentas.filter((c) => c.moneda === p.moneda && (p.medio === 'efectivo' ? c.clase === 'caja' : c.clase === 'banco'));
                  return (
                    <tr key={p.id}>
                      <td><strong>{codigo}</strong></td>
                      <td>{fechaCorta(p.fecha)}</td>
                      <td>{p.tercero}{p.beneficiario !== p.tercero ? <span className="erp-secundario">Se entrega a {p.beneficiario}</span> : null}</td>
                      <td>{p.tipo === 'anticipo' ? 'Anticipo' : 'Pago'}{p.origen_tipo ? ` de ${ORIGEN[p.origen_tipo]}` : ''} · {MEDIOS[p.medio] ?? p.medio}
                        {p.cuenta ? <span className="erp-secundario">{p.cuenta}</span> : null}
                        {x?.cuenta_salida ? <span className="erp-secundario">Salió de {x.cuenta_salida}</span> : null}
                        {p.referencia ? <span className="erp-secundario">Ref. {p.referencia}</span> : null}
                        {p.nota ? <span className="erp-secundario">{p.nota}</span> : null}</td>
                      <td className="num"><strong>{monto(num(p.monto), p.moneda)}</strong></td>
                      <td><Chip tono={tonoEstado(p.estado)}>{ESTADOS[p.estado] ?? p.estado}</Chip>
                        <span className="erp-secundario">Registró {p.registrado_por}{p.aprobado_por ? ` · aprobó ${p.aprobado_por}` : ''}</span>
                        {x?.urgente ? <span className="erp-secundario"><Chip tono="error">Urgente</Chip> {x.urgente_motivo}</span> : null}
                        {x?.propuesta_numero ? <span className="erp-secundario"><Link href={`/erp/propuestas?id=${x.propuesta_id}`}>Propuesta {x.propuesta_numero}</Link></span> : null}
                        {p.motivo ? <span className="erp-secundario">{p.motivo}</span> : null}</td>
                      <td>
                        <div className="erp-acciones-fila">
                          {p.estado === 'registrado' && p.puedo_aprobar && firmable && <Decidir clase="pago" id={p.id} volver="/erp/pagos" que={`el pago ${codigo}`} />}
                          {p.estado === 'registrado' && p.puedo_aprobar && !firmable && <span className="ayuda">Se firma en la propuesta</span>}
                          {p.estado === 'aprobado' && p.puedo_pagar && (
                            <form action={marcarPagado}>
                              <input type="hidden" name="id" value={p.id} /><input type="hidden" name="volver" value="/erp/pagos" />
                              <Confirmar texto="Marcar pagado" claseBoton="boton boton-chico" titulo={`Marcar pagado ${codigo}`}
                                detalle={`${monto(num(p.monto), p.moneda)} a ${p.beneficiario}. Al confirmar baja la deuda y el saldo de la cuenta de salida.`} confirmar="Marcar pagado">
                                {fase3 ? (
                                  <label className="erp-campo">Sale de
                                    <select name="cuenta" required defaultValue=""
                                      style={{ minHeight: 40, border: '1px solid #cfd3cf', borderRadius: 8, padding: '0 12px', font: 'inherit' }}>
                                      <option value="" disabled>{salidas.length ? 'Elija la cuenta' : `No hay ${p.medio === 'efectivo' ? 'caja' : 'banco'} en ${p.moneda}`}</option>
                                      {salidas.map((c) => <option key={c.id} value={c.id}>{nombreCuenta(c)} · saldo {monto(num(c.saldo), c.moneda)}</option>)}
                                    </select></label>
                                ) : null}
                                {p.medio !== 'efectivo' ? (
                                  <label className="erp-campo">N° de transferencia o cheque
                                    <input name="referencia" required maxLength={80}
                                      style={{ minHeight: 40, border: '1px solid #cfd3cf', borderRadius: 8, padding: '0 12px', font: 'inherit' }} /></label>
                                ) : null}
                              </Confirmar>
                            </form>
                          )}
                          {puedeAnular && (
                            <Menu>
                              {puedeUrgente && (
                                <form action={marcarUrgente}>
                                  <input type="hidden" name="id" value={p.id} /><input type="hidden" name="volver" value="/erp/pagos" />
                                  <Confirmar texto="Marcar urgente" motivo titulo={`Pago urgente ${codigo}`}
                                    detalle="Sale de la propuesta del día y se firma de inmediato, con las mismas firmas." confirmar="Marcar urgente" />
                                </form>
                              )}
                              <form action={anularPago}>
                                <input type="hidden" name="id" value={p.id} /><input type="hidden" name="volver" value="/erp/pagos" />
                                <Confirmar texto={p.tipo === 'anticipo' ? 'Anular anticipo' : 'Anular pago'} peligro motivo titulo={`Anular ${codigo}`}
                                  detalle="Queda anulado y no cambia la deuda. Esto no se puede deshacer." confirmar="Anular" />
                              </form>
                            </Menu>
                          )}
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </>
  );
}
