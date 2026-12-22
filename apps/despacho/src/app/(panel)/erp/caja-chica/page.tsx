import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { COMPROBANTES, ESTADOS_CAJA, hoyLaPaz, leerYo, leerYoCaja, nombreCuenta, num, type CuentaPropia } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, Menu, tonoEstado } from '../Controles';
import Confirmar from '../Confirmar';
import CifraViva from '../CifraViva';
import Condicional from '../Condicional';
import Tope from '../Tope';
import { BotonesResumen, Fila, NotaFirma, PaginaFormulario, Seccion, Segmentado } from '../Formulario';
import { anularGastoCC, decidir, registrarArqueo, registrarGastoCC, rendirCC } from '../acciones';

export const dynamic = 'force-dynamic';

type Caja = {
  caja_id: string; nombre: string; fondo: number; saldo: number; custodio: string | null; soy_custodio: boolean; por_rendir: number;
  gastos_por_rendir: number; ultima_rendicion: string | null; ultimo_arqueo: string | null; rendicion_presentada: string | null;
};
type Gasto = {
  id: string; numero: number; fecha: string; concepto: string; monto: number; comprobante: string; comprobante_numero: string | null;
  rendicion_numero: number | null; rendicion_estado: string | null; estado: string; motivo: string | null; registrado_por: string | null;
};
type Rendicion = { id: string; numero: number; total: number; gastos: number; estado: string; motivo: string | null; presentada_por: string | null; presentada_en: string; aprobado_por: string | null; puedo_decidir: boolean };
type Arqueo = { id: string; numero: number; caja: string; fecha: string; contado: number; saldo_sistema: number; diferencia: number; nota: string | null; estado: string; motivo: string | null; hecho_por: string | null; puedo_decidir: boolean };

const diasDesde = (iso: string | null) => (iso ? Math.floor((Date.now() - new Date(iso).getTime()) / 86400000) : null);

/** ERP › Caja chica: fondo fijo con custodio, gastos con tope, rendición, reposición y arqueo sorpresa. */
export default async function PaginaCajaChica({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; nuevo?: string; caja?: string }> }) {
  const { ok, error, nuevo, caja: cajaId } = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: yoCrudo, error: eYo }, { data: yoBase }] = await Promise.all([supabase.rpc('erp_yo_caja'), supabase.rpc('erp_yo')]);
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Caja chica" /></>;
  if (!leerYo(yoBase).registra) return <><AvisoLectura /><SinAcceso titulo="Caja chica" /></>;
  const yo = leerYoCaja(yoCrudo);
  const hoy = hoyLaPaz();
  const { data: est } = await supabase.rpc('erp_cc_estado');
  const cajas = (est ?? []) as Caja[];
  const caja = cajas.find((c) => c.caja_id === cajaId) ?? cajas[0];

  if (!caja) {
    return (
      <>
      <AvisoLectura />
        <Encabezado titulo="Caja chica" ayuda="Todavía no hay una caja chica registrada." />
        <section className="erp-tarjeta"><p className="erp-vacio">
          La registra el Jefe administrativo financiero o el Gerente General en <Link href="/erp/cuentas?nuevo=cuenta">Cuentas y movimientos</Link>: una caja en bolivianos, marcada como caja chica, con su fondo fijo (Bs 10.000) y su custodio.
        </p></section>
      </>
    );
  }
  const volver = `/erp/caja-chica?caja=${caja.caja_id}`;

  if (nuevo === 'gasto' && caja.soy_custodio) {
    return (
      <>
      <AvisoLectura />
      <PaginaFormulario volver={volver} origen="Caja chica" titulo="Registrar gasto de caja chica" action={registrarGastoCC}
        ayuda="Gastos menores, con su comprobante. Un gasto de más de Bs 1.000 va como pago normal, con su firma."
        resumen={<>
          <h2>Gasto</h2>
          <CifraViva modo="campo" campo="monto" grande />
          <Fila k="Efectivo en caja" v={monto(num(caja.saldo), 'BOB')} />
          <Fila k="Tope por gasto" v="Bs 1.000" />
          <NotaFirma>El gasto se rinde con los demás; la reposición la aprueba el Jefe administrativo financiero.</NotaFirma>
          <BotonesResumen texto="Registrar gasto" volver={volver} />
        </>}>
        <input type="hidden" name="volver" value={volver} />
        <input type="hidden" name="caja" value={caja.caja_id} />
        <Seccion n={1} titulo="Qué se pagó">
          <div className="erp-rejilla">
            <label className="erp-campo ancho">Concepto<input name="concepto" required minLength={3} maxLength={200} placeholder="Ej.: repuesto de la cosedora" /></label>
            <label className="erp-campo">Monto (Bs) <span className="erp-obligatorio">hasta 1.000</span><input name="monto" required inputMode="decimal" placeholder="0,00" /></label>
            <label className="erp-campo">Fecha<input type="date" name="fecha" defaultValue={hoy} required /></label>
          </div>
          <Tope campo="monto" max={1000} mensaje="Un gasto de más de Bs 1.000 no va por caja chica: regístrelo como pago, con su firma."
            aviso={num(caja.saldo)} mensajeAviso={`El gasto pasa del efectivo que hay en caja (${monto(num(caja.saldo), 'BOB')}).`} />
        </Seccion>
        <Seccion n={2} titulo="Comprobante">
          <div className="erp-rejilla">
            <div className="ancho"><Segmentado nombre="comprobante" etiqueta="Tipo" opciones={Object.entries(COMPROBANTES)} valor="factura" /></div>
            <Condicional campo="comprobante" valores={Object.keys(COMPROBANTES).filter((k) => k !== 'sin_comprobante')}>
              <label className="erp-campo">Número del comprobante<input name="comprobante_numero" required maxLength={40} /></label>
            </Condicional>
          </div>
        </Seccion>
      </PaginaFormulario>
      </>
    );
  }

  if (nuevo === 'arqueo' && yo.paga && !caja.soy_custodio) {
    return (
      <>
      <AvisoLectura />
      <PaginaFormulario volver={volver} origen="Caja chica" titulo={`Arqueo de ${caja.nombre}`} action={registrarArqueo}
        ayuda="Cuente el efectivo en presencia del custodio, sin aviso previo. Si no cuadra, explique la diferencia."
        resumen={<>
          <h2>Efectivo contado</h2>
          <CifraViva modo="campo" campo="contado" grande />
          <Fila k="Según el sistema" v={monto(num(caja.saldo), 'BOB')} />
          <Fila k="Diferencia" v={<CifraViva modo="campo" campo="contado" base={-num(caja.saldo)} requiere="contado" />} />
          <Fila k="Custodio" v={caja.custodio ?? '—'} />
          <NotaFirma>Si hay diferencia, el ajuste lo aprueba el Gerente General (si contó él, el Jefe adm. financiero).</NotaFirma>
          <BotonesResumen texto="Registrar arqueo" volver={volver} />
        </>}>
        <input type="hidden" name="volver" value={volver} />
        <input type="hidden" name="caja" value={caja.caja_id} />
        <Seccion n={1} titulo="Conteo">
          <div className="erp-rejilla">
            <label className="erp-campo">Efectivo contado (Bs)<input name="contado" required inputMode="decimal" placeholder="0,00" /></label>
            <label className="erp-campo ancho">Explicación <span className="erp-obligatorio">si hay diferencia</span><textarea name="nota" maxLength={300} rows={2} /></label>
          </div>
        </Seccion>
      </PaginaFormulario>
      </>
    );
  }

  const [{ data: gs }, { data: rs }, { data: as }, { data: ctas }] = await Promise.all([
    supabase.rpc('erp_cc_gastos_lista', { p_caja: caja.caja_id }),
    supabase.rpc('erp_cc_rendiciones_lista', { p_caja: caja.caja_id }),
    supabase.rpc('erp_arqueos_lista'),
    supabase.rpc('erp_cuentas_propias'),
  ]);
  const gastos = (gs ?? []) as Gasto[];
  const rendiciones = (rs ?? []) as Rendicion[];
  const arqueos = ((as ?? []) as Arqueo[]).filter((a) => a.caja === caja.nombre);
  const origenes = ((ctas ?? []) as CuentaPropia[]).filter((c) => c.activa && c.moneda === 'BOB' && c.fondo_fijo === null);
  const gastado = num(caja.fondo) - num(caja.saldo);
  const pct = num(caja.fondo) > 0 ? Math.round((gastado / num(caja.fondo)) * 100) : 0;
  const diasRend = diasDesde(caja.ultima_rendicion);
  const diasArq = caja.ultimo_arqueo ? diasDesde(`${caja.ultimo_arqueo}T12:00:00`) : null;
  const toca = !caja.rendicion_presentada && num(caja.gastos_por_rendir) > 0 && (pct >= 50 || diasRend === null || diasRend >= 7);

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Caja chica" ayuda={`${caja.nombre} · custodio ${caja.custodio ?? '—'} · fondo fijo ${monto(num(caja.fondo), 'BOB')}.`}>
        {yo.paga && !caja.soy_custodio && <Link href={`/erp/caja-chica?caja=${caja.caja_id}&nuevo=arqueo`} className="boton secundario erp-boton-link">Arqueo sorpresa</Link>}
        {caja.soy_custodio && <Link href={`/erp/caja-chica?caja=${caja.caja_id}&nuevo=gasto`} className="boton erp-boton-link">Registrar gasto</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>El custodio registra cada gasto con su comprobante, hasta Bs 1.000 por gasto. Rinde cada semana, o antes si ya gastó la mitad del fondo.</p>
        <p>La reposición la aprueba el Jefe administrativo financiero (si él es el custodio, el Gerente General), eligiendo de qué cuenta sale. Una vez al mes, sin aviso, alguien que no es el custodio cuenta el efectivo.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      {cajas.length > 1 && (
        <div className="erp-filtros"><nav className="segmento-estado" aria-label="Caja">
          {cajas.map((c) => <Link key={c.caja_id} href={`/erp/caja-chica?caja=${c.caja_id}`} aria-current={c.caja_id === caja.caja_id ? 'page' : undefined}>{c.nombre}</Link>)}
        </nav></div>
      )}

      <section className="erp-cifras" aria-label="Caja chica">
        <div className="erp-cifra"><span>Efectivo en caja</span><strong>{monto(num(caja.saldo), 'BOB')}</strong><small>Gastado {pct} % del fondo</small></div>
        <div className="erp-cifra"><span>Por rendir</span><strong>{monto(num(caja.por_rendir), 'BOB')}</strong><small>{caja.gastos_por_rendir} gastos</small></div>
        <div className="erp-cifra"><span>Última rendición</span><strong>{caja.ultima_rendicion ? fechaCorta(caja.ultima_rendicion) : '—'}</strong>
          <small>{diasRend === null ? 'Todavía ninguna' : `Hace ${diasRend} días`}</small></div>
        <div className="erp-cifra"><span>Último arqueo</span><strong>{caja.ultimo_arqueo ? fechaCorta(caja.ultimo_arqueo) : '—'}</strong>
          <small>{diasArq === null ? 'Todavía ninguno' : `Hace ${diasArq} días`}</small></div>
      </section>

      {toca && (
        <div className="erp-aviso espera" role="status">
          {pct >= 50 ? `Ya se gastó el ${pct} % del fondo` : 'Pasó una semana desde la última rendición'}: toca presentar la rendición.
          {caja.soy_custodio && (
            <form action={rendirCC} style={{ display: 'inline-block', marginLeft: 12 }}>
              <input type="hidden" name="caja" value={caja.caja_id} /><input type="hidden" name="volver" value={volver} />
              <Confirmar texto="Presentar rendición" claseBoton="boton boton-chico" titulo="Presentar rendición"
                detalle={`${caja.gastos_por_rendir} gastos por ${monto(num(caja.por_rendir), 'BOB')}. Entregue los comprobantes al Jefe administrativo financiero.`} confirmar="Presentar" />
            </form>
          )}
        </div>
      )}
      {(diasArq === null || diasArq > 30) && yo.paga && !caja.soy_custodio && (
        <div className="erp-aviso espera" role="status">Pasó más de un mes sin arqueo de esta caja.</div>
      )}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza">
          <h2>Gastos</h2>
          {caja.soy_custodio && !toca && num(caja.gastos_por_rendir) > 0 && !caja.rendicion_presentada && (
            <form action={rendirCC}>
              <input type="hidden" name="caja" value={caja.caja_id} /><input type="hidden" name="volver" value={volver} />
              <Confirmar texto="Presentar rendición" titulo="Presentar rendición"
                detalle={`${caja.gastos_por_rendir} gastos por ${monto(num(caja.por_rendir), 'BOB')}. Entregue los comprobantes al Jefe administrativo financiero.`} confirmar="Presentar" />
            </form>
          )}
        </div>
        {gastos.length === 0 ? <p className="erp-vacio">Todavía no hay gastos.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Fecha</th><th>Concepto</th><th>Comprobante</th><th className="num">Monto</th><th>Rendición</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
              <tbody>
                {gastos.map((g) => (
                  <tr key={g.id}>
                    <td><strong>{g.numero}</strong></td>
                    <td>{fechaCorta(g.fecha)}</td>
                    <td>{g.concepto}{g.motivo ? <span className="erp-secundario">{g.motivo}</span> : null}</td>
                    <td>{COMPROBANTES[g.comprobante]}{g.comprobante_numero ? ` ${g.comprobante_numero}` : ''}</td>
                    <td className="num"><strong>{monto(num(g.monto), 'BOB')}</strong></td>
                    <td>{g.estado === 'anulado' ? <Chip>Anulado</Chip> : g.rendicion_numero
                      ? <Chip tono={tonoEstado(g.rendicion_estado)}>N° {g.rendicion_numero} · {ESTADOS_CAJA[g.rendicion_estado ?? ''] ?? ''}</Chip> : <Chip tono="espera">Por rendir</Chip>}</td>
                    <td>{caja.soy_custodio && g.estado === 'registrado' && !g.rendicion_numero ? (
                      <Menu>
                        <form action={anularGastoCC}>
                          <input type="hidden" name="id" value={g.id} /><input type="hidden" name="volver" value={volver} />
                          <Confirmar texto="Anular gasto" peligro motivo titulo={`Anular gasto ${g.numero}`} detalle="El monto vuelve al efectivo de la caja." confirmar="Anular" />
                        </form>
                      </Menu>
                    ) : null}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Rendiciones</h2></div>
        {rendiciones.length === 0 ? <p className="erp-vacio">Todavía no hay rendiciones.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Presentada</th><th>Gastos</th><th className="num">Total</th><th>Estado</th><th className="num"><span className="sr-only">Decidir</span></th></tr></thead>
              <tbody>
                {rendiciones.map((r) => (
                  <tr key={r.id}>
                    <td><strong>{r.numero}</strong></td>
                    <td>{fechaCorta(r.presentada_en)}<span className="erp-secundario">{r.presentada_por}</span></td>
                    <td>{r.gastos}</td>
                    <td className="num"><strong>{monto(num(r.total), 'BOB')}</strong></td>
                    <td><Chip tono={tonoEstado(r.estado)}>{ESTADOS_CAJA[r.estado]}</Chip>
                      {r.aprobado_por ? <span className="erp-secundario">{r.estado === 'aprobada' ? 'Repuso' : 'Rechazó'} {r.aprobado_por}</span> : null}
                      {r.motivo ? <span className="erp-secundario">{r.motivo}</span> : null}</td>
                    <td>{r.puedo_decidir ? (
                      <div className="erp-acciones-fila">
                        <form action={decidir}>
                          <input type="hidden" name="clase" value="rendicion" /><input type="hidden" name="id" value={r.id} />
                          <input type="hidden" name="volver" value={volver} /><input type="hidden" name="decision" value="aprobar" />
                          <Confirmar texto="Aprobar y reponer" claseBoton="boton boton-chico" titulo={`Reponer la rendición ${r.numero}`}
                            detalle={`Revise los comprobantes. Se repone ${monto(num(r.total), 'BOB')} y el fondo queda completo.`} confirmar="Reponer">
                            <label className="erp-campo">Sale de
                              <select name="origen" required defaultValue="" className="erp-campo-c">
                                <option value="" disabled>Elija la cuenta</option>
                                {origenes.map((c) => <option key={c.id} value={c.id}>{nombreCuenta(c)} · {monto(num(c.saldo), 'BOB')}</option>)}
                              </select></label>
                          </Confirmar>
                        </form>
                        <form action={decidir}>
                          <input type="hidden" name="clase" value="rendicion" /><input type="hidden" name="id" value={r.id} />
                          <input type="hidden" name="volver" value={volver} /><input type="hidden" name="decision" value="rechazar" />
                          <Confirmar texto="Rechazar" peligro motivo titulo={`Rechazar la rendición ${r.numero}`} detalle="Los gastos vuelven a quedar por rendir." confirmar="Rechazar" />
                        </form>
                      </div>
                    ) : null}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Arqueos</h2></div>
        {arqueos.length === 0 ? <p className="erp-vacio">Todavía no hay arqueos.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Fecha</th><th className="num">Contado</th><th className="num">Sistema</th><th className="num">Diferencia</th><th>Estado</th><th className="num"><span className="sr-only">Decidir</span></th></tr></thead>
              <tbody>
                {arqueos.map((a) => (
                  <tr key={a.id}>
                    <td><strong>{a.numero}</strong></td>
                    <td>{fechaCorta(a.fecha)}<span className="erp-secundario">Contó {a.hecho_por}</span></td>
                    <td className="num">{monto(num(a.contado), 'BOB')}</td>
                    <td className="num">{monto(num(a.saldo_sistema), 'BOB')}</td>
                    <td className="num"><strong>{monto(num(a.diferencia), 'BOB')}</strong>{a.nota ? <span className="erp-secundario">{a.nota}</span> : null}</td>
                    <td><Chip tono={a.estado === 'cuadra' || a.estado === 'ajustado' ? 'ok' : tonoEstado(a.estado === 'por_aprobar' ? 'registrado' : a.estado)}>{ESTADOS_CAJA[a.estado]}</Chip>
                      {a.motivo ? <span className="erp-secundario">{a.motivo}</span> : null}</td>
                    <td>{a.puedo_decidir ? <Decidir clase="arqueo" id={a.id} volver={volver} textoAprobar="Aprobar ajuste" que={`el ajuste del arqueo ${a.numero}`} /> : null}</td>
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
