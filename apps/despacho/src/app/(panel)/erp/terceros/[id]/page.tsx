import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { fechaHoraBo } from '@/lib/fechas';
import { ESTADOS, ESTADOS_COBRO, hoyLaPaz, leerYo, ROLES_TERCERO } from '@/lib/erp';
import { RUBROS } from '@/lib/consolidado';
import { conFiltros } from '@/lib/carteras';
import { antiguedad, NOMBRE_CLASE, operacionesDe, PESTANAS_FICHA, TRAMOS, type Ficha, type MovimientoEstado, type Operacion, type Partida, type PestanaFicha } from '@/lib/ficha';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { veFinanzasErp } from '@/lib/menu';
import { Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import Confirmar from '../../Confirmar';
import { Segmentado } from '../../Formulario';
import FormTercero, { type DatosTercero } from '../FormTercero';
import { Chip, tonoEstado } from '../../Controles';
import CampoFecha from '../../CampoFecha';
import Imprimir from '../../Imprimir';
import { aplicarAnticipo, quitarAnticipo, registrarCuenta } from '../../acciones';

export const dynamic = 'force-dynamic';

type Moneda = 'BOB' | 'USD';
type Aplicado = { id: string; anticipo: string; documento: string; moneda: Moneda; monto: number; fecha: string };
const cifra = (n: number | string | null, m: Moneda | null) => (n === null || !m ? '—' : monto(Number(n), m));
const FECHA = /^\d{4}-\d{2}-\d{2}$/;
const nombreEstado = (o: Operacion) => (o.tipo === 'cobro' ? ESTADOS_COBRO[o.estado] : ESTADOS[o.estado]) ?? o.estado.charAt(0).toUpperCase() + o.estado.slice(1).replace(/_/g, ' ');

/** Ficha única del tercero (F2): saldos sin compensar, documentos, estado de cuenta e historial; y sus datos. */
export default async function PaginaTercero({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string; error?: string; ver?: string; lado?: string; moneda?: string; desde?: string; hasta?: string }>;
}) {
  const { id } = await params;
  const q = await searchParams;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const [{ data: yoCrudo, error: eYo }, { data: finCrudo }, { data: permisos }] = await Promise.all([supabase.rpc('erp_yo'), supabase.rpc('fin_yo'), consultarPermisosYModulos(supabase)]);
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Tercero" /></>;
  const yo = leerYo(yoCrudo);
  const fin = (finCrudo ?? { ve: false, registra: false, restringido: false }) as { ve: boolean; registra: boolean; restringido: boolean };
  if (!yo.terceros && !yo.acceso && !fin.ve) return <><AvisoLectura /><SinAcceso titulo="Tercero" /></>;
  const datos = yo.terceros ? <Datos id={id} soloCliente={!veFinanzasErp(permisos)} yo={yo} /> : null;
  // Comercial y despacho registran terceros, pero no ven sus saldos.
  if (!fin.ve) return <><AvisoLectura /><Resultado ok={q.ok} error={q.error} />{datos}</>;

  const { data, error } = await supabase.rpc('fin_ficha', { p_tercero: id, p_corte: null });
  if (error?.message === 'Ese tercero no existe.') notFound();
  if (error) return <><AvisoLectura /><Resultado ok={q.ok} error={q.error} /><p className="erp-aviso error" role="alert">{mensajeError(error)}</p>{datos}</>;
  const f = data as Ficha;
  const pestanas = PESTANAS_FICHA.filter(([k]) => k !== 'datos' || datos);
  const ver: PestanaFicha = pestanas.find(([k]) => k === q.ver)?.[0] ?? 'resumen';
  const ruta = `/erp/terceros/${id}`;
  const cuenta = (n: PestanaFicha) => (['resumen', 'estado', 'vencimientos', 'historial', 'datos'].includes(n) ? null : operacionesDe(n, f.operaciones).length);
  const pagar = conFiltros('/erp/pagos', { nuevo: '1', tercero: id, moneda: f.saldos.find((s) => s.rubro === 'por_pagar')?.moneda, volver: ruta });
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={f.nombre} ayuda={`${f.documento ? `NIT o CI ${f.documento}` : 'Falta el NIT o CI'} · Saldos al ${fechaCorta(f.corte)}, actualizados a las ${fechaHoraBo(f.hora).slice(11)}`}>
        {yo.registra && f.saldos.some((s) => s.rubro === 'por_pagar') ? <Link href={pagar} className="boton secundario erp-boton-link">Registrar pago</Link> : null}
        <Link href="/erp/terceros" className="boton secundario erp-boton-link">Terceros</Link>
      </Encabezado>
      <Resultado ok={q.ok} error={q.error} />
      <p className="erp-roles">{f.roles.length ? f.roles.map((r) => <Chip key={r}>{ROLES_TERCERO[r] ?? r}</Chip>) : <Chip tono="espera">Sin papel asignado</Chip>}</p>
      <nav className="erp-subpestanas erp-ficha-pestanas erp-no-imprimir" aria-label="Ficha del tercero">
        {pestanas.map(([k, t]) => <Link key={k} href={k === 'resumen' ? ruta : `${ruta}?ver=${k}`} aria-current={ver === k ? 'page' : undefined}>{t}{cuenta(k) ? <small> {cuenta(k)}</small> : null}</Link>)}
      </nav>
      {ver === 'resumen' ? <Resumen f={f} ruta={ruta} />
        : ver === 'estado' ? <Estado f={f} ruta={ruta} q={q} />
        : ver === 'vencimientos' ? <Vencimientos f={f} />
        : ver === 'datos' ? datos
        : <>
          {ver === 'anticipos' ? <Anticipos f={f} ruta={ruta} registra={fin.registra} /> : null}
          <Operaciones titulo={PESTANAS_FICHA.find(([k]) => k === ver)![1]} ops={operacionesDe(ver, f.operaciones)} historial={ver === 'historial'} archivo={ver === 'comprobantes' && !fin.restringido} />
        </>}
    </>
  );
}

function Resumen({ f, ruta }: { f: Ficha; ruta: string }) {
  const grupos = [['Nos debe', ['por_cobrar']], ['Le debemos', ['por_pagar', 'productores', 'prestamos']], ['Anticipos sin aplicar', ['anticipos_clientes', 'anticipos_proveedores', 'anticipos_productores']], ['Cheques por acreditar', ['cheques']]] as const;
  const hay = f.saldos.length > 0;
  return (
    <>
      <section className="erp-cifras" aria-label="Saldos">
        {grupos.map(([t, rubros]) => {
          const suyos = f.saldos.filter((s) => (rubros as readonly string[]).includes(s.rubro));
          return <div key={t} className="erp-cifra"><span>{t}</span>{suyos.length ? suyos.map((s) => <strong key={s.rubro + s.moneda}>{cifra(s.importe, s.moneda)}<small className="erp-secundario">{[rubros.length > 1 ? RUBROS[s.rubro] : null, Number(s.vencido) > 0 && t !== 'Cheques por acreditar' ? `Vencido: ${cifra(s.vencido, s.moneda)}` : null].filter(Boolean).join(' · ')}</small></strong>) : <strong>—</strong>}</div>;
        })}
      </section>
      {f.saldos.some((s) => s.rubro === 'por_cobrar') && f.saldos.some((s) => s.rubro === 'por_pagar') ? <p className="erp-aviso espera">Es cliente y proveedor. Lo que debe y lo que se le debe se muestran por separado y no se compensan.</p> : null}
      {hay ? <Abiertas titulo="Documentos con saldo" filas={f.abiertas} /> : <section className="erp-tarjeta"><p>No tiene saldos pendientes. <Link href={`${ruta}?ver=historial`}>Ver historial</Link></p></section>}
    </>
  );
}

function Abiertas({ titulo, filas }: { titulo: string; filas: Partida[] }) {
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>{titulo}</h2></div>
      <div className="erp-tabla-envoltura"><table className="erp-tabla">
        <thead><tr><th>Concepto</th><th>Documento</th><th>Planta</th><th>Fecha</th><th>Vence</th><th className="num">Importe</th><th className="num">Saldo</th></tr></thead>
        <tbody>{filas.map((p, i) => (
          <tr key={i}><td>{RUBROS[p.rubro] ?? p.rubro}</td><td><Doc tipo={p.origen_tipo} id={p.origen_id} texto={p.documento ?? '—'} /><span className="erp-secundario">{p.alias}</span></td><td>{p.unidad ?? <Chip tono="espera">Sin planta</Chip>}</td>
            <td>{fechaCorta(p.fecha)}</td><td>{fechaCorta(p.vence)}</td><td className="num">{cifra(p.importe, p.moneda)}</td><td className="num"><strong>{cifra(p.saldo, p.moneda)}</strong></td></tr>
        ))}</tbody>
      </table></div>
    </section>
  );
}

const CON_RASTRO = ['factura', 'cobro', 'nota_credito', 'compra', 'soya', 'flete', 'estiba', 'pago', 'apertura'];
function Doc({ tipo, id, texto }: { tipo: string; id: string | null; texto: string }) {
  return id && CON_RASTRO.includes(tipo) ? <Link href={`/erp/documento?tipo=${tipo}&id=${id}`}>{texto}</Link> : <>{texto}</>;
}

function Operaciones({ titulo, ops, historial, archivo }: { titulo: string; ops: Operacion[]; historial: boolean; archivo: boolean }) {
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>{titulo}</h2></div>
      {ops.length === 0 ? <p className="erp-vacio">No hay registros.</p> : (
        <div className="erp-tabla-envoltura"><table className="erp-tabla">
          <thead><tr><th>Fecha</th><th>Tipo</th><th>Documento</th><th>Planta</th><th>Vence</th><th className="num">Importe</th><th>Estado</th>{historial ? <th>Registró</th> : null}{archivo ? <th>Comprobante</th> : null}</tr></thead>
          <tbody>{ops.map((o) => (
            <tr key={o.tipo + o.id}><td>{fechaCorta(o.fecha)}</td><td>{NOMBRE_CLASE[o.clase]}</td><td><Doc tipo={o.tipo} id={o.id} texto={o.documento} /><span className="erp-secundario">{o.detalle}</span></td>
              <td>{o.unidad ?? <Chip tono="espera">Sin planta</Chip>}</td><td>{fechaCorta(o.vence)}</td><td className="num">{cifra(o.importe, o.moneda)}</td><td><Chip tono={tonoEstado(o.estado)}>{nombreEstado(o)}</Chip></td>
              {historial ? <td>{o.quien ?? '—'}<span className="erp-secundario">{fechaHoraBo(o.registrado_en)}</span></td> : null}
              {archivo ? <td><a href={`/erp/documento/archivo?tipo=${o.tipo}&id=${o.id}`} target="_blank" rel="noreferrer">Abrir</a></td> : null}</tr>
          ))}</tbody>
        </table></div>
      )}
    </section>
  );
}

function Vencimientos({ f }: { f: Ficha }) {
  const filas = antiguedad(f.abiertas, f.corte);
  return (
    <>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Antigüedad de saldos</h2></div>
        {filas.length === 0 ? <p className="erp-vacio">No tiene documentos pendientes.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Concepto</th><th>Moneda</th>{TRAMOS.map((t) => <th key={t} className="num">{t}</th>)}<th className="num">Total</th></tr></thead>
            <tbody>{filas.map((x) => <tr key={x.rubro + x.moneda}><td>{RUBROS[x.rubro]}</td><td>{x.moneda}</td>{x.tramos.map((v, i) => <td key={i} className="num">{v ? cifra(v, x.moneda) : '—'}</td>)}<td className="num"><strong>{cifra(x.total, x.moneda)}</strong></td></tr>)}</tbody>
          </table></div>
        )}
      </section>
      {filas.length > 0 ? <Abiertas titulo="Por vencimiento" filas={f.abiertas.filter((p) => p.rubro === 'por_cobrar' || p.rubro === 'por_pagar').sort((a, b) => (a.vence ?? '9').localeCompare(b.vence ?? '9'))} /> : null}
    </>
  );
}

async function Anticipos({ f, ruta, registra }: { f: Ficha; ruta: string; registra: boolean }) {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.rpc('fin_anticipos_aplicados_lista', { p_tercero: f.id });
  const aplicados = (data ?? []) as Aplicado[];
  const libres = f.abiertas.filter((p) => p.rubro.startsWith('anticipos_'));
  const docs = f.abiertas.filter((p) => p.rubro === 'por_pagar' && p.origen_id && p.origen_tipo !== 'ajuste_cierre');
  const volver = `${ruta}?ver=anticipos`;
  return (
    <>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Sin aplicar</h2></div>
        {libres.length === 0 ? <p className="erp-vacio">No tiene anticipos por aplicar.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Concepto</th><th>Documento</th><th>Planta</th><th>Fecha</th><th className="num">Recibido o entregado</th><th className="num">Sin aplicar</th><th /></tr></thead>
            <tbody>{libres.map((p, i) => {
              const suyos = docs.filter((d) => d.moneda === p.moneda && d.unidad === p.unidad);
              return (
                <tr key={i}><td>{RUBROS[p.rubro]}</td><td><Doc tipo={p.origen_tipo} id={p.origen_id} texto={p.documento ?? '—'} /></td><td>{p.unidad ?? <Chip tono="espera">Sin planta</Chip>}</td><td>{fechaCorta(p.fecha)}</td><td className="num">{cifra(p.importe, p.moneda)}</td><td className="num"><strong>{cifra(p.saldo, p.moneda)}</strong></td>
                  <td>{registra && p.rubro === 'anticipos_proveedores' && (p.origen_tipo === 'pago' || p.origen_tipo === 'apertura') && suyos.length > 0 ? (
                    <form action={aplicarAnticipo}><input type="hidden" name="anticipo" value={p.origen_id ?? ''} /><input type="hidden" name="volver" value={volver} />
                      <Confirmar texto="Aplicar" titulo={`Aplicar el anticipo ${p.documento ?? ''}`} detalle="Baja el anticipo y el documento por el mismo importe. No mueve caja ni bancos." confirmar="Aplicar">
                        <label className="erp-campo">Documento<select name="doc" required defaultValue=""><option value="" disabled>Elija…</option>{suyos.map((d) => <option key={d.origen_id} value={d.origen_id!}>{d.documento} · {cifra(d.saldo, d.moneda)}</option>)}</select></label>
                        <label className="erp-campo">Importe<input name="monto" required inputMode="decimal" /></label>
                      </Confirmar></form>
                  ) : p.rubro === 'anticipos_clientes' ? <span className="erp-secundario">Se aplica al facturar o confirmar un cobro</span> : null}</td></tr>);
            })}</tbody>
          </table></div>
        )}
      </section>
      {aplicados.length > 0 ? (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Aplicados a documentos</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Fecha</th><th>Anticipo</th><th>Documento</th><th className="num">Importe</th>{registra ? <th /> : null}</tr></thead>
            <tbody>{aplicados.map((a) => <tr key={a.id}><td>{fechaCorta(a.fecha)}</td><td>{a.anticipo}</td><td>{a.documento}</td><td className="num">{cifra(a.monto, a.moneda)}</td>
              {registra ? <td><form action={quitarAnticipo}><input type="hidden" name="aplicacion" value={a.id} /><input type="hidden" name="volver" value={volver} />
                <Confirmar texto="Quitar" titulo="Quitar la aplicación" detalle="El anticipo y el documento recuperan su saldo." confirmar="Quitar" peligro motivo /></form></td> : null}</tr>)}</tbody>
          </table></div>
        </section>
      ) : null}
    </>
  );
}

async function Estado({ f, ruta, q }: { f: Ficha; ruta: string; q: { lado?: string; moneda?: string; desde?: string; hasta?: string } }) {
  const tieneCobrar = f.operaciones.some((o) => o.clase === 'factura' || o.clase === 'nota_credito' || o.tipo === 'cobro');
  const lado = q.lado === 'pagar' || q.lado === 'cobrar' ? q.lado : tieneCobrar ? 'cobrar' : 'pagar';
  const moneda: Moneda = q.moneda === 'USD' || q.moneda === 'BOB' ? q.moneda : f.saldos.find((s) => s.rubro === `por_${lado}`)?.moneda ?? 'BOB';
  const hoy = hoyLaPaz();
  const desde = q.desde && FECHA.test(q.desde) ? q.desde : null;
  const hasta = q.hasta && FECHA.test(q.hasta) && q.hasta <= hoy ? q.hasta : hoy;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('fin_tercero_estado', { p_tercero: f.id, p_lado: lado, p_moneda: moneda, p_desde: desde, p_hasta: hasta });
  if (error) return <p className="erp-aviso error" role="alert">{mensajeError(error)}</p>;
  const movs = (data ?? []) as MovimientoEstado[];
  const enlace = (l: string, m: string) => `${ruta}?${new URLSearchParams({ ver: 'estado', lado: l, moneda: m, ...(desde ? { desde } : {}), hasta })}`;
  const final = Number(movs.at(-1)?.saldo ?? 0);
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza">
        <h2>Estado de cuenta {lado === 'cobrar' ? 'por cobrar' : 'por pagar'} · {moneda === 'USD' ? 'dólares' : 'bolivianos'}</h2>
        <div className="erp-filtros erp-no-imprimir">
          <div className="segmento-estado">{([['cobrar', 'Por cobrar'], ['pagar', 'Por pagar']] as const).map(([k, t]) => <Link key={k} href={enlace(k, moneda)} aria-current={lado === k ? 'page' : undefined}>{t}</Link>)}</div>
          <div className="segmento-estado">{(['BOB', 'USD'] as const).map((m) => <Link key={m} href={enlace(lado, m)} aria-current={moneda === m ? 'page' : undefined}>{m}</Link>)}</div>
        </div>
      </div>
      <form className="erp-filtros erp-pie-tabla erp-no-imprimir" action={ruta}>
        <input type="hidden" name="ver" value="estado" /><input type="hidden" name="lado" value={lado} /><input type="hidden" name="moneda" value={moneda} />
        <CampoFecha key={`d${desde}`} nombre="desde" etiqueta="Desde" valor={desde} max={hoy} obligatorio={false} /><CampoFecha key={`h${hasta}`} nombre="hasta" etiqueta="Hasta" valor={hasta} max={hoy} />
        <button className="boton secundario">Ver</button>
        <a className="boton secundario erp-boton-link" href={`${ruta}/estado?${new URLSearchParams({ lado, moneda, ...(desde ? { desde } : {}), hasta })}`}>Excel</a><Imprimir />
      </form>
      {movs.length === 0 ? <p className="erp-vacio">Sin movimientos en ese período.</p> : (
        <div className="erp-tabla-envoltura"><table className="erp-tabla">
          <caption className="erp-periodo">{desde ? `Del ${fechaCorta(desde)} al ${fechaCorta(hasta)}` : `Hasta el ${fechaCorta(hasta)}`}</caption>
          <thead><tr><th>Fecha</th><th>Documento</th><th>Concepto</th><th>Planta</th><th className="num">{lado === 'cobrar' ? 'Cargo' : 'Deuda'}</th><th className="num">{lado === 'cobrar' ? 'Abono' : 'Pago o anticipo'}</th><th className="num">Saldo</th></tr></thead>
          <tbody>{movs.map((m) => (
            <tr key={m.n}><td>{fechaCorta(m.fecha)}</td><td><Doc tipo={m.tipo} id={m.id} texto={m.documento} /></td><td>{m.concepto}</td><td>{m.unidad ?? (m.tipo === 'anterior' ? '' : 'Sin planta')}</td>
              <td className="num">{m.cargo === null ? '' : cifra(m.cargo, moneda)}</td><td className="num">{m.abono === null ? '' : cifra(m.abono, moneda)}</td><td className="num"><strong>{cifra(m.saldo, moneda)}</strong></td></tr>
          ))}</tbody>
          <tfoot><tr><td colSpan={6}>Saldo al {fechaCorta(hasta)}{final < 0 ? (lado === 'cobrar' ? ', a favor del cliente' : ', a favor nuestro') : ''}</td><td className="num">{cifra(final, moneda)}</td></tr></tfoot>
        </table></div>
      )}
    </section>
  );
}

/** Datos del maestro y cuenta bancaria. */
async function Datos({ id, soloCliente, yo }: { id: string; soloCliente: boolean; yo: ReturnType<typeof leerYo> }) {
  const supabase = await crearClienteServidor();
  const { data: lista } = await supabase.rpc('erp_terceros', { p_buscar: null });
  const t = ((lista ?? []) as (DatosTercero & { id: string; cuenta: string | null })[]).find((x) => x.id === id);
  if (!t) return <p className="erp-aviso espera">Este registro está dado de baja o unido a otro.</p>;
  const volver = `/erp/terceros/${id}`;

  return (
    <>
      {yo.terceros
        ? <FormTercero t={t} volver={volver} soloCliente={soloCliente}
            ayuda={t.documento ? `NIT o CI ${t.documento}` : 'Falta el NIT o CI: complételo para poder registrarle compras o pagos.'} />
        : <Encabezado titulo={t.nombre ?? 'Tercero'} ayuda={<><Link href="/erp/terceros">Terceros</Link> · {t.documento ? `NIT o CI ${t.documento}` : 'Falta el NIT o CI'}</>} />}

      {!soloCliente && <section className="erp-tarjeta">
        <div className="erp-seccion-cabeza"><h2>Cuenta bancaria</h2></div>
        <p>{t.cuenta ?? <span className="ayuda">Sin cuenta registrada.</span>}</p>
        {yo.cargo === 'jefe_adm_financiero' ? (
          <form action={registrarCuenta} className="erp-formulario">
            <input type="hidden" name="tercero" value={id} /><input type="hidden" name="volver" value={volver} />
            <div className="erp-rejilla">
              <label className="erp-campo">Banco<input name="banco" required maxLength={80} /></label>
              <label className="erp-campo">Número de cuenta<input name="numero" required maxLength={40} /></label>
              <label className="erp-campo">Titular<input name="titular" required maxLength={120} defaultValue={t.nombre ?? ''} /></label>
              <Segmentado nombre="moneda" etiqueta="Moneda" opciones={[['BOB', 'Bolivianos'], ['USD', 'Dólares']]} />
            </div>
            <div>
              {t.cuenta
                ? <Confirmar texto="Cambiar cuenta" claseBoton="boton secundario" titulo="Cambiar la cuenta bancaria"
                    detalle="Si hay una propuesta de pagos ya firmada para este tercero, su firma se anula y el Gerente General recibe un aviso para volver a aprobarla."
                    confirmar="Cambiar cuenta" />
                : <button className="boton secundario">Registrar cuenta</button>}
            </div>
          </form>
        ) : <p className="ayuda">La cuenta bancaria solo la registra o cambia el Jefe administrativo financiero.</p>}
      </section>}

    </>
  );
}
