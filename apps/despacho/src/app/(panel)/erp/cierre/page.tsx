import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaHoraBo } from '@/lib/fechas';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { CLASES_FIRMA, leerYo, nombreCuenta, num, type CuentaPropia, type Moneda } from '@/lib/erp';
import { ESTADOS_MES, nombreMes, type MesCierre, type PaqueteCierre } from '@/lib/erpCierre';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, type Tono } from '../Controles';
import Confirmar from '../Confirmar';
import Imprimir from '../Imprimir';
import Condicional from '../Condicional';
import SelectTercero from '../SelectTercero';
import { devolverCierre, firmarCierreGG, firmarCierreJefe, registrarAjusteCierre } from '../acciones';

export const dynamic = 'force-dynamic';

type Fila = {
  mes: string; estado: string; en_curso: boolean; limite: string; atrasado: boolean; bloqueos: number | null;
  firma_jefe: string | null; firma_jefe_en: string | null; firma_gg: string | null; firma_gg_en: string | null;
};
type Ajuste = {
  id: string; numero: number; fecha: string; mes_original: string; documento: string; clase: string; destino: string | null; moneda: Moneda;
  monto: number; motivo: string; estado: string; motivo_decision: string | null; registrado_por: string | null; decidido_por: string | null;
};
type YoCierre = { ve: boolean; registra: boolean; gg: boolean; jefe: boolean };

const TONO_MES: Record<string, Tono> = { abierto: 'neutral', firmado_jefe: 'espera', devuelto: 'error', cerrado: 'ok' };
const fechaHora = (iso: string | null) => (iso ? fechaHoraBo(iso) : '');

/** ERP › Cierre mensual: lista de control, paquete para la contadora y las dos firmas (Jefe adm. financiero y Gerente General). */
export default async function PaginaCierre({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; mes?: string }> }) {
  const { ok, error, mes } = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: yoBase }, { data: yoCrudo, error: eYo }] = await Promise.all([supabase.rpc('erp_yo'), supabase.rpc('erp_yo_cierre')]);
  if (!leerYo(yoBase).acceso) return <><AvisoLectura /><SinAcceso titulo="Cierre mensual" /></>;
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Cierre mensual" /></>;
  const yo = (yoCrudo ?? {}) as YoCierre;
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo="Cierre mensual" /></>;

  if (mes && /^\d{4}-\d{2}-01$/.test(mes)) return <><AvisoLectura /><DetalleMes mes={mes} yo={yo} ok={ok} error={error} /></>;

  const [{ data: ls }, { data: aj }] = await Promise.all([supabase.rpc('erp_cierre_lista'), supabase.rpc('erp_ajustes_cierre_lista')]);
  const meses = (ls ?? []) as Fila[];
  const ajustes = ((aj ?? []) as Ajuste[]).slice(0, 10);

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Cierre mensual" ayuda="Cada mes lo firma el Jefe administrativo financiero hasta el día 5 y después el Gerente General. Con las dos firmas, el mes queda cerrado." />
      <ComoFunciona>
        <p>Antes de firmar, la lista de control debe quedar en cero: compras sin aprobar o recibir, cobros sin confirmar, caja chica sin rendir o sin arqueo y bancos sin conciliar. La soya sin precio se informa, pero no impide cerrar.</p>
        <p>Un mes cerrado no se vuelve a abrir: no se registra, cambia ni anula nada con fecha de ese mes. Un error se corrige con un ajuste de cierre con fecha de hoy, que cita el documento original y su motivo, y lo aprueba el Gerente General. Los meses se cierran en orden.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Meses</h2></div>
        <div className="erp-tabla-envoltura">
          <table className="erp-tabla">
            <thead><tr><th>Mes</th><th>Estado</th><th className="num">Pendientes</th><th>Jefe adm. financiero</th><th>Gerente General</th></tr></thead>
            <tbody>
              {meses.map((m) => (
                <tr key={m.mes}>
                  <td><Link href={`/erp/cierre?mes=${m.mes}`}><strong>{nombreMes(m.mes)}</strong></Link>
                    <span className="erp-secundario">{m.en_curso ? 'En curso' : m.estado === 'cerrado' ? '' : `Firma del Jefe hasta el ${fechaCorta(m.limite)}`}</span></td>
                  <td>
                    <Chip tono={m.estado === 'abierto' && m.atrasado && !m.en_curso ? 'error' : TONO_MES[m.estado]}>{ESTADOS_MES[m.estado] ?? m.estado}</Chip>
                    {m.atrasado && !m.en_curso && m.estado !== 'cerrado' ? <Chip tono="error">Atrasado</Chip> : null}
                  </td>
                  <td className="num">{m.estado === 'cerrado' || m.bloqueos === null ? '—' : num(m.bloqueos) > 0 ? <Chip tono="espera">{num(m.bloqueos)}</Chip> : <Chip tono="ok">0</Chip>}</td>
                  <td>{m.firma_jefe ?? '—'}<span className="erp-secundario">{fechaHora(m.firma_jefe_en)}</span></td>
                  <td>{m.firma_gg ?? '—'}<span className="erp-secundario">{fechaHora(m.firma_gg_en)}</span></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {ajustes.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Últimos ajustes de cierre</h2></div>
          <TablaAjustes filas={ajustes} />
        </section>
      )}
    </>
  );
}

async function DetalleMes({ mes, yo, ok, error }: { mes: string; yo: YoCierre; ok?: string; error?: string }) {
  const supabase = await crearClienteServidor();
  const { data, error: eM } = await supabase.rpc('erp_cierre_ver', { p_mes: mes });
  if (eM || !data) return <><Encabezado titulo="Cierre mensual" /><Resultado error={eM ? detalleError(eM) : 'No se encontró ese mes.'} /></>;
  const m = data as MesCierre;
  const cerrado = m.estado === 'cerrado';
  const [{ data: aj }, { data: ctas }, { data: ters }] = await Promise.all([
    supabase.rpc('erp_ajustes_cierre_lista'),
    cerrado && yo.registra ? supabase.rpc('erp_cuentas_propias') : Promise.resolve({ data: [] }),
    cerrado && yo.registra ? supabase.rpc('erp_terceros', { p_buscar: null }) : Promise.resolve({ data: [] }),
  ]);
  const ajustes = ((aj ?? []) as Ajuste[]).filter((j) => j.mes_original === m.mes);
  const cuentas = ((ctas ?? []) as CuentaPropia[]).filter((c) => c.activa);
  const terceros = (ters ?? []) as { id: string; nombre: string; documento: string | null; roles: string[] }[];
  const pendientes = m.control.filter((c) => num(c.cantidad) > 0);

  return (
    <>
      <Encabezado titulo={`Cierre de ${nombreMes(m.mes)}`}
        ayuda={cerrado ? 'Mes cerrado: no se vuelve a abrir.' : m.en_curso ? 'El mes todavía no terminó: lo que ve es un borrador.' : `Firma del Jefe adm. financiero hasta el ${fechaCorta(m.limite)}.`}>
        <Link href="/erp/cierre" className="boton secundario erp-boton-link">Volver</Link>
        <a href={`/erp/cierre/exportar?mes=${m.mes}`} className="boton secundario erp-boton-link">Excel</a>
        <Imprimir />
      </Encabezado>
      <Resultado ok={ok} error={error} />

      <section className="erp-cifras" aria-label="Resumen">
        <div className="erp-cifra"><span>Estado</span><strong><Chip tono={TONO_MES[m.estado]}>{ESTADOS_MES[m.estado] ?? m.estado}</Chip>
          {m.atrasado && !m.en_curso ? <Chip tono="error">Atrasado</Chip> : null}</strong>
          <small>{cerrado ? `Cerrado el ${fechaHora(m.firma_gg_en)}` : m.en_curso ? 'En curso' : `Límite del Jefe: ${fechaCorta(m.limite)}`}</small></div>
        <div className="erp-cifra"><span>Lista de control</span><strong>{cerrado ? '—' : `${num(m.bloqueos)} pendiente${num(m.bloqueos) === 1 ? '' : 's'}`}</strong>
          <small>{cerrado ? 'Mes cerrado' : num(m.bloqueos) === 0 ? 'Todo en orden para firmar' : 'Resuélvalos antes de firmar'}</small></div>
        <div className="erp-cifra"><span>Jefe adm. financiero</span><strong>{m.firma_jefe ?? 'Sin firma'}</strong><small>{fechaHora(m.firma_jefe_en) || 'Primera firma'}</small></div>
        <div className="erp-cifra"><span>Gerente General</span><strong>{m.firma_gg ?? 'Sin firma'}</strong><small>{fechaHora(m.firma_gg_en) || 'Segunda firma'}</small></div>
      </section>

      {m.estado === 'devuelto' && m.devuelto_motivo && <div className="erp-aviso" role="alert">El Gerente General devolvió la firma: {m.devuelto_motivo}</div>}
      {m.mes_previo_abierto && !cerrado && <div className="erp-aviso" role="status">Primero se cierra {nombreMes(m.mes_previo_abierto)}. <Link href={`/erp/cierre?mes=${m.mes_previo_abierto}`}>Ir a ese mes</Link></div>}
      {(m.nota_jefe || m.nota_gg) && (
        <div className="erp-aviso" role="status">{m.nota_jefe ? `Nota del Jefe: ${m.nota_jefe}. ` : ''}{m.nota_gg ? `Nota del Gerente General: ${m.nota_gg}.` : ''}</div>
      )}

      {!cerrado && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Lista de control</h2></div>
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Qué se revisa</th><th className="num">Pendientes</th><th className="num"><span className="sr-only">Ir</span></th></tr></thead>
              <tbody>
                {m.control.map((c) => (
                  <tr key={c.clave}>
                    <td><strong>{c.titulo}</strong><span className="erp-secundario">{c.detalle}</span></td>
                    <td className="num">{num(c.cantidad) === 0 ? <Chip tono="ok">0</Chip> : <Chip tono={c.bloquea ? 'espera' : 'neutral'}>{num(c.cantidad)}</Chip>}</td>
                    <td className="num">{num(c.cantidad) > 0 ? <Link href={c.enlace} className="ayuda">Resolver</Link> : null}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {pendientes.length === 0 ? <p className="erp-vacio">Todo en orden.</p> : null}
        </section>
      )}

      {(m.puedo_firmar_jefe || m.puedo_firmar_gg || m.puedo_devolver) && (
        <div className="erp-acciones-fila">
          {m.puedo_firmar_jefe && (
            <form action={firmarCierreJefe}>
              <input type="hidden" name="mes" value={m.mes} /><input type="hidden" name="volver" value={`/erp/cierre?mes=${m.mes}`} />
              <Confirmar texto="Firmar el cierre" claseBoton="boton" titulo={`Firmar el cierre de ${nombreMes(m.mes)}`}
                detalle="Después firma el Gerente General. Con las dos firmas el mes queda cerrado y no se vuelve a abrir." confirmar="Firmar">
                <label className="erp-campo">Nota (opcional)<textarea name="nota" maxLength={300} rows={2} /></label>
              </Confirmar>
            </form>
          )}
          {m.puedo_firmar_gg && (
            <form action={firmarCierreGG}>
              <input type="hidden" name="mes" value={m.mes} /><input type="hidden" name="volver" value={`/erp/cierre?mes=${m.mes}`} />
              <Confirmar texto="Firmar y cerrar el mes" claseBoton="boton" titulo={`Cerrar ${nombreMes(m.mes)}`}
                detalle="Desde ahora no se registra, cambia ni anula nada con fecha de este mes. Un error se corrige con un ajuste de cierre con fecha de hoy." confirmar="Cerrar el mes">
                <label className="erp-campo">Nota (opcional)<textarea name="nota" maxLength={300} rows={2} /></label>
              </Confirmar>
            </form>
          )}
          {m.puedo_devolver && (
            <form action={devolverCierre}>
              <input type="hidden" name="mes" value={m.mes} /><input type="hidden" name="volver" value={`/erp/cierre?mes=${m.mes}`} />
              <Confirmar texto="Devolver al Jefe" titulo="Devolver la firma" detalle="El Jefe administrativo financiero verá el motivo y volverá a firmar." confirmar="Devolver" peligro motivo />
            </form>
          )}
        </div>
      )}

      {m.paquete && <Paquete p={m.paquete} borrador={!cerrado} />}

      {(cerrado || ajustes.length > 0) && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza">
            <h2>Ajustes de cierre que corrigen este mes</h2>
            {cerrado && yo.registra && (
              <form action={registrarAjusteCierre}>
                <input type="hidden" name="mes" value={m.mes} /><input type="hidden" name="volver" value={`/erp/cierre?mes=${m.mes}`} />
                <Confirmar texto="Registrar ajuste" claseBoton="boton secundario boton-chico" titulo={`Ajuste que corrige ${nombreMes(m.mes)}`}
                  detalle="Lleva la fecha de hoy y cita el documento original, que no se borra. Lo aprueba el Gerente General." confirmar="Registrar">
                  <label className="erp-campo">Documento que corrige<input name="documento" required minLength={2} maxLength={120} placeholder="Por ejemplo, Pago 120" /></label>
                  <label className="erp-campo">Qué corrige<select name="clase" required defaultValue="cuenta">
                    <option value="cuenta">Una cuenta de la empresa (entra o sale dinero)</option>
                    <option value="deuda">La deuda con un tercero</option></select></label>
                  <Condicional campo="clase" valores={['cuenta']}>
                    <label className="erp-campo">Cuenta<select name="cuenta" required defaultValue="">
                      <option value="">Elija…</option>
                      {cuentas.map((c) => <option key={c.id} value={c.id}>{nombreCuenta(c)} ({c.moneda})</option>)}</select></label>
                  </Condicional>
                  <Condicional campo="clase" valores={['deuda']}>
                    <SelectTercero terceros={terceros} etiqueta="Tercero" />
                    <label className="erp-campo">Moneda de la deuda<select name="moneda" defaultValue="BOB">
                      <option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
                  </Condicional>
                  <label className="erp-campo">Sentido<select name="signo" defaultValue="menos">
                    <option value="menos">Resta (sale dinero o baja la deuda)</option><option value="mas">Suma (entra dinero o sube la deuda)</option></select></label>
                  <label className="erp-campo">Monto<input name="monto" required inputMode="decimal" /></label>
                  <label className="erp-campo">Motivo <span className="erp-obligatorio">obligatorio</span><textarea name="motivo" required minLength={3} maxLength={300} rows={2} /></label>
                </Confirmar>
              </form>
            )}
          </div>
          {ajustes.length === 0 ? <p className="erp-vacio">Ninguno.</p> : <TablaAjustes filas={ajustes} decidir={yo.gg || yo.jefe} volver={`/erp/cierre?mes=${m.mes}`} />}
        </section>
      )}
    </>
  );
}

function TablaAjustes({ filas, decidir = false, volver = '/erp/cierre' }: { filas: Ajuste[]; decidir?: boolean; volver?: string }) {
  return (
    <div className="erp-tabla-envoltura">
      <table className="erp-tabla">
        <thead><tr><th>Ajuste</th><th>Corrige</th><th>Cuenta o tercero</th><th className="num">Monto</th><th>Motivo</th><th>Estado</th></tr></thead>
        <tbody>
          {filas.map((j) => (
            <tr key={j.id}>
              <td><strong>{CLASES_FIRMA.ajuste_cierre} {j.numero}</strong><span className="erp-secundario">{fechaCorta(j.fecha)} · {j.registrado_por ?? '—'}</span></td>
              <td>{j.documento}<span className="erp-secundario">{nombreMes(j.mes_original)}</span></td>
              <td>{j.destino ?? '—'}<span className="erp-secundario">{j.clase === 'cuenta' ? 'Cuenta de la empresa' : 'Deuda con tercero'}</span></td>
              <td className="num"><strong>{monto(num(j.monto), j.moneda)}</strong></td>
              <td>{j.motivo}{j.motivo_decision ? <span className="erp-secundario">Rechazo: {j.motivo_decision}</span> : null}</td>
              <td>{j.estado === 'propuesto' && decidir
                ? <Decidir clase="ajuste_cierre" id={j.id} volver={volver} que={`el ajuste ${j.numero}`} />
                : <Chip tono={j.estado === 'aprobado' ? 'ok' : j.estado === 'rechazado' ? 'error' : 'espera'}>{j.estado === 'propuesto' ? 'Por aprobar' : j.estado === 'aprobado' ? 'Aprobado' : 'Rechazado'}</Chip>}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

/** Resumen del mes y paquete para la contadora: lo mismo que se imprime y se baja en Excel. */
function Paquete({ p, borrador }: { p: PaqueteCierre; borrador: boolean }) {
  const tipo = (c: PaqueteCierre['cuentas'][number]) => (c.clase === 'banco' ? 'Banco' : c.caja_chica ? 'Caja chica' : 'Caja');
  const Tabla = ({ titulo, encabezado, filas, vacio }: { titulo: string; encabezado: { t: string; num?: boolean }[]; filas: React.ReactNode[][]; vacio: string }) => (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>{titulo}</h2>{borrador ? <Chip tono="espera">Borrador</Chip> : null}</div>
      {filas.length === 0 ? <p className="erp-vacio">{vacio}</p> : (
        <div className="erp-tabla-envoltura">
          <table className="erp-tabla">
            <thead><tr>{encabezado.map((e) => <th key={e.t} className={e.num ? 'num' : undefined}>{e.t}</th>)}</tr></thead>
            <tbody>{filas.map((f, i) => <tr key={i}>{f.map((c, k) => <td key={k} className={encabezado[k]?.num ? 'num' : undefined}>{c}</td>)}</tr>)}</tbody>
          </table>
        </div>
      )}
    </section>
  );
  return (
    <>
      <Tabla titulo={`Saldos al ${fechaCorta(p.hasta)}`} vacio="Sin cuentas registradas."
        encabezado={[{ t: 'Cuenta' }, { t: 'Tipo' }, { t: 'Saldo inicial', num: true }, { t: 'Entradas', num: true }, { t: 'Salidas', num: true }, { t: 'Saldo final', num: true }]}
        filas={p.cuentas.map((c) => [<strong key="n">{c.nombre}</strong>, `${tipo(c)} · ${c.moneda}`, monto(num(c.inicio), c.moneda), monto(num(c.entradas), c.moneda),
          monto(num(c.salidas), c.moneda), <strong key="f">{monto(num(c.fin), c.moneda)}</strong>])} />
      <Tabla titulo="Conciliaciones bancarias" vacio="Sin cuentas de banco."
        encabezado={[{ t: 'Cuenta' }, { t: 'Estado' }, { t: 'Extracto', num: true }, { t: 'Sistema', num: true }, { t: 'Diferencia', num: true }]}
        filas={p.conciliaciones.map((c) => [c.cuenta, <Chip key="e" tono={c.estado === 'cerrada' ? 'ok' : 'espera'}>{c.estado === 'cerrada' ? 'Cerrada' : c.estado === 'abierta' ? 'Abierta' : 'Sin abrir'}</Chip>,
          c.saldo_extracto === null ? '—' : monto(num(c.saldo_extracto), c.moneda), monto(num(c.saldo_sistema), c.moneda),
          c.diferencia === null ? '—' : <>{monto(num(c.diferencia), c.moneda)}{c.nota ? <span className="erp-secundario">{c.nota}</span> : null}</>])} />
      <Tabla titulo="Compras del mes" vacio="Sin compras en el mes."
        encabezado={[{ t: 'Compra' }, { t: 'Fecha' }, { t: 'Proveedor' }, { t: 'Factura' }, { t: 'Total', num: true }]}
        filas={p.compras.map((k) => [`Compra ${k.numero}`, fechaCorta(k.fecha), k.proveedor, k.con_factura ? (k.factura_numero ?? 'Con factura') : 'Sin factura', monto(num(k.total), k.moneda)])} />
      <Tabla titulo="Facturas del mes" vacio="Sin facturas en el mes."
        encabezado={[{ t: 'Factura' }, { t: 'Fecha' }, { t: 'Cliente' }, { t: 'Total', num: true }, { t: 'En bolivianos', num: true }]}
        filas={p.ventas.map((f) => [f.numero, fechaCorta(f.fecha), f.cliente, monto(num(f.total), f.moneda), monto(num(f.total_bs), 'BOB')])} />
      {p.notas_credito.length > 0 && (
        <Tabla titulo="Notas de crédito" vacio=""
          encabezado={[{ t: 'Nota' }, { t: 'Fecha' }, { t: 'Cliente' }, { t: 'Factura' }, { t: 'Monto', num: true }]}
          filas={p.notas_credito.map((x) => [`NC ${x.numero}`, fechaCorta(x.fecha), x.cliente, x.factura, monto(num(x.monto), x.moneda)])} />
      )}
      {p.arqueos.length > 0 && (
        <Tabla titulo="Arqueos de caja chica" vacio=""
          encabezado={[{ t: 'Arqueo' }, { t: 'Caja' }, { t: 'Fecha' }, { t: 'Contado', num: true }, { t: 'Diferencia', num: true }]}
          filas={p.arqueos.map((a) => [`Arqueo ${a.numero}`, a.caja, fechaCorta(a.fecha), monto(num(a.contado), 'BOB'), monto(num(a.diferencia), 'BOB')])} />
      )}
      <Tabla titulo={`Nos deben al ${fechaCorta(p.hasta)}`} vacio="Nadie nos debe."
        encabezado={[{ t: 'Cliente' }, { t: 'Saldo', num: true }, { t: 'Vencido', num: true }, { t: `En Bs (TC ${p.tc_cierre ?? '—'})`, num: true }]}
        filas={p.nos_deben.map((d) => [d.cliente, monto(num(d.saldo), d.moneda), monto(num(d.vencido), d.moneda), monto(num(d.saldo_bs), 'BOB')])} />
      <Tabla titulo={`Debemos al ${fechaCorta(p.hasta)}`} vacio="No debemos nada."
        encabezado={[{ t: 'Tercero' }, { t: 'Saldo', num: true }]}
        filas={p.debemos.map((d) => [d.tercero, num(d.saldo) < 0 ? <>{monto(num(d.saldo), d.moneda)}<span key="a" className="erp-secundario">anticipo dado</span></> : monto(num(d.saldo), d.moneda)])} />
      <div className="erp-aviso" role="status">
        Diferencia de cambio del mes: {monto(num(p.dif_cambio_bs), 'BOB')}{p.ajustes.length > 0 ? ` · ${p.ajustes.length} ajuste(s) de cierre aprobados en el mes` : ''}.
      </div>
    </>
  );
}
