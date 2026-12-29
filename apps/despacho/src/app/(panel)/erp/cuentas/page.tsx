import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { completas } from '@/lib/paginar';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { CLASES_FIRMA, ESTADOS_CAJA, TIPOS_MOV_BANCO, avisoCobertura, hoyLaPaz, leerYo, leerYoCaja, leerYoVentas, nombreCuenta, num, type CuentaPropia } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, Menu, tonoEstado } from '../Controles';
import { MONEDAS_CARTERA, NOMBRE_MONEDA } from '@/lib/carteras';
import { comprobacion, type Arqueo, type Concil } from '@/lib/comprobacion';
import { enlaceAprobacion, leerAprobaciones } from '@/lib/aprobacionesServidor';
import { mensajeLectura } from '@/lib/errores';
import Confirmar from '../Confirmar';
import CifraViva from '../CifraViva';
import Condicional from '../Condicional';
import { BotonesResumen, Fila, NotaFirma, PaginaFormulario, Seccion, Segmentado } from '../Formulario';
import { anularMovBanco, anularTraspaso, cambioHecho, guardarCuentaPropia, registrarMovBanco, registrarSaldoInicial, registrarTraspaso } from '../acciones';

export const dynamic = 'force-dynamic';

type Movimiento = { fecha: string; origen_tipo: string; origen_id: string; concepto: string; entrada: number | null; salida: number | null; saldo: number; conciliado: boolean };
type Traspaso = {
  id: string; numero: number; tipo: string; origen: string; destino: string; mon_origen: 'BOB' | 'USD'; mon_destino: 'BOB' | 'USD'; fecha: string;
  monto_origen: number; monto_destino: number | null; lugar: string | null; tc_real: number | null; tc_oficial: number | null; dif_cambio_bs: number | null;
  referencia: string | null; nota: string | null; estado: string; motivo: string | null; registrado_por: string | null; puedo_decidir: boolean; puedo_hacer: boolean;
};
type Usuario = { id: string; nombre: string };

const DIAS = [['7', '7 días'], ['30', '30 días'], ['todo', 'Todo']] as const;
const TIPO_TRASPASO: Record<string, string> = { traspaso: 'Traspaso', cambio: 'Cambio de dólares', reposicion: 'Reposición de caja chica' };

/** Finanzas › Tesorería › Cuentas y cajas: bancos y cajas de Yacuiba, su saldo, sus movimientos, traspasos y cambio de dólares. */
export default async function PaginaCuentas({ searchParams }: {
  searchParams: Promise<{ ok?: string; error?: string; nuevo?: string; cuenta?: string; dias?: string }>;
}) {
  const { ok, error, nuevo, cuenta, dias = '7' } = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: yoCrudo, error: eYo }, { data: yoBase }, { data: yoVentas }] = await Promise.all([supabase.rpc('erp_yo_caja'), supabase.rpc('erp_yo'), supabase.rpc('erp_yo_ventas')]);
  const ventasYo = leerYoVentas(yoVentas);
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Tesorería" /></>;
  if (!leerYo(yoBase).registra) return <><AvisoLectura /><SinAcceso titulo="Tesorería" /></>;
  const yo = leerYoCaja(yoCrudo);
  const hoy = hoyLaPaz();
  const [{ data: ctas, error: eCtas }, { data: trs, error: eTrs }, concil, arqueosR, firmas] = await Promise.all([
    supabase.rpc('erp_cuentas_propias'), supabase.rpc('erp_traspasos_lista'), supabase.rpc('erp_conciliaciones_lista'),
    supabase.rpc('erp_arqueos_lista'), leerAprobaciones(supabase),
  ]);
  if (eCtas) return <><AvisoLectura /><Encabezado titulo="Tesorería" /><Resultado error={mensajeLectura('las cuentas', eCtas)} /></>;
  const cuentas = (ctas ?? []) as CuentaPropia[];
  const activas = cuentas.filter((c) => c.activa);
  const cobertura = avisoCobertura(cuentas, concil.error ? null : new Set(((concil.data ?? []) as { cuenta_id: string; cerrada_en: string | null }[]).filter((x) => x.cerrada_en).map((x) => x.cuenta_id)));
  const traspasos = (trs ?? []) as Traspaso[];

  if (nuevo === 'cuenta' && yo.paga) {
    const { data: us } = await supabase.rpc('erp_usuarios_activos');
    const usuarios = (us ?? []) as Usuario[];
    return (
      <>
      <AvisoLectura />
      <PaginaFormulario volver="/erp/cuentas" origen="Tesorería" titulo="Nueva cuenta de la empresa" action={guardarCuentaPropia}
        ayuda="Bancos en bolivianos o dólares, y una caja por planta. Del banco se guardan solo los 4 últimos dígitos."
        resumen={<>
          <h2>Cuenta</h2>
          <Fila k="Saldo al crear" v="Cero, hasta anotar el saldo inicial" />
          <NotaFirma>Después se anota el saldo inicial, que aprueba el Gerente General.</NotaFirma>
          <BotonesResumen texto="Registrar cuenta" volver="/erp/cuentas" />
        </>}>
        <input type="hidden" name="volver" value="/erp/cuentas" />
        <Seccion n={1} titulo="Qué cuenta es">
          <div className="erp-rejilla">
            <div className="ancho"><Segmentado nombre="clase" etiqueta="Clase" opciones={[['banco', 'Banco'], ['caja', 'Caja (efectivo)']]} valor="banco" /></div>
            <label className="erp-campo">Nombre<input name="nombre" required maxLength={80} placeholder="Banco Unión, Caja Yacuiba…" /></label>
            <Segmentado nombre="moneda" etiqueta="Moneda" opciones={[['BOB', 'Bolivianos'], ['USD', 'Dólares']]} valor="BOB" />
          </div>
          <Condicional campo="clase" valores={['banco']}>
            <div className="erp-rejilla">
              <label className="erp-campo">4 últimos dígitos<input name="ultimos4" required inputMode="numeric" pattern="[0-9]{4}" maxLength={4} /></label>
              <label className="erp-campo">Tipo<select name="tipo" defaultValue="corriente"><option value="corriente">Corriente</option><option value="ahorro">Ahorro</option></select></label>
              <label className="erp-campo ancho">Titular <span className="erp-obligatorio">opcional</span><input name="titular" maxLength={120} /></label>
            </div>
          </Condicional>
        </Seccion>
        <Condicional campo="clase" valores={['caja']}>
          <Seccion n={2} titulo="Uso de la caja">
            <div className="erp-rejilla">
              <label className="erp-casilla ancho"><input type="checkbox" name="caja_cobros" value="si" /> Aquí entra el efectivo que se cobra a clientes</label>
              <label className="erp-casilla ancho"><input type="checkbox" name="caja_chica" value="si" /> Es la caja chica (fondo fijo, gastos menores)</label>
            </div>
            <Condicional campo="caja_chica" valores={['si']}>
              <div className="erp-rejilla">
                <label className="erp-campo">Fondo fijo (Bs)<input name="fondo_fijo" inputMode="decimal" defaultValue="10000" required /></label>
                <label className="erp-campo">Custodio<select name="custodio" required defaultValue="">
                  <option value="" disabled>Elija quién la guarda</option>
                  {usuarios.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}
                </select><small>No puede ser quien aprueba la reposición.</small></label>
              </div>
            </Condicional>
          </Seccion>
        </Condicional>
      </PaginaFormulario>
      </>
    );
  }

  if (nuevo === 'traspaso' && yo.paga) {
    const opcion = (c: CuentaPropia) => <option key={c.id} value={c.id}>{nombreCuenta(c)} ({c.moneda}) · {monto(num(c.saldo), c.moneda)}</option>;
    return (
      <>
      <AvisoLectura />
      <PaginaFormulario volver="/erp/cuentas" origen="Tesorería" titulo="Traspaso o cambio de dólares" action={registrarTraspaso}
        ayuda="Misma moneda: queda hecho al registrarlo. Monedas distintas: es un cambio de dólares y lo decide el Gerente General."
        resumen={<>
          <h2>Monto que sale</h2>
          <CifraViva modo="campo" campo="monto" grande />
          <Fila k="Misma moneda" v="Hecho al registrar" />
          <Fila k="Cambio de dólares" v="Decide el Gerente General" />
          <NotaFirma>En el cambio se anota después el tipo de cambio real; la diferencia con el oficial queda como diferencia de cambio.</NotaFirma>
          <BotonesResumen texto="Registrar" volver="/erp/cuentas" />
        </>}>
        <input type="hidden" name="volver" value="/erp/cuentas" />
        <Seccion n={1} titulo="De dónde a dónde">
          <div className="erp-rejilla">
            <label className="erp-campo">Sale de<select name="origen" required defaultValue=""><option value="" disabled>Elija la cuenta</option>
              {activas.filter((c) => c.fondo_fijo === null).map(opcion)}</select></label>
            <label className="erp-campo">Entra a<select name="destino" required defaultValue=""><option value="" disabled>Elija la cuenta</option>
              {activas.filter((c) => c.fondo_fijo === null).map(opcion)}</select><small>La caja chica se repone con su rendición.</small></label>
          </div>
        </Seccion>
        <Seccion n={2} titulo="Monto">
          <div className="erp-rejilla">
            <label className="erp-campo">Monto (en la moneda de la cuenta que sale)<input name="monto" required inputMode="decimal" placeholder="0,00" /></label>
            <label className="erp-campo">Comisión del banco <span className="erp-obligatorio">opcional</span><input name="comision" inputMode="decimal" placeholder="0,00" /><small>Solo en traspasos de la misma moneda. Sale de la cuenta de origen.</small></label>
            <label className="erp-campo">Fecha<input type="date" name="fecha" defaultValue={hoy} required /></label>
            <label className="erp-campo">Si es cambio, dónde<select name="lugar" defaultValue=""><option value="">No es cambio</option>
              <option value="banco">En el banco</option><option value="casa_cambio">En casa de cambio</option></select></label>
            <label className="erp-campo">Referencia <span className="erp-obligatorio">opcional</span><input name="referencia" maxLength={80} /></label>
            <label className="erp-campo ancho">Nota <span className="erp-obligatorio">opcional</span><textarea name="nota" maxLength={300} rows={2} /></label>
          </div>
        </Seccion>
      </PaginaFormulario>
      </>
    );
  }

  const sel = cuenta ? cuentas.find((c) => c.id === cuenta) : undefined;

  if (nuevo === 'movimiento' && sel && sel.clase === 'banco') {
    return (
      <>
      <AvisoLectura />
      <PaginaFormulario volver={`/erp/cuentas?cuenta=${sel.id}`} origen="Tesorería" titulo="Cargo o abono del banco" action={registrarMovBanco}
        ayuda={`Lo que el banco carga o abona por su cuenta en ${nombreCuenta(sel)}: comisiones, ITF, intereses.`}
        resumen={<>
          <h2>Monto</h2>
          <CifraViva modo="campo" campo="monto" moneda={sel.moneda} grande />
          <Fila k="Cuenta" v={nombreCuenta(sel)} />
          <BotonesResumen texto="Registrar" volver={`/erp/cuentas?cuenta=${sel.id}`} />
        </>}>
        <input type="hidden" name="volver" value={`/erp/cuentas?cuenta=${sel.id}`} />
        <input type="hidden" name="cuenta" value={sel.id} />
        <Seccion n={1} titulo="Movimiento">
          <div className="erp-rejilla">
            <label className="erp-campo">Tipo<select name="tipo">{Object.entries(TIPOS_MOV_BANCO).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
            <label className="erp-campo">Monto<input name="monto" required inputMode="decimal" placeholder="0,00" /></label>
            <label className="erp-campo">Fecha<input type="date" name="fecha" defaultValue={hoy} required /></label>
            <label className="erp-campo ancho">Concepto<input name="concepto" required minLength={3} maxLength={200} placeholder="Como figura en el extracto" /></label>
          </div>
        </Seccion>
      </PaginaFormulario>
      </>
    );
  }

  const comprobar = comprobacion((concil.data ?? []) as Concil[], (arqueosR.data ?? []) as Arqueo[]);
  const enCurso = firmas.filter((f) => ['pago', 'cobro', 'cambio', 'saldo_inicial', 'rendicion', 'arqueo'].includes(f.clase));
  let movs: Movimiento[] = [];
  let eMovs: { message: string; code?: string } | null = null;
  if (sel) {
    const desde = dias === 'todo' ? null : (() => { const d = new Date(`${hoy}T12:00:00`); d.setDate(d.getDate() - Number(dias)); return d.toISOString().slice(0, 10); })();
    const { data, error: e } = await completas<Movimiento>((d, h) => supabase.rpc('erp_movimientos_cuenta', { p_cuenta: sel.id, p_desde: desde, p_hasta: null }).range(d, h));
    movs = (data ?? []).slice().reverse();
    eMovs = e;
  }

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Tesorería" ayuda="Bancos y cajas: cuánto dice el libro y cuánto se comprobó con el extracto o el arqueo.">
        {yo.registra && <Link href="/erp/pagos?nuevo=1&tipo=anticipo&volver=%2Ferp%2Fcuentas" className="boton secundario erp-boton-link">Registrar anticipo</Link>}
        {yo.registra && <Link href="/erp/pagos?nuevo=1&volver=%2Ferp%2Fcuentas" className="boton secundario erp-boton-link">Registrar pago</Link>}
        {ventasYo.factura && <Link href="/erp/tesoreria/cobros?nuevo=cobro&volver=%2Ferp%2Fcuentas" className="boton erp-boton-link">Registrar cobro</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>El saldo de cada cuenta se arma con su saldo inicial aprobado, los cobros confirmados, los pagos hechos, los traspasos, los cargos del banco y, en caja, los gastos de caja chica y los ajustes de arqueo. El efectivo cobrado entra a la caja marcada para cobros.</p>
        <p>El cambio de dólares lo decide el Gerente General (banco o casa de cambio). Al hacerse se anota el tipo de cambio real; la diferencia con el oficial del día queda como diferencia de cambio.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error ?? (eTrs ? mensajeLectura('los traspasos', eTrs) : eMovs ? mensajeLectura('los movimientos de la cuenta', eMovs) : undefined)} />
      {cobertura && <p className="mensaje-aviso" role="status">{cobertura}</p>}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Cuentas y cajas</h2>
          {yo.paga && <Link href="/erp/cuentas?nuevo=traspaso" className="boton boton-chico secundario erp-boton-link">Traspaso o cambio</Link>}
          {yo.paga && <Link href="/erp/cuentas?nuevo=cuenta" className="boton boton-chico secundario erp-boton-link">Nueva cuenta</Link>}</div>
        {cuentas.length === 0 ? <p className="erp-vacio">Todavía no hay cuentas de la empresa.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla erp-cartera">
              <thead><tr><th>Cuenta o caja</th><th>Tipo</th><th className="num">Saldo en libro</th><th className="num">Extracto o arqueo</th><th className="num">Diferencia</th><th>Fecha</th><th>Situación</th><th>Saldo inicial</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
              {MONEDAS_CARTERA.filter((m) => cuentas.some((c) => c.moneda === m)).map((m) => {
                const suyas = cuentas.filter((c) => c.moneda === m);
                const vivas = suyas.filter((c) => c.activa);
                const sin = vivas.filter((c) => comprobar(c).valor === null).length;
                return (
                <tbody key={m}>
                <tr className="erp-cartera-moneda"><th colSpan={9} scope="rowgroup">{NOMBRE_MONEDA[m]}</th></tr>
                {suyas.map((c) => { const x = comprobar(c); return (
                  <tr key={c.id} aria-current={c.id === cuenta ? 'true' : undefined}>
                    <td><strong>{nombreCuenta(c)}</strong>{!c.activa ? <span className="erp-secundario">Inactiva</span> : null}
                      {c.caja_cobros ? <span className="erp-secundario">Recibe el efectivo cobrado</span> : null}
                      {c.fondo_fijo !== null ? <span className="erp-secundario">Caja chica · custodio {c.custodio ?? '—'}</span> : null}</td>
                    <td>{c.clase === 'banco' ? 'Banco' : 'Caja'}</td>
                    <td className="num"><strong>{monto(num(c.saldo), c.moneda)}</strong></td>
                    <td className="num">{x.valor === null ? <span className="ayuda">{c.clase === 'banco' ? 'Sin extracto' : 'Sin arqueo'}</span> : monto(x.valor, c.moneda)}</td>
                    <td className={`num${x.diferencia ? ' erp-vencido' : ''}`}>{x.diferencia === null ? <span className="ayuda">No se sabe</span> : monto(x.diferencia, c.moneda)}</td>
                    <td>{x.fecha ? fechaCorta(x.fecha) : '—'}</td>
                    <td className={x.tono === 'falta' ? 'erp-falta' : undefined}>{x.situacion}</td>
                    <td>{c.saldo_inicial_estado ? <Chip tono={tonoEstado(c.saldo_inicial_estado)}>{ESTADOS_CAJA[c.saldo_inicial_estado]}</Chip> : null}
                      {(!c.saldo_inicial_estado || c.saldo_inicial_estado === 'rechazado') && (yo.paga ? (
                        <form action={registrarSaldoInicial}>
                          <input type="hidden" name="cuenta" value={c.id} /><input type="hidden" name="volver" value="/erp/cuentas" />
                          <Confirmar texto="Anotar saldo inicial" titulo={`Saldo inicial de ${nombreCuenta(c)}`}
                            detalle="El saldo con el que la cuenta entra al sistema. Lo aprueba el Gerente General (si lo registra él, el Jefe adm. financiero)." confirmar="Registrar">
                            <label className="erp-campo">Fecha<input type="date" name="fecha" required defaultValue={hoy} /></label>
                            <label className="erp-campo">Saldo ({c.moneda})<input name="monto" required inputMode="decimal" /></label>
                          </Confirmar>
                        </form>
                      ) : <span className="ayuda">Sin anotar</span>)}</td>
                    <td><div className="erp-acciones-fila">
                      <Link href={`/erp/cuentas?cuenta=${c.id}`} className="boton boton-chico secundario erp-boton-link">Movimientos</Link>
                    </div></td>
                  </tr>
                ); })}
                <tr className="erp-cartera-total"><td colSpan={2}>Total {m === 'USD' ? 'USD' : 'Bs'}</td><td className="num">{monto(vivas.reduce((a, c) => a + num(c.saldo), 0), m)}</td>
                  <td colSpan={6}>{sin > 0 ? `${sin} ${sin === 1 ? 'cuenta' : 'cuentas'} sin comprobación` : 'Comprobadas a la fecha indicada'}</td></tr>
                </tbody>
                );
              })}
            </table>
          </div>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Operaciones en curso</h2><span className="ayuda">No cambian el saldo hasta ejecutarse o confirmarse.</span></div>
        {enCurso.length === 0 ? <p className="erp-vacio">No hay pagos, cobros ni cambios esperando firma.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Operación</th><th className="num">Importe</th><th>Registró</th><th>Aprueba o confirma</th><th></th></tr></thead>
              <tbody>
                {enCurso.slice(0, 30).map((f) => (
                  <tr key={`${f.clase}-${f.id}`}>
                    <td><strong>{CLASES_FIRMA[f.clase] ?? f.clase}{f.numero ? ` ${f.numero}` : ''}</strong><span className="erp-secundario">{f.tercero}</span></td>
                    <td className="num">{monto(num(f.monto), f.moneda)}</td><td>{f.registrado_por ?? '—'}<span className="erp-secundario">{fechaCorta(f.registrado_en)}</span></td>
                    <td>{f.puedo_aprobar ? <Chip tono="espera">Usted</Chip> : f.nivel}</td>
                    <td><Link href={f.puedo_aprobar ? '/erp/firmas' : enlaceAprobacion(f)}>{f.puedo_aprobar ? 'Revisar y firmar' : 'Ver'}</Link></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {sel && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza">
            <h2>Movimientos · {nombreCuenta(sel)}</h2>
            <nav className="segmento-estado" aria-label="Período">
              {DIAS.map(([k, v]) => <Link key={k} href={`/erp/cuentas?cuenta=${sel.id}&dias=${k}`} aria-current={dias === k ? 'page' : undefined}>{v}</Link>)}
            </nav>
            {sel.clase === 'banco' && yo.registra && <Link href={`/erp/cuentas?nuevo=movimiento&cuenta=${sel.id}`} className="boton boton-chico secundario erp-boton-link">Cargo o abono del banco</Link>}
          </div>
          {movs.length === 0 ? <p className="erp-vacio">Sin movimientos en el período.</p> : (
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th>Fecha</th><th>Concepto</th><th className="num">Entra</th><th className="num">Sale</th><th className="num">Saldo</th><th>Conciliado</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
                <tbody>
                  {movs.map((m) => (
                    <tr key={`${m.origen_tipo}-${m.origen_id}-${m.entrada ?? m.salida}`}>
                      <td>{fechaCorta(m.fecha)}</td>
                      <td>{m.concepto}</td>
                      <td className="num">{m.entrada ? monto(num(m.entrada), sel.moneda) : ''}</td>
                      <td className="num">{m.salida ? monto(num(m.salida), sel.moneda) : ''}</td>
                      <td className="num"><strong>{monto(num(m.saldo), sel.moneda)}</strong></td>
                      <td>{m.conciliado ? <Chip tono="ok">Sí</Chip> : sel.clase === 'banco' ? <Chip>No</Chip> : null}</td>
                      <td>{m.origen_tipo === 'banco' && !m.conciliado && yo.registra ? (
                        <Menu>
                          <form action={anularMovBanco}>
                            <input type="hidden" name="id" value={m.origen_id} /><input type="hidden" name="volver" value={`/erp/cuentas?cuenta=${sel.id}`} />
                            <Confirmar texto="Anular" peligro motivo titulo="Anular movimiento del banco" detalle="Deja de contar en el saldo." confirmar="Anular" />
                          </form>
                        </Menu>
                      ) : null}</td>
                    </tr>
                  ))}
                </tbody>
                <tfoot>
                  <tr>
                    <td colSpan={2}>{movs.length} {movs.length === 1 ? 'movimiento' : 'movimientos'}</td>
                    <td className="num">{monto(movs.reduce((a, m) => a + num(m.entrada), 0), sel.moneda)}</td>
                    <td className="num">{monto(movs.reduce((a, m) => a + num(m.salida), 0), sel.moneda)}</td>
                    <td colSpan={3}></td>
                  </tr>
                </tfoot>
              </table>
            </div>
          )}
        </section>
      )}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Traspasos y cambios</h2></div>
        {traspasos.length === 0 ? <p className="erp-vacio">Todavía no hay traspasos ni cambios.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Fecha</th><th>Qué</th><th className="num">Sale</th><th className="num">Entra</th><th>Estado</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
              <tbody>
                {traspasos.slice(0, 50).map((t) => (
                  <tr key={t.id}>
                    <td><strong>{t.numero}</strong></td>
                    <td>{fechaCorta(t.fecha)}</td>
                    <td>{TIPO_TRASPASO[t.tipo]}<span className="erp-secundario">{t.origen} → {t.destino}</span>
                      {t.lugar ? <span className="erp-secundario">{t.lugar === 'banco' ? 'En el banco' : 'En casa de cambio'}</span> : null}
                      {t.tc_real ? <span className="erp-secundario">TC real {num(t.tc_real).toFixed(2)} · oficial {num(t.tc_oficial).toFixed(2)} · dif. de cambio {monto(num(t.dif_cambio_bs), 'BOB')}</span> : null}
                      {t.referencia ? <span className="erp-secundario">Ref. {t.referencia}</span> : null}</td>
                    <td className="num">{monto(num(t.monto_origen), t.mon_origen)}</td>
                    <td className="num">{t.monto_destino ? monto(num(t.monto_destino), t.mon_destino) : '—'}</td>
                    <td><Chip tono={tonoEstado(t.estado)}>{ESTADOS_CAJA[t.estado] ?? t.estado}</Chip>
                      {t.estado === 'registrado' && !t.puedo_decidir ? <span className="erp-secundario">Decide el Gerente General</span> : null}
                      {t.motivo ? <span className="erp-secundario">{t.motivo}</span> : null}</td>
                    <td><div className="erp-acciones-fila">
                      {t.puedo_decidir && <Decidir clase="cambio" id={t.id} volver="/erp/cuentas" que={`el cambio ${t.numero}`} />}
                      {t.puedo_hacer && (
                        <form action={cambioHecho}>
                          <input type="hidden" name="id" value={t.id} /><input type="hidden" name="volver" value="/erp/cuentas" />
                          <Confirmar texto="Cambio hecho" claseBoton="boton boton-chico" titulo={`Cambio ${t.numero} hecho`}
                            detalle={`Sale ${monto(num(t.monto_origen), t.mon_origen)}. Anote el tipo de cambio real (Bs por dólar).`} confirmar="Registrar">
                            <label className="erp-campo">Tipo de cambio real<input name="tc" required inputMode="decimal" placeholder="6,96" /></label>
                            <label className="erp-campo">Referencia o comprobante<input name="referencia" maxLength={80} /></label>
                          </Confirmar>
                        </form>
                      )}
                      {yo.paga && !['anulado', 'rechazado'].includes(t.estado) && t.tipo !== 'reposicion' && (
                        <Menu>
                          <form action={anularTraspaso}>
                            <input type="hidden" name="id" value={t.id} /><input type="hidden" name="volver" value="/erp/cuentas" />
                            <Confirmar texto="Anular" peligro motivo titulo={`Anular ${(TIPO_TRASPASO[t.tipo] ?? t.tipo).toLowerCase()} ${t.numero}`} detalle="Deja de contar en los saldos." confirmar="Anular" />
                          </form>
                        </Menu>
                      )}
                    </div></td>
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
