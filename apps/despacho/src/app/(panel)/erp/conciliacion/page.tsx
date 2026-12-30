import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { completas } from '@/lib/paginar';
import { mensajeLectura } from '@/lib/errores';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS_CAJA, TIPOS_MOV_BANCO, hoyLaPaz, leerYo, leerYoCaja, nombreCuenta, num, type CuentaPropia, type Moneda } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, tonoEstado } from '../Controles';
import Confirmar from '../Confirmar';
import CifraViva from '../CifraViva';
import BotonEnviar from '../Envio';
import ArchivoErp from '../ArchivoErp';
import {
  abrirConciliacion, anotarPendienteConciliacion, cerrarConciliacion, devolverConciliacion, firmarConciliacion, firmarConciliacionesQueCuadran,
  guardarConciliacion, registrarMovBanco,
} from '../acciones';

export const dynamic = 'force-dynamic';

type Conciliacion = {
  id: string; cuenta: string; moneda: Moneda; mes: string; saldo_extracto: number | null; estado: string; diferencia: number | null; pendientes: number;
  // 20280329000100: firma del Gerente General y devolución a la contadora.
  saldo_sistema?: number; cerrada_por?: string | null; cerrada_en?: string | null; firmada_por?: string | null; firmada_en?: string | null;
  devuelta_motivo?: string | null; devuelta_por?: string | null; devuelta_en?: string | null; con_extracto?: boolean; puedo_firmar?: boolean;
};
type Vista = 'por_firmar' | 'firmadas' | 'devueltas';
const VISTAS: Vista[] = ['por_firmar', 'firmadas', 'devueltas'];
type Detalle = {
  id: string; cuenta_id: string; cuenta: string; moneda: Moneda; mes: string; saldo_extracto: number | null; estado: string; diferencia_cierre: number | null;
  nota: string | null; saldo_sistema: number; conciliado: number; cerrada_por: string | null;
  firmada_por?: string | null; firmada_en?: string | null; con_extracto?: boolean; devuelta_motivo?: string | null; devuelta_por?: string | null;
  devuelta_en?: string | null; puedo_firmar?: boolean;
};
type Movimiento = { fecha: string; origen_tipo: string; origen_id: string; concepto: string; entrada: number | null; salida: number | null; saldo: number; conciliado: boolean; conciliacion_mes: string | null };
type Pendiente = { id: string; conciliacion_id: string; cuenta_id: string; cuenta: string; moneda: Moneda; mes: string; fecha: string; concepto: string; monto: number; resuelto: boolean };

const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
const nombreMes = (iso: string) => { const [a, m] = iso.split('-'); return `${MESES[Number(m) - 1] ?? ''} ${a ?? ''}`; };
const finDeMes = (iso: string) => { const [a = 0, m = 1] = iso.split('-').map(Number); return new Date(Date.UTC(a, m, 0)).toISOString().slice(0, 10); };
const mesAnterior = () => { const [a = 0, m = 1] = hoyLaPaz().split('-').map(Number); return m === 1 ? `${a - 1}-12` : `${a}-${String(m - 1).padStart(2, '0')}`; };

/** ERP › Conciliación bancaria: la contadora marca lo que aparece en el extracto impreso y cierra el mes. */
export default async function PaginaConciliacion({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; id?: string; vista?: string }> }) {
  const { ok, error, id, vista: vistaCruda } = await searchParams;
  const vista = VISTAS.find((v) => v === vistaCruda) ?? null;
  const supabase = await crearClienteServidor();
  const [{ data: yoCrudo, error: eYo }, { data: yoBase }] = await Promise.all([supabase.rpc('erp_yo_caja'), supabase.rpc('erp_yo')]);
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Conciliación bancaria" /></>;
  if (!leerYo(yoBase).registra) return <><AvisoLectura /><SinAcceso titulo="Conciliación bancaria" /></>;
  const yo = leerYoCaja(yoCrudo);
  const { data: pend } = await supabase.rpc('erp_conciliacion_pendientes_lista');
  const pendientes = (pend ?? []) as Pendiente[];

  if (id) {
    const { data: det } = await supabase.rpc('erp_conciliacion_ver', { p_id: id });
    const k = ((det ?? []) as Detalle[])[0];
    if (!k) return <><AvisoLectura /><Encabezado titulo="Conciliación bancaria" ayuda="No se encontró esa conciliación." /></>;
    // En páginas: la base entrega hasta 1.000 filas por consulta y vienen de la más antigua a la más nueva (faltaría justo el mes que se concilia).
    const { data: ms, error: eMs } = await completas<Movimiento>((d, h) => supabase.rpc('erp_movimientos_cuenta', { p_cuenta: k.cuenta_id, p_desde: null, p_hasta: finDeMes(k.mes) }).range(d, h));
    const movs = (ms ?? []).filter((m) => !m.conciliado || m.conciliacion_mes === k.mes);
    const abierta = k.estado === 'abierta';
    // Guardar reemplaza todas las marcas del mes: sin la lista completa no se puede guardar ni cerrar.
    const puede = abierta && yo.concilia && !eMs;
    const extracto = k.saldo_extracto === null ? null : num(k.saldo_extracto);
    const dif = extracto === null ? null : extracto - num(k.conciliado);
    const suyos = pendientes.filter((p) => p.conciliacion_id === k.id);
    const volver = `/erp/conciliacion?id=${k.id}`;
    // Para recalcular en pantalla al marcar: lo conciliado sin las marcas actuales, más lo que se marque (entrada − salida).
    const neto = (m: Movimiento) => num(m.entrada) - num(m.salida);
    const baseConciliado = num(k.conciliado) - movs.filter((m) => m.conciliado).reduce((a, m) => a + neto(m), 0);

    return (
      <>
      <AvisoLectura />
        <Encabezado titulo={`Conciliación · ${k.cuenta}`} ayuda={`Mes de ${nombreMes(k.mes)}, contra el extracto impreso del banco.`}>
          <Link href="/erp/conciliacion" className="boton secundario erp-boton-link">Volver</Link>
        </Encabezado>
        <Resultado ok={ok} error={error ?? (eMs ? mensajeLectura('los movimientos de la cuenta', eMs) : undefined)} />

        <section className="erp-cifras" aria-label="Resumen">
          <div className="erp-cifra"><span>Saldo del extracto</span><strong>{extracto === null ? '—' : monto(extracto, k.moneda)}</strong><small>Al {fechaCorta(finDeMes(k.mes))}</small></div>
          <div className="erp-cifra"><span>Conciliado</span><strong>{monto(num(k.conciliado), k.moneda)}</strong><small>Suma de lo marcado</small></div>
          <div className="erp-cifra"><span>Diferencia</span><strong>{dif === null ? '—' : monto(dif, k.moneda)}</strong>
            <small>{dif === null ? 'Falta el saldo del extracto' : dif === 0 ? 'Cuadra' : 'Revise lo que falta marcar'}</small></div>
          <div className="erp-cifra"><span>Según el sistema</span><strong>{monto(num(k.saldo_sistema), k.moneda)}</strong><small>Todo lo registrado al cierre del mes</small></div>
        </section>

        {abierta && k.devuelta_motivo ? (
          <div className="erp-aviso error" role="alert">
            Devuelta por {k.devuelta_por ?? 'el Gerente General'}{k.devuelta_en ? ` el ${fechaCorta(k.devuelta_en.slice(0, 10))}` : ''}: {k.devuelta_motivo}. Corrija y vuelva a cerrar el mes.
          </div>
        ) : null}
        {!abierta && (
          <div className="erp-aviso" role="status" style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
            <span style={{ flex: '1 1 320px' }}>
              Mes cerrado por {k.cerrada_por ?? '—'}{num(k.diferencia_cierre) !== 0 ? ` con una diferencia de ${monto(num(k.diferencia_cierre), k.moneda)}: ${k.nota ?? ''}` : ', sin diferencia'}.
              {' '}{k.firmada_por ? `Firmada por ${k.firmada_por}${k.firmada_en ? ` el ${fechaCorta(k.firmada_en.slice(0, 10))}` : ''}.` : 'Espera la firma del Gerente General.'}
              {k.con_extracto ? <> <a href={`/erp/conciliacion/extracto/${k.id}`} target="_blank" rel="noreferrer">Ver extracto</a></> : null}
            </span>
            {k.puedo_firmar ? <AccionesFirma id={k.id} cuenta={k.cuenta} mes={k.mes} cuadra={num(k.diferencia_cierre) === 0} /> : null}
          </div>
        )}

        <form action={guardarConciliacion}>
          <input type="hidden" name="id" value={k.id} />
          <input type="hidden" name="volver" value={volver} />
          <section className="erp-tarjeta erp-tarjeta-tabla">
            <div className="erp-tarjeta-cabeza">
              <h2>Movimientos hasta el {fechaCorta(finDeMes(k.mes))}</h2>
              {puede && (
                <div className="erp-acciones-fila">
                  <label className="erp-campo" style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>Saldo del extracto
                    <input name="saldo_extracto" inputMode="decimal" required defaultValue={extracto === null ? '' : String(extracto)} className="erp-campo-c" style={{ width: 140 }} /></label>
                  <span className="ayuda">Conciliado <strong><CifraViva modo="marcados" campo="marca" base={baseConciliado} moneda={k.moneda} /></strong></span>
                  <span className="ayuda">Diferencia <strong><CifraViva modo="marcados" campo="marca" base={-baseConciliado} negar mas="saldo_extracto" requiere="saldo_extracto" moneda={k.moneda} /></strong></span>
                  <BotonEnviar texto="Guardar" />
                </div>
              )}
            </div>
            {eMs ? <p className="erp-vacio">No se pudieron leer los movimientos. Vuelva a cargar la página antes de marcar.</p> : movs.length === 0 ? <p className="erp-vacio">No hay movimientos por conciliar hasta ese mes.</p> : (
              <div className="erp-tabla-envoltura">
                <table className="erp-tabla">
                  <thead><tr><th><span className="sr-only">En el extracto</span></th><th>Fecha</th><th>Concepto</th><th className="num">Entrada</th><th className="num">Salida</th></tr></thead>
                  <tbody>
                    {movs.map((m) => (
                      <tr key={`${m.origen_tipo}|${m.origen_id}`}>
                        <td><label className="erp-casilla"><input type="checkbox" name="marca" value={`${m.origen_tipo}|${m.origen_id}`} defaultChecked={m.conciliado} data-monto={neto(m)}
                          disabled={!puede} aria-label={`En el extracto: ${m.concepto}`} /></label></td>
                        <td>{fechaCorta(m.fecha)}</td>
                        <td>{m.concepto}</td>
                        <td className="num">{m.entrada ? monto(num(m.entrada), k.moneda) : ''}</td>
                        <td className="num">{m.salida ? monto(num(m.salida), k.moneda) : ''}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        </form>

        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza">
            <h2>En el extracto, pero no en el sistema</h2>
            {puede && (
              <form action={anotarPendienteConciliacion}>
                <input type="hidden" name="id" value={k.id} /><input type="hidden" name="volver" value={volver} />
                <Confirmar texto="Anotar" claseBoton="boton secundario boton-chico" titulo="Anotar lo que falta registrar"
                  detalle="Por ejemplo, una comisión o el ITF que el banco descontó. El Jefe administrativo financiero lo registrará." confirmar="Anotar">
                  <label className="erp-campo">Fecha<input type="date" name="fecha" defaultValue={finDeMes(k.mes)} required /></label>
                  <label className="erp-campo">Concepto<input name="concepto" required minLength={3} maxLength={200} /></label>
                  <label className="erp-campo">Tipo<select name="signo" defaultValue="cargo">
                    <option value="cargo">Cargo (sale dinero)</option><option value="abono">Abono (entra dinero)</option></select></label>
                  <label className="erp-campo">Monto<input name="monto" required inputMode="decimal" /></label>
                </Confirmar>
              </form>
            )}
          </div>
          {suyos.length === 0 ? <p className="erp-vacio">Nada anotado.</p> : <TablaPendientes filas={suyos} registra={yo.registra} volver={volver} />}
        </section>

        {puede && (
          <form action={cerrarConciliacion} className="erp-acciones-fila">
            <input type="hidden" name="id" value={k.id} /><input type="hidden" name="volver" value={volver} />
            <Confirmar texto="Cerrar el mes" titulo={`Cerrar la conciliación de ${nombreMes(k.mes)}`} motivo={dif !== null && dif !== 0}
              detalle={dif === null ? 'Primero guarde el saldo del extracto.' : dif === 0 ? 'Lo marcado cuadra con el extracto. Pasa a la firma del Gerente General.'
                : `Queda una diferencia de ${monto(dif, k.moneda)}. Escriba la explicación.`} confirmar="Cerrar el mes">
              <ArchivoErp carpeta="extractos" nombre="extracto_ruta" etiqueta="Extracto del banco (foto o PDF)" obligatorio={!k.con_extracto}
                ayuda={k.con_extracto ? 'Ya hay un extracto adjunto; suba otro solo si cambió.' : 'Fotografíe las hojas del extracto impreso o adjunte el PDF.'} />
            </Confirmar>
          </form>
        )}
      </>
    );
  }

  const [{ data: ls }, { data: ctas }] = await Promise.all([supabase.rpc('erp_conciliaciones_lista'), supabase.rpc('erp_cuentas_propias')]);
  const lista = (ls ?? []) as Conciliacion[];
  const bancos = ((ctas ?? []) as CuentaPropia[]).filter((c) => c.activa && c.clase === 'banco');
  const abiertos = pendientes.filter((p) => !p.resuelto);
  const porFirmar = lista.filter((c) => c.estado === 'cerrada' && !c.firmada_por);
  const pestanas = (
    <nav className="erp-subpestanas" aria-label="Conciliaciones" style={{ padding: 0, borderTop: 0 }}>
      <Link href="/erp/conciliacion" aria-current={vista === null ? 'page' : undefined}>Meses</Link>
      <Link href="/erp/conciliacion?vista=por_firmar" aria-current={vista === 'por_firmar' ? 'page' : undefined}>
        Por firmar{porFirmar.length ? <>&nbsp;<Chip tono="espera">{porFirmar.length}</Chip></> : null}</Link>
      <Link href="/erp/conciliacion?vista=firmadas" aria-current={vista === 'firmadas' ? 'page' : undefined}>Firmadas</Link>
      <Link href="/erp/conciliacion?vista=devueltas" aria-current={vista === 'devueltas' ? 'page' : undefined}>Devueltas</Link>
    </nav>
  );

  if (vista) {
    const filas = vista === 'por_firmar' ? porFirmar
      : vista === 'firmadas' ? lista.filter((c) => !!c.firmada_por)
        : lista.filter((c) => c.estado === 'abierta' && !!c.devuelta_motivo);
    const cuadran = porFirmar.filter((c) => c.puedo_firmar && num(c.diferencia) === 0);
    return (
      <>
      <AvisoLectura />
        <Encabezado titulo="Conciliación bancaria" ayuda="El Gerente General revisa cada cuenta con su extracto y firma, o la devuelve a la contadora con el motivo.">
          {vista === 'por_firmar' && cuadran.length > 0 ? (
            <form action={firmarConciliacionesQueCuadran}>
              {cuadran.map((c) => <input key={c.id} type="hidden" name="ids" value={c.id} />)}
              <input type="hidden" name="volver" value="/erp/conciliacion?vista=por_firmar" />
              <Confirmar texto={`Firmar todas las que cuadran (${cuadran.length})`} claseBoton="boton" titulo="Firmar las conciliaciones que cuadran"
                detalle={`Se firman ${cuadran.length} conciliación${cuadran.length === 1 ? '' : 'es'} con diferencia cero: ${cuadran.map((c) => `${c.cuenta} (${nombreMes(c.mes)})`).join(', ')}. Las que tienen diferencia se revisan una por una.`}
                confirmar="Firmar" />
            </form>
          ) : null}
        </Encabezado>
        <ComoFunciona>
          <p>La contadora cierra cada mes con el extracto del banco adjunto. Usted la firma si la diferencia es cero; si algo no está bien, la devuelve con el motivo y ella la corrige y vuelve a cerrar.</p>
          <p>Una conciliación con diferencia no se firma: devuélvala para que se aclare. No se firma la que usted mismo cerró.</p>
        </ComoFunciona>
        <Resultado ok={ok} error={error} />
        {pestanas}
        <section className="erp-tarjeta erp-tarjeta-tabla">
          {filas.length === 0 ? <p className="erp-vacio">{vista === 'por_firmar' ? 'No hay conciliaciones por firmar.' : vista === 'firmadas' ? 'Todavía no hay conciliaciones firmadas.' : 'No hay conciliaciones devueltas.'}</p> : (
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                {vista === 'devueltas' ? (
                  <>
                    <thead><tr><th>Cuenta</th><th>Mes</th><th>Motivo</th><th>Devolvió</th></tr></thead>
                    <tbody>
                      {filas.map((c) => (
                        <tr key={c.id} className="erp-fila-h8">
                          <td><Link href={`/erp/conciliacion?id=${c.id}`}><strong>{c.cuenta}</strong></Link></td>
                          <td>{nombreMes(c.mes)}</td>
                          <td>{c.devuelta_motivo}</td>
                          <td>{c.devuelta_por ?? '—'}{c.devuelta_en ? <span className="erp-secundario">{fechaCorta(c.devuelta_en.slice(0, 10))}</span> : null}</td>
                        </tr>
                      ))}
                    </tbody>
                  </>
                ) : (
                  <>
                    <thead><tr><th>Cuenta</th><th className="num">Extracto</th><th className="num">Sistema</th><th className="num">Diferencia</th><th className="num">Pendientes</th>
                      <th>Cerró</th><th>Extracto</th><th className="num">{vista === 'firmadas' ? 'Firmó' : <span className="sr-only">Acciones</span>}</th></tr></thead>
                    <tbody>
                      {filas.map((c) => {
                        const d = num(c.diferencia);
                        return (
                          <tr key={c.id} className="erp-fila-h8">
                            <td><Link href={`/erp/conciliacion?id=${c.id}`}><strong>{c.cuenta}</strong></Link><span className="erp-secundario">{nombreMes(c.mes)}</span></td>
                            <td className="num">{c.saldo_extracto === null ? '—' : monto(num(c.saldo_extracto), c.moneda)}</td>
                            <td className="num">{monto(num(c.saldo_sistema), c.moneda)}</td>
                            <td className="num"><Chip tono={d === 0 ? 'ok' : 'error'}>{monto(d, c.moneda)}</Chip></td>
                            <td className="num">{c.pendientes > 0 ? c.pendientes : '—'}</td>
                            <td>{c.cerrada_por ?? '—'}{c.cerrada_en ? <span className="erp-secundario">{fechaCorta(c.cerrada_en.slice(0, 10))}</span> : null}</td>
                            <td>{c.con_extracto ? <a href={`/erp/conciliacion/extracto/${c.id}`} target="_blank" rel="noreferrer">Ver</a> : '—'}</td>
                            <td className="num">
                              {vista === 'firmadas' ? <>{c.firmada_por}{c.firmada_en ? <span className="erp-secundario">{fechaCorta(c.firmada_en.slice(0, 10))}</span> : null}</>
                                : c.puedo_firmar ? <AccionesFirma id={c.id} cuenta={c.cuenta} mes={c.mes} cuadra={d === 0} />
                                  : <Chip tono="espera">Espera firma</Chip>}
                            </td>
                          </tr>
                        );
                      })}
                    </tbody>
                  </>
                )}
              </table>
            </div>
          )}
        </section>
      </>
    );
  }

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Conciliación bancaria" ayuda="Cada mes, la contadora compara lo registrado con el extracto impreso de cada banco." />
      <ComoFunciona>
        <p>Abra el mes de una cuenta, anote el saldo final del extracto y marque los movimientos que aparecen en él. Lo que está en el extracto y no en el sistema (comisiones, ITF) se anota para que el Jefe administrativo financiero lo registre.</p>
        <p>Cuando la diferencia es cero, cierre el mes; si queda una diferencia, se cierra con su explicación. Un mes se abre solo con el anterior cerrado.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />
      {pestanas}

      {yo.concilia && (
        <section className="erp-tarjeta">
          <form action={abrirConciliacion} className="erp-acciones-fila" style={{ flexWrap: 'wrap', alignItems: 'flex-end' }}>
            <input type="hidden" name="volver" value="/erp/conciliacion" />
            <label className="erp-campo">Cuenta de banco
              <select name="cuenta" required defaultValue="">
                <option value="" disabled>Elija la cuenta</option>
                {bancos.map((c) => <option key={c.id} value={c.id}>{nombreCuenta(c)} ({c.moneda})</option>)}
              </select></label>
            <label className="erp-campo">Mes<input type="month" name="mes" required defaultValue={mesAnterior()} /></label>
            <button className="boton">Abrir conciliación</button>
          </form>
        </section>
      )}

      {abiertos.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Falta registrar del extracto</h2></div>
          <TablaPendientes filas={abiertos} registra={yo.registra} volver="/erp/conciliacion" />
        </section>
      )}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Meses</h2></div>
        {lista.length === 0 ? <p className="erp-vacio">Todavía no hay conciliaciones.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Cuenta</th><th>Mes</th><th className="num">Saldo del extracto</th><th className="num">Diferencia</th><th>Estado</th></tr></thead>
              <tbody>
                {lista.map((c) => (
                  <tr key={c.id}>
                    <td><Link href={`/erp/conciliacion?id=${c.id}`}><strong>{c.cuenta}</strong></Link></td>
                    <td>{nombreMes(c.mes)}{c.pendientes > 0 ? <span className="erp-secundario">{c.pendientes} por registrar</span> : null}</td>
                    <td className="num">{c.saldo_extracto === null ? '—' : monto(num(c.saldo_extracto), c.moneda)}</td>
                    <td className="num">{c.diferencia === null ? '—' : monto(num(c.diferencia), c.moneda)}</td>
                    <td><Chip tono={c.estado === 'abierta' ? (c.devuelta_motivo ? 'error' : 'espera') : c.firmada_por ? 'ok' : tonoEstado(c.estado)}>
                      {c.estado === 'abierta' && c.devuelta_motivo ? 'Devuelta' : c.estado === 'cerrada' ? (c.firmada_por ? 'Firmada' : 'Por firmar') : ESTADOS_CAJA[c.estado]}</Chip></td>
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

/** Devolver (con motivo) y Firmar; Firmar queda desactivado si la diferencia no es cero. */
function AccionesFirma({ id, cuenta, mes, cuadra }: { id: string; cuenta: string; mes: string; cuadra: boolean }) {
  return (
    <div className="erp-acciones-fila">
      <form action={devolverConciliacion}>
        <input type="hidden" name="id" value={id} /><input type="hidden" name="volver" value="/erp/conciliacion?vista=por_firmar" />
        <Confirmar texto="Devolver" titulo={`Devolver ${cuenta} · ${nombreMes(mes)}`} motivo confirmar="Devolver a la contadora"
          detalle="La conciliación vuelve a quedar abierta y la contadora ve su motivo." />
      </form>
      <form action={firmarConciliacion}>
        <input type="hidden" name="id" value={id} /><input type="hidden" name="volver" value="/erp/conciliacion?vista=por_firmar" />
        <span title={cuadra ? undefined : 'Tiene diferencia: devuélvala para que se aclare.'}>
          <BotonEnviar texto="Firmar" className="boton boton-chico" disabled={!cuadra} />
        </span>
      </form>
    </div>
  );
}

function TablaPendientes({ filas, registra, volver }: { filas: Pendiente[]; registra: boolean; volver: string }) {
  return (
    <div className="erp-tabla-envoltura">
      <table className="erp-tabla">
        <thead><tr><th>Fecha</th><th>Cuenta</th><th>Concepto</th><th className="num">Monto</th><th className="num"><span className="sr-only">Acción</span></th></tr></thead>
        <tbody>
          {filas.map((p) => {
            const cargo = num(p.monto) < 0;
            const tipos = Object.entries(TIPOS_MOV_BANCO).filter(([t]) => (cargo ? t !== 'interes' && t !== 'otro_abono' : t === 'interes' || t === 'otro_abono'));
            return (
              <tr key={p.id}>
                <td>{fechaCorta(p.fecha)}</td>
                <td>{p.cuenta}<span className="erp-secundario">{nombreMes(p.mes)}</span></td>
                <td>{p.concepto}</td>
                <td className="num"><strong>{monto(num(p.monto), p.moneda)}</strong></td>
                <td>{p.resuelto ? <Chip tono="ok">Registrado</Chip> : registra ? (
                  <form action={registrarMovBanco}>
                    <input type="hidden" name="cuenta" value={p.cuenta_id} /><input type="hidden" name="fecha" value={p.fecha} />
                    <input type="hidden" name="monto" value={String(Math.abs(num(p.monto)))} /><input type="hidden" name="concepto" value={p.concepto} />
                    <input type="hidden" name="pendiente" value={p.id} /><input type="hidden" name="volver" value={volver} />
                    <Confirmar texto="Registrar en el banco" claseBoton="boton boton-chico" titulo="Registrar el movimiento del banco"
                      detalle={`${p.concepto}: ${monto(Math.abs(num(p.monto)), p.moneda)} el ${fechaCorta(p.fecha)}.`} confirmar="Registrar">
                      <label className="erp-campo">Tipo<select name="tipo" required defaultValue={tipos[0]?.[0]}>
                        {tipos.map(([v, t]) => <option key={v} value={v}>{t}</option>)}</select></label>
                    </Confirmar>
                  </form>
                ) : <Chip tono="espera">Por registrar</Chip>}</td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}
