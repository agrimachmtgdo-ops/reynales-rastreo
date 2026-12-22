import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { hoyLaPaz } from '@/lib/erp';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS_APERTURA, type EstadoApertura } from '@/lib/apertura';
import { porPlanta, RUBROS, totalPlantas, type Bloque, type Control, type Cuenta, type EstadoPlanta, type FilaControl, type Moneda, type Saldo } from '@/lib/consolidado';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip } from '../Controles';
import CampoFecha from '../CampoFecha';
import Confirmar from '../Confirmar';
import { asignarPlanta, fijarPlantaAcopio } from '../acciones';

export const dynamic = 'force-dynamic';

type Unidad = { id: string; nombre: string };
type Detalle = { unidad: string; titular_id: string | null; titular: string; origen_tipo: string; origen_id: string | null; documento: string | null; alias: string | null; fecha: string; vence: string | null; importe: number; saldo: number };

const TITULO = 'Consolidado por planta';
const CON_RASTRO = ['factura', 'cobro', 'compra', 'pago', 'soya', 'flete', 'estiba', 'apertura'];
const UUID = /^[0-9a-f-]{36}$/i;
const cifra = (n: number | string | null, m: Moneda) => (n === null ? '—' : monto(Number(n), m));

/** ERP › Resumen financiero › Consolidado por planta (F2). Solo lectura, salvo anotar la planta de lo que no la tiene. */
export default async function PaginaConsolidado({ searchParams }: {
  searchParams: Promise<{ ok?: string; error?: string; corte?: string; rubro?: string; moneda?: string; unidad?: string; control?: string }>;
}) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('fin_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo={TITULO} /></>;
  const yo = yoCrudo as { ve: boolean; registra: boolean; restringido: boolean };
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;

  const hoy = hoyLaPaz();
  const corte = q.corte && /^\d{4}-\d{2}-\d{2}$/.test(q.corte) && q.corte <= hoy ? q.corte : hoy;
  const rubro = q.rubro && q.rubro in RUBROS ? q.rubro : null;
  const moneda: Moneda = q.moneda === 'USD' ? 'USD' : 'BOB';
  const sinPlanta = q.unidad === 'ninguna';
  const unidad = q.unidad && UUID.test(q.unidad) ? q.unidad : null;
  const nada = Promise.resolve({ data: [], error: null });
  const [saldosR, controlesR, cuentasR, estadoR, unidadesR, detalleR, controlR, { data: permisos }] = await Promise.all([
    supabase.rpc('fin_consolidado', { p_corte: corte, p_unidad: null }),
    supabase.rpc('fin_consolidado_controles', { p_corte: corte }),
    supabase.rpc('fin_consolidado_cuentas', { p_corte: corte }),
    supabase.rpc('fin_consolidado_estado', { p_corte: corte }),
    supabase.rpc('fin_unidades'),
    rubro ? supabase.rpc('fin_consolidado_detalle', { p_rubro: rubro, p_moneda: moneda, p_corte: corte, p_unidad: unidad, p_sin_planta: sinPlanta }) : nada,
    q.control ? supabase.rpc('fin_control_detalle', { p_clave: q.control, p_corte: corte }) : nada,
    consultarPermisosYModulos(supabase),
  ]);
  const actualizado = new Date().toISOString();
  const falla = saldosR.error ?? controlesR.error ?? cuentasR.error ?? estadoR.error ?? unidadesR.error ?? detalleR.error ?? controlR.error;
  if (falla) return <><AvisoLectura /><FaltaMigracion error={falla} titulo={TITULO} /></>;
  const saldos = (saldosR.data ?? []) as Saldo[];
  const plantas = porPlanta(saldos);
  const controles = ((controlesR.data ?? []) as Control[]).filter((c) => Number(c.cantidad) > 0);
  const cuentas = (cuentasR.data ?? []) as Cuenta[];
  const estados = (estadoR.data ?? []) as EstadoPlanta[];
  const unidades = (unidadesR.data ?? []) as Unidad[];
  const detalle = (detalleR.data ?? []) as Detalle[];
  const control = controles.find((c) => c.clave === q.control) ?? null;
  const base = `/erp/consolidado?corte=${corte}`;
  const provisional = (id: string | null) => (id === null ? 'Falta asignar la planta' : estados.find((e) => e.unidad_id === id)?.motivo ?? null);
  const acopioSinPlanta = saldos.some((s) => !s.unidad_id && (s.rubro === 'productores' || s.rubro === 'anticipos_productores'));

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda={`Saldos al ${fechaCorta(corte)} · Actualizado el ${fechaHoraBo(actualizado)}`}>
        <form className="erp-filtros" action="/erp/consolidado">
          <CampoFecha key={corte} nombre="corte" etiqueta="Fecha de corte" valor={corte} max={hoy} />
          <button className="boton secundario">Ver</button>
        </form>
      </Encabezado>
      <ComoFunciona>
        <p>Las cifras salen de los mismos registros que usan Tesorería, Cuentas por cobrar y Cuentas por pagar. Bolivianos y dólares nunca se suman entre sí.</p>
        <p>El efectivo disponible es lo que hay en cajas y bancos. Los cheques recibidos se suman cuando el banco los acredita.</p>
        <p>Los anticipos se muestran aparte y no se restan de lo que se debe: se restan al aplicarlos a un documento.</p>
        <p>«Provisional» indica que la planta todavía no tiene una apertura aprobada sin diferencias.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />
      {yo.restringido ? <p className="erp-aviso espera">Usted ve solo: {unidades.map((u) => u.nombre).join(', ')}.</p> : null}

      {controles.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Por resolver</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Incidencia</th><th className="num">Registros</th><th>Efecto</th></tr></thead>
            <tbody>{controles.map((c) => (
              <tr key={c.clave} className={c.clave === control?.clave ? 'seleccionada' : undefined}>
                <td><Link href={`${base}&control=${c.clave}#registros`}>{c.titulo}</Link></td><td className="num">{c.cantidad}</td>
                <td>{c.bloquea ? <Chip tono="espera">Impide aprobar la apertura</Chip> : <Chip>Informativo</Chip>}</td></tr>
            ))}</tbody>
          </table></div>
        </section>
      )}
      {control ? <Registros c={control} filas={(controlR.data ?? []) as FilaControl[]} base={base} unidades={unidades} registra={yo.registra} veCobranzas={permisos.veCobranzas} /> : null}

      {plantas.length === 0 ? <section className="erp-tarjeta"><p>No hay saldos a esa fecha.</p></section> : null}
      {plantas.length > 1 ? <Tabla titulo="Todas las plantas" bloques={totalPlantas(saldos)} base={base} provisional={plantas.some((p) => provisional(p.unidad_id)) ? 'Hay plantas con saldos provisionales' : null} /> : null}
      {plantas.map((p) => <Tabla key={p.unidad} titulo={p.unidad} bloques={p.bloques} base={`${base}&unidad=${p.unidad_id ?? 'ninguna'}`} provisional={provisional(p.unidad_id)} />)}

      {rubro && (
        <section id="detalle" className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>{RUBROS[rubro]} · {moneda === 'USD' ? 'dólares' : 'bolivianos'}{unidad || sinPlanta ? ` · ${sinPlanta ? 'Sin planta' : unidades.find((u) => u.id === unidad)?.nombre ?? ''}` : ''}</h2><Link href={base}>Cerrar</Link></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Titular</th><th>Documento</th><th>Fecha</th><th>Vence</th><th>Planta</th><th className="num">Importe</th><th className="num">Saldo</th></tr></thead>
            <tbody>
              {detalle.map((d, i) => {
                const cuenta = d.origen_tipo === 'cuenta';
                return (
                  <tr key={i}>
                    <td>{!cuenta && d.titular_id ? <Link href={`/erp/terceros/${d.titular_id}`}>{d.titular}</Link> : cuenta && !yo.restringido ? <Link href={`/erp/cuentas?cuenta=${d.titular_id}`}>{d.titular}</Link> : d.titular}</td>
                    <td>{d.origen_id && CON_RASTRO.includes(d.origen_tipo) ? <Link href={`/erp/documento?tipo=${d.origen_tipo}&id=${d.origen_id}`}>{d.documento ?? 'Ver'}</Link> : d.documento ?? '—'}<span className="erp-secundario">{d.alias}</span></td>
                    <td>{fechaCorta(d.fecha)}</td><td>{fechaCorta(d.vence)}</td><td>{d.unidad}</td><td className="num">{cifra(d.importe, moneda)}</td><td className="num"><strong>{cifra(d.saldo, moneda)}</strong></td>
                  </tr>);
              })}
              {detalle.length === 0 ? <tr><td colSpan={7}>Sin saldos.</td></tr> : null}
            </tbody>
            {detalle.length > 1 ? <tfoot><tr><td colSpan={6}>Total</td><td className="num">{cifra(detalle.reduce((a, d) => a + Number(d.saldo), 0), moneda)}</td></tr></tfoot> : null}
          </table></div>
        </section>
      )}

      {cuentas.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Conciliación de cajas y bancos</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Cuenta</th><th>Planta</th><th className="num">Saldo</th><th>Saldo inicial</th><th>Conciliación</th></tr></thead>
            <tbody>{cuentas.map((c) => (
              <tr key={c.cuenta_id}><td>{yo.restringido ? c.nombre : <Link href={`/erp/cuentas?cuenta=${c.cuenta_id}`}>{c.nombre}</Link>}</td><td>{c.unidad}</td><td className="num">{c.con_apertura || Number(c.saldo) !== 0 ? cifra(c.saldo, c.moneda) : '—'}{!c.con_apertura && Number(c.saldo) !== 0 ? <span className="erp-secundario">Solo movimientos</span> : null}</td>
                <td>{c.con_apertura ? <Chip tono="ok">Aprobado</Chip> : <Chip tono="espera">Sin saldo inicial</Chip>}</td>
                <td>{c.clase === 'caja' ? (c.ultimo_arqueo ? `Último arqueo: ${fechaCorta(c.ultimo_arqueo)}` : <Chip tono="espera">Sin arqueo</Chip>)
                  : c.conciliada_hasta ? `Conciliada hasta el ${fechaCorta(c.conciliada_hasta)}` : <Chip tono="espera">Sin conciliar</Chip>}
                  {c.en_proceso ? <span className="erp-secundario">Conciliación en proceso</span> : null}</td></tr>
            ))}</tbody>
          </table></div>
        </section>
      )}

      {estados.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Apertura de cada planta</h2><Link href="/erp/apertura">Apertura financiera</Link></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Planta</th><th>Apertura</th><th>Fecha de corte</th><th className="num">Diferencias</th><th>Saldos</th></tr></thead>
            <tbody>{estados.map((e) => (
              <tr key={e.unidad_id}><td>{e.unidad}</td><td>{e.apertura_id ? <Link href={`/erp/apertura?id=${e.apertura_id}`}>{ESTADOS_APERTURA[e.apertura as EstadoApertura]}</Link> : 'Sin apertura'}</td><td>{fechaCorta(e.corte)}</td><td className="num">{e.diferencias}</td>
                <td>{e.provisional ? <Chip tono="espera">Provisionales</Chip> : <Chip tono="ok">Validados</Chip>}</td></tr>
            ))}</tbody>
          </table></div>
        </section>
      )}

      {yo.registra && acopioSinPlanta && (
        <section className="erp-tarjeta">
          <div className="erp-seccion-cabeza"><h2>Planta de los productores de acopio</h2></div>
          <form action={fijarPlantaAcopio} className="erp-filtros">
            <input type="hidden" name="volver" value="/erp/consolidado" /><SelectPlanta unidades={unidades} />
            <Confirmar texto="Guardar" titulo="Asignar la planta de los productores" detalle="Las cuentas de productores se mostrarán en esa planta. Sus saldos no cambian." confirmar="Guardar" />
          </form>
        </section>
      )}
    </>
  );
}

function Tabla({ titulo, bloques, base, provisional }: { titulo: string; bloques: Bloque[]; base: string; provisional: string | null }) {
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>{titulo}</h2>{provisional ? <span className="erp-secundario"><Chip tono="espera">Provisional</Chip> {provisional}</span> : <Chip tono="ok">Validado</Chip>}</div>
      <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-bloques">
        <thead><tr><th>Concepto</th><th className="num">Bolivianos</th><th className="num">Dólares</th></tr></thead>
        {bloques.map((b) => (
          <tbody key={b.clave}>
            <tr className="erp-bloque"><th colSpan={3} scope="colgroup">{b.titulo}</th></tr>
            {b.filas.map((f) => (
              <tr key={f.rubro}><td>{RUBROS[f.rubro]}</td>
                {(['BOB', 'USD'] as const).map((m) => <td key={m} className="num">{f[m] === null ? '—' : <Link href={`${base}&rubro=${f.rubro}&moneda=${m}#detalle`}>{cifra(f[m], m)}</Link>}</td>)}</tr>
            ))}
            {b.subtotal ? <tr className="erp-subtotal"><td>{b.subtotal.titulo}</td><td className="num">{cifra(b.subtotal.BOB, 'BOB')}</td><td className="num">{cifra(b.subtotal.USD, 'USD')}</td></tr> : null}
          </tbody>
        ))}
      </table></div>
    </section>
  );
}

/** Registros de una incidencia, con el acceso para resolver cada uno según lo que el usuario puede abrir. */
function Registros({ c, filas, base, unidades, registra, veCobranzas }: { c: Control; filas: FilaControl[]; base: string; unidades: Unidad[]; registra: boolean; veCobranzas: boolean }) {
  const puede = registra && filas.some((f) => f.asignable);
  const abre = (enlace: string) => !enlace.startsWith('/cobranzas') || veCobranzas;
  return (
    <section id="registros" className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>{c.titulo}</h2><Link href={base}>Cerrar</Link></div>
      <form action={asignarPlanta}>
        <input type="hidden" name="volver" value={`${base}&control=${c.clave}`} />
        <div className="erp-tabla-envoltura"><table className="erp-tabla">
          <thead><tr>{puede ? <th>Marcar</th> : null}<th>Registro</th><th>Titular</th><th>Fecha</th><th className="num">Importe</th><th /></tr></thead>
          <tbody>{filas.map((f, i) => (
            <tr key={i}>
              {puede ? <td>{f.asignable ? <input type="checkbox" name="operacion" value={`${f.tipo}|${f.id}`} aria-label={`Marcar ${f.titulo}`} /> : null}</td> : null}
              <td>{f.id && CON_RASTRO.includes(f.tipo) ? <Link href={`/erp/documento?tipo=${f.tipo}&id=${f.id}`}>{f.titulo}</Link> : f.titulo ?? '—'}</td>
              <td>{f.detalle ?? '—'}</td><td>{fechaCorta(f.fecha)}</td><td className="num">{f.moneda && f.importe !== null ? cifra(f.importe, f.moneda) : '—'}</td>
              <td>{abre(f.enlace) ? <Link href={f.enlace}>Resolver</Link> : <span className="erp-secundario">Lo resuelve quien ve Cobranzas</span>}</td>
            </tr>
          ))}</tbody>
        </table></div>
        {puede ? <div className="erp-filtros erp-pie-tabla"><SelectPlanta unidades={unidades} />
          <Confirmar texto="Asignar planta a lo marcado" titulo="Asignar la planta a lo marcado" detalle="Indica a qué planta pertenece. El documento y su importe no cambian." confirmar="Asignar" motivo /></div> : null}
      </form>
    </section>
  );
}

function SelectPlanta({ unidades }: { unidades: Unidad[] }) {
  return (
    <label className="erp-campo">Planta<select name="unidad" required defaultValue="">
      <option value="" disabled>Elija…</option>{unidades.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}</select></label>
  );
}
