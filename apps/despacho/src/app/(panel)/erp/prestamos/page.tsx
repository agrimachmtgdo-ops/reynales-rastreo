import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyLaPaz, nombreCuenta, num, type CuentaPropia } from '@/lib/erp';
import { fechaCorta, monto } from '@/lib/tesoreria';
import type { Moneda } from '@/lib/prevision';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Menu, type Tono } from '../Controles';
import CampoFecha from '../CampoFecha';
import Confirmar from '../Confirmar';
import BotonEnviar from '../Envio';
import SelectTercero from '../SelectTercero';
import { BotonesResumen, Fila, NotaFirma, PaginaFormulario, Seccion, Segmentado } from '../Formulario';
import { anularMovPrestamo, anularPrestamo, decidirPrestamo, desembolsarPrestamo, pagarCuota, registrarPrestamo } from '../acciones';

export const dynamic = 'force-dynamic';

type Prestamo = {
  id: string; numero: number; acreedor: string; unidad: string | null; contrato: string; moneda: Moneda; capital: number; tasa_anual: number | null; fecha: string; inicial: boolean; estado: string; motivo: string | null;
  recibido: number; saldo: number; proximo_vence: string | null; proximo_monto: number | null; vencido: number; registrado_por: string | null; puedo_decidir: boolean;
};
type Cuota = { id: string; numero: number; vence: string; capital: number; interes: number; cargos: number; falta_capital: number; falta_interes: number; falta_cargos: number };
type Mov = {
  id: string; numero: number; tipo: 'desembolso' | 'pago'; cuota: number | null; cuenta: string; fecha: string; capital: number; interes: number; cargos: number; monto: number; referencia: string;
  estado: string; motivo: string | null; por: string | null; conciliado: boolean;
};
type Ficha = { prestamo: Prestamo; nota: string | null; paga: boolean; gg: boolean; cuotas: Cuota[]; movimientos: Mov[] };

const TITULO = 'Préstamos';
const ESTADOS: Record<string, [string, Tono]> = { registrado: ['Por aprobar', 'espera'], aprobado: ['Aprobado', 'ok'], rechazado: ['Rechazado', 'error'], anulado: ['Anulado', 'error'] };
const Estado = ({ e }: { e: string }) => <Chip tono={ESTADOS[e]?.[1]}>{ESTADOS[e]?.[0] ?? e}</Chip>;
const faltaDe = (c: Cuota) => num(c.falta_capital) + num(c.falta_interes) + num(c.falta_cargos);
const campo = (n: number) => String(num(n)).replace('.', ',');

/** Tesorería › Préstamos (F7): lo que la empresa recibe de terceros, su plan de cuotas y lo pagado de capital, interés y cargos. */
export default async function PaginaPrestamos({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; id?: string; nuevo?: string }> }) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('fin_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo={TITULO} /></>;
  const yo = yoCrudo as { ve: boolean; registra: boolean; restringido: boolean };
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  const id = q.id && /^[0-9a-f-]{36}$/i.test(q.id) ? q.id : null;

  if (q.nuevo === '1') {
    const [ters, unis] = await Promise.all([supabase.rpc('erp_terceros', { p_buscar: null }), supabase.rpc('fin_unidades')]);
    return (
      <><AvisoLectura /><Nuevo terceros={(ters.data ?? []) as never} unidades={(unis.data ?? []) as { id: string; nombre: string }[]} restringido={yo.restringido} error={q.error} /></>
    );
  }

  const [listaR, fichaR] = await Promise.all([supabase.rpc('tes_prestamos_lista'), id ? supabase.rpc('tes_prestamo_ver', { p_id: id }) : Promise.resolve({ data: null, error: null })]);
  const falla = listaR.error ?? fichaR.error;
  if (falla) return <><AvisoLectura /><FaltaMigracion error={falla} titulo={TITULO} /></>;
  const ficha = fichaR.data as Ficha | null;
  if (ficha) {
    const { data: ctas } = ficha.paga ? await supabase.rpc('erp_cuentas_propias') : { data: [] };
    return <><AvisoLectura /><Detalle f={ficha} cuentas={((ctas ?? []) as CuentaPropia[]).filter((c) => c.activa && c.fondo_fijo === null && c.moneda === ficha.prestamo.moneda)} ok={q.ok} error={q.error} /></>;
  }
  const lista = (listaR.data ?? []) as Prestamo[];

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Dinero que la empresa recibe prestado y devuelve en cuotas.">
        <Link href="/erp/prestamos?nuevo=1" className="boton erp-boton-link">Registrar préstamo</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Administración registra el préstamo con su plan de cuotas y lo aprueba el Gerente General. Recién entonces se puede recibir el dinero y pagar las cuotas.</p>
        <p>Solo el capital baja la deuda. El interés y los cargos salen de la cuenta sin reducirla.</p>
        <p>Un préstamo recibido antes de usar el sistema se registra como inicial: reconoce lo que falta devolver sin sumar dinero a ninguna cuenta.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error ?? (id ? 'Ese préstamo no existe o no tiene acceso a su planta.' : undefined)} />
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {lista.length === 0 ? <p className="erp-vacio">No hay préstamos registrados.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Préstamo</th><th>Acreedor</th><th className="num">Capital</th><th className="num">Por devolver</th><th>Próxima cuota</th><th className="num">Vencido</th><th>Estado</th></tr></thead>
            <tbody>{lista.map((p) => (
              <tr key={p.id}><td><Link href={`/erp/prestamos?id=${p.id}`}><strong>Préstamo {p.numero}</strong></Link><span className="erp-secundario">{p.contrato}{p.unidad ? ` · ${p.unidad}` : ''}</span></td><td>{p.acreedor}</td>
                <td className="num">{monto(num(p.capital), p.moneda)}</td><td className="num"><strong>{p.estado === 'aprobado' ? monto(num(p.saldo), p.moneda) : '—'}</strong></td>
                <td>{p.proximo_vence ? <>{fechaCorta(p.proximo_vence)}<span className="erp-secundario">{monto(num(p.proximo_monto), p.moneda)}</span></> : '—'}</td>
                <td className={`num${num(p.vencido) > 0 ? ' erp-vencido' : ''}`}>{num(p.vencido) > 0 ? monto(num(p.vencido), p.moneda) : '—'}</td><td><Estado e={p.estado} /></td></tr>
            ))}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}

function Nuevo({ terceros, unidades, restringido, error }: { terceros: { id: string; nombre: string; documento: string | null; roles: string[] }[]; unidades: { id: string; nombre: string }[]; restringido: boolean; error?: string }) {
  return (
    <>
      <Resultado error={error} />
      <PaginaFormulario volver="/erp/prestamos" origen="Préstamos" titulo="Registrar préstamo" action={registrarPrestamo} ayuda="Con el contrato y el plan de pagos del acreedor a la vista."
        resumen={<><h2>Qué pasa después</h2><Fila k="Aprueba" v="Gerente General" /><Fila k="Recibe y paga" v="Jefatura administrativa financiera" />
          <NotaFirma>El plan aprobado autoriza sus cuotas. Un interés mayor que el del plan lo registra el Gerente General.</NotaFirma><BotonesResumen texto="Registrar préstamo" volver="/erp/prestamos" /></>}>
        <input type="hidden" name="volver" value="/erp/prestamos" />
        <Seccion n={1} titulo="Contrato"><div className="erp-rejilla">
          <SelectTercero terceros={terceros} etiqueta="Quién presta" />
          <label className="erp-campo">Contrato o referencia<input name="contrato" required maxLength={80} /></label>
          <CampoFecha nombre="fecha" etiqueta="Fecha del contrato" />
          <label className="erp-campo">Planta<select name="unidad" required={restringido} defaultValue=""><option value="">{restringido ? 'Elija…' : 'Sin planta'}</option>{unidades.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}</select></label>
          <Segmentado nombre="inicial" etiqueta="El dinero" valor="no" opciones={[['no', 'Entra ahora'], ['si', 'Entró antes de usar el sistema']]} />
        </div></Seccion>
        <Seccion n={2} titulo="Importe"><div className="erp-rejilla">
          <Segmentado nombre="moneda" etiqueta="Moneda" valor="BOB" opciones={[['BOB', 'Bolivianos'], ['USD', 'Dólares']]} />
          <label className="erp-campo">Capital<input name="capital" required inputMode="decimal" placeholder="0,00" /><small>Si es anterior al sistema, solo lo que falta devolver.</small></label>
          <label className="erp-campo">Tasa anual, % <span className="erp-obligatorio">opcional</span><input name="tasa" inputMode="decimal" placeholder="0,00" /><small>Informativa: el interés sale del plan de cuotas.</small></label>
        </div></Seccion>
        <Seccion n={3} titulo="Plan de cuotas" nota="El capital de las cuotas debe sumar el capital del préstamo">
          <label className="erp-campo ancho">Una cuota por línea: fecha, capital, interés y cargos
            <textarea name="cuotas" required rows={8} placeholder={'30/01/2027  4.000,00  200,00\n28/02/2027  6.000,00  120,00  15,00'} /><small>Puede pegarlo desde Excel. Interés y cargos pueden faltar.</small></label>
          <label className="erp-campo ancho">Nota <span className="erp-obligatorio">opcional</span><textarea name="nota" maxLength={300} rows={2} /></label>
        </Seccion>
      </PaginaFormulario>
    </>
  );
}

function Detalle({ f, cuentas, ok, error }: { f: Ficha; cuentas: CuentaPropia[]; ok?: string; error?: string }) {
  const p = f.prestamo;
  const ruta = `/erp/prestamos?id=${p.id}`;
  const hoy = hoyLaPaz();
  const porRecibir = p.inicial ? 0 : num(p.capital) - num(p.recibido);
  const abierto = p.estado === 'aprobado';
  const ocultos = (id: string) => <><input type="hidden" name="id" value={id} /><input type="hidden" name="volver" value={ruta} /></>;
  const cuenta = <label className="erp-campo">Cuenta<select name="cuenta" required defaultValue=""><option value="" disabled>Elija la cuenta</option>{cuentas.map((c) => <option key={c.id} value={c.id}>{nombreCuenta(c)} · {monto(num(c.saldo), c.moneda)}</option>)}</select></label>;
  const referencia = <label className="erp-campo">Comprobante o referencia<input name="referencia" required maxLength={80} /></label>;
  return (
    <>
      <Encabezado titulo={`Préstamo ${p.numero}`} ayuda={<><Link href="/erp/prestamos">Préstamos</Link> · {p.acreedor} · {p.contrato} · {fechaCorta(p.fecha)}</>}>
        <Estado e={p.estado} />
        {p.puedo_decidir ? <div className="erp-decidir">
          <form action={decidirPrestamo}>{ocultos(p.id)}<BotonEnviar texto="Aprobar" className="boton boton-chico" name="decision" value="aprobar" /></form>
          <form action={decidirPrestamo}>{ocultos(p.id)}<input type="hidden" name="decision" value="rechazar" /><Confirmar texto="Rechazar" titulo="Rechazar préstamo" detalle="Quien lo registró verá el motivo." confirmar="Rechazar" peligro motivo /></form>
        </div> : null}
        {abierto && porRecibir > 0 && f.paga ? (
          <form action={desembolsarPrestamo}>{ocultos(p.id)}
            <Confirmar texto="Registrar ingreso" claseBoton="boton boton-chico" titulo="Ingreso del préstamo" detalle={`Falta recibir ${monto(porRecibir, p.moneda)}.`} confirmar="Registrar">
              {cuenta}<CampoFecha nombre="fecha" etiqueta="Fecha" valor={hoy} max={hoy} /><label className="erp-campo">Monto<input name="monto" required inputMode="decimal" defaultValue={campo(porRecibir)} /></label>{referencia}
            </Confirmar></form>
        ) : null}
        {(p.estado === 'registrado' || (abierto && f.gg)) && !f.movimientos.some((m) => m.estado === 'hecho') ? <Menu><form action={anularPrestamo}>{ocultos(p.id)}<Confirmar texto="Anular préstamo" titulo="Anular préstamo" confirmar="Anular" peligro motivo /></form></Menu> : null}
      </Encabezado>
      <Resultado ok={ok} error={error} />
      {p.motivo && p.estado !== 'aprobado' ? <p className="erp-aviso espera">Motivo: {p.motivo}</p> : null}
      {p.estado === 'registrado' && !p.puedo_decidir ? <p className="erp-aviso espera">Registrado por {p.registrado_por ?? 'otra persona'}. Espera la decisión del Gerente General.</p> : null}
      <section className="erp-cifras" aria-label="Saldos">
        <div className="erp-cifra"><span>Capital</span><strong>{monto(num(p.capital), p.moneda)}</strong><small>{p.tasa_anual ? `${campo(p.tasa_anual)} % anual` : null}</small></div>
        <div className="erp-cifra"><span>{p.inicial ? 'Recibido antes del sistema' : 'Recibido'}</span><strong>{monto(num(p.recibido), p.moneda)}</strong></div>
        <div className="erp-cifra"><span>Capital por devolver</span><strong>{abierto ? monto(num(p.saldo), p.moneda) : '—'}</strong></div>
        <div className={`erp-cifra${num(p.vencido) > 0 ? ' alerta' : ''}`}><span>Cuotas vencidas</span><strong>{monto(num(p.vencido), p.moneda)}</strong></div>
      </section>
      {f.nota ? <p className="erp-corte">{f.nota}</p> : null}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Plan de cuotas</h2></div>
        <div className="erp-tabla-envoltura"><table className="erp-tabla">
          <thead><tr><th>Cuota</th><th>Vence</th><th className="num">Capital</th><th className="num">Interés</th><th className="num">Cargos</th><th className="num">Falta pagar</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
          <tbody>{f.cuotas.map((c) => {
            const falta = faltaDe(c);
            return (
              <tr key={c.id}><td><strong>{c.numero}</strong></td><td>{fechaCorta(c.vence)}{abierto && falta > 0 && c.vence < hoy ? <> <Chip tono="error">Vencida</Chip></> : null}</td>
                <td className="num">{monto(num(c.capital), p.moneda)}</td><td className="num">{monto(num(c.interes), p.moneda)}</td><td className="num">{monto(num(c.cargos), p.moneda)}</td>
                <td className="num">{falta > 0 ? <strong>{monto(falta, p.moneda)}</strong> : <Chip tono="ok">Pagada</Chip>}</td>
                <td>{abierto && falta > 0 && f.paga && num(p.recibido) > 0 ? (
                  <form action={pagarCuota}><input type="hidden" name="cuota" value={c.id} /><input type="hidden" name="volver" value={ruta} />
                    <Confirmar texto="Pagar" titulo={`Pagar la cuota ${c.numero}`} detalle="Solo el capital baja la deuda." confirmar="Registrar pago">
                      {cuenta}<CampoFecha nombre="fecha" etiqueta="Fecha" valor={hoy} max={hoy} />
                      <label className="erp-campo">Capital<input name="capital" inputMode="decimal" defaultValue={campo(c.falta_capital)} /></label>
                      <label className="erp-campo">Interés<input name="interes" inputMode="decimal" defaultValue={campo(c.falta_interes)} /></label>
                      <label className="erp-campo">Cargos<input name="cargos" inputMode="decimal" defaultValue={campo(c.falta_cargos)} /></label>{referencia}
                    </Confirmar></form>
                ) : null}</td></tr>
            );
          })}</tbody>
        </table></div>
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Movimientos</h2></div>
        {f.movimientos.length === 0 ? <p className="erp-vacio">Todavía no se recibió ni se pagó nada.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Fecha</th><th>Qué</th><th className="num">Capital</th><th className="num">Interés y cargos</th><th className="num">Total</th><th>Estado</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
            <tbody>{f.movimientos.map((m) => (
              <tr key={m.id}><td>{fechaCorta(m.fecha)}</td><td>{m.tipo === 'desembolso' ? 'Ingreso del préstamo' : `Pago de la cuota ${m.cuota}`}<span className="erp-secundario">{m.cuenta} · {m.referencia}{m.por ? ` · ${m.por}` : ''}</span></td>
                <td className="num">{monto(num(m.capital), p.moneda)}</td><td className="num">{m.tipo === 'pago' ? monto(num(m.interes) + num(m.cargos), p.moneda) : '—'}</td><td className="num"><strong>{monto(num(m.monto), p.moneda)}</strong></td>
                <td>{m.estado === 'anulado' ? <><Chip tono="error">Anulado</Chip><span className="erp-secundario">{m.motivo}</span></> : m.conciliado ? <Chip tono="ok">Conciliado</Chip> : <Chip>Hecho</Chip>}</td>
                <td>{m.estado === 'hecho' && !m.conciliado && f.paga ? <Menu><form action={anularMovPrestamo}>{ocultos(m.id)}<Confirmar texto="Anular" titulo="Anular movimiento" detalle="Deja de contar en la cuenta y en la deuda." confirmar="Anular" peligro motivo /></form></Menu> : null}</td></tr>
            ))}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
