import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { mensajeLectura } from '@/lib/errores';
import { enlaceOrigen, nombreOrigen, seccionDe, valorPendiente, type PendienteLiquidar, type ResumenCuadrilla } from '@/lib/estibaLocal';
import { PRESENTACIONES } from '@/lib/ventaLocal';
import { completasRpc } from '@/lib/paginar';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, leerYo, num } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, tonoEstado } from '../Controles';
import { BarraSeleccion, MarcarTodos } from '../grupoB-Seleccion';
import { liquidarEstiba } from '../acciones';
import BotonEnviar from '../Envio';
import Resumen from './Resumen';

export const dynamic = 'force-dynamic';

type Detalle = { documento: string; concepto: string; cantidad: number | null; tarifa: number | null; monto: number };
type Liq = { id: string; numero: number; cuadrilla: string; modalidad: string; cargas: number; total: number; saldo: number | null; detalle: Detalle[] | null; estado: string; registrado_por: string; registrado_en: string; motivo: string | null; puedo_aprobar: boolean };

const fecha = (v: string | undefined) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : '');

/**
 * ERP › Estiba: una sola cuenta por cuadrilla (exportación, ventas nacionales y locales, trabajos adicionales, descuentos). Se liquida
 * un trabajo, varios, un período o todo lo acumulado; la aprueba el Jefe administrativo financiero o el Gerente General.
 */
export default async function PaginaEstiba({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; desde?: string; hasta?: string }> }) {
  const sp = await searchParams;
  const { ok, error } = sp;
  const desde = fecha(sp.desde);
  const hasta = fecha(sp.hasta);
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Estiba" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.registra) return <><AvisoLectura /><SinAcceso titulo="Estiba" /></>;
  const [pend, lista, res] = await Promise.all([supabase.rpc('erp_estiba_pendientes'), completasRpc(supabase, 'erp_estiba_lista'), supabase.rpc('erp_estiba_resumen')]);
  const todos = (pend.data ?? []) as PendienteLiquidar[];
  const pendientes = todos.filter((p) => (!desde || p.fecha >= desde) && (!hasta || p.fecha <= hasta));
  const cuentas = new Map(((res.data ?? []) as ResumenCuadrilla[]).map((r) => [r.cuadrilla_id, { ...r, saldo_anterior: num(r.saldo_anterior), pagado: num(r.pagado), por_aprobar: num(r.por_aprobar), anticipos: num(r.anticipos) }]));
  const liqs = (lista.data ?? []) as Liq[];
  const porCuadrilla = new Map<string, PendienteLiquidar[]>();
  for (const p of pendientes) porCuadrilla.set(p.cuadrilla_id, [...(porCuadrilla.get(p.cuadrilla_id) ?? []), p]);

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Liquidación de estiba" ayuda="Marque los trabajos de una cuadrilla: uno, varios, un período o todo lo acumulado.">
        <Link className="boton secundario" href="/almacen/estiba?vista=trabajos">Ver trabajos</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Cada cuadrilla tiene una sola cuenta: exportación, ventas nacionales, ventas locales y trabajos adicionales. Se liquida cuando el jefe pide su pago. La aprueba el Jefe administrativo financiero o el Gerente General, sin importar el monto.</p>
        <p>Un trabajo sin tarifa no se puede liquidar: el sistema no lo cuenta como cero. Un trabajo liquidado no se vuelve a ofrecer.</p>
        <p>Liquidar no mueve dinero. Los pagos y los anticipos se registran en «Pagos y anticipos».</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      {pend.error || res.error ? <div className="mensaje-error">{mensajeLectura('los trabajos por liquidar', pend.error ?? res.error)}</div> : null}
      {todos.length > 0 ? (
        <form method="get" className="erp-filtros">
          <label className="erp-campo">Desde<input type="date" name="desde" defaultValue={desde} /></label>
          <label className="erp-campo">Hasta<input type="date" name="hasta" defaultValue={hasta} /></label>
          <button className="boton secundario boton-chico">Ver período</button>
          {desde || hasta ? <Link href="/erp/estiba">Ver todo lo acumulado</Link> : null}
        </form>
      ) : null}

      {pendientes.length === 0 ? (
        <section className="erp-tarjeta"><h2 style={{ fontSize: 16, margin: 0 }}>Trabajos sin liquidar</h2><p className="erp-vacio">{todos.length ? 'No hay trabajos sin liquidar en ese período.' : 'No hay trabajos por liquidar.'}</p></section>
      ) : [...porCuadrilla.entries()].map(([clave, trabajos]) => {
        const total = trabajos.reduce((s, c) => s + num(c.monto_bs), 0);
        const nombre = trabajos[0]?.cuadrilla ?? 'Cuadrilla';
        const cuenta = cuentas.get(clave);
        const sinTarifa = trabajos.filter((c) => c.sin_tarifa).length;
        return (
          <form key={clave} action={liquidarEstiba} className="erp-tarjeta erp-tarjeta-tabla">
            <input type="hidden" name="volver" value="/erp/estiba" />
            <div className="erp-tarjeta-cabeza">
              <h2>{nombre}</h2>
              <span className="ayuda">{trabajos.length} {trabajos.length === 1 ? 'trabajo' : 'trabajos'} sin liquidar · {monto(total, 'BOB')}</span>
            </div>
            {cuenta && !cuenta.tiene_documento ? (
              <p className="mensaje-aviso">Esta cuadrilla no tiene NIT o carnet registrado: sin ese dato no se puede liquidar.{trabajos[0]?.tercero_id ? <> <Link href={`/erp/terceros/${trabajos[0].tercero_id}`}>Completar el dato</Link></> : null}</p>
            ) : null}
            {sinTarifa ? <p className="mensaje-aviso">{sinTarifa === 1 ? 'Un trabajo no tiene tarifa y no se puede' : `${sinTarifa} trabajos no tienen tarifa y no se pueden`} liquidar todavía. <Link href="/almacen/estiba?vista=tarifas">Ver tarifas</Link></p> : null}
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla erp-tabla-ajusta">
                <thead><tr><th style={{ width: 40 }}><MarcarTodos nombre="carga" etiqueta={`Marcar todos los trabajos de ${nombre}`} /></th><th>Día</th><th>Documento</th><th>Origen</th><th>Trabajo</th><th className="num">Cantidad</th><th className="num">Tarifa</th><th className="num">Importe</th></tr></thead>
                <tbody>
                  {trabajos.map((c) => {
                    const enlace = enlaceOrigen({ asignacion_id: c.asignacion_id, nota_id: c.nota_id });
                    return (
                      <tr key={valorPendiente(c)}>
                        <td>{c.sin_tarifa ? null : <input type="checkbox" name="carga" value={valorPendiente(c)} data-monto={num(c.monto_bs)} data-seccion={seccionDe(c)} aria-label={`Liquidar ${c.mision} · ${c.concepto}`} />}</td>
                        <td>{fechaCorta(c.fecha)}</td>
                        <td>{enlace ? <Link href={enlace}>{c.mision}</Link> : c.mision}<span className="erp-secundario">{[c.cliente, c.placa].filter(Boolean).join(' · ')}</span></td>
                        <td>{nombreOrigen(c.origen)}</td>
                        <td>{c.concepto}{c.detalle ? <span className="erp-secundario">{c.detalle.replace(/saco_50|saco_40|big_bag_1200|granel/g, (p) => (PRESENTACIONES[p] ?? p).toLowerCase())}</span> : null}</td>
                        <td className="num">{c.cantidad == null ? '—' : num(c.cantidad).toLocaleString('es-BO')}</td>
                        <td className="num">{c.tarifa == null ? (c.sin_tarifa ? <Chip tono="error">Falta tarifa</Chip> : '—') : monto(num(c.tarifa), 'BOB')}</td>
                        <td className="num">{c.sin_tarifa ? '—' : monto(num(c.monto_bs), 'BOB')}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
            {cuenta ? <Resumen cuenta={cuenta} /> : null}
            <BarraSeleccion nombre="carga" singular="trabajo marcado" plural="trabajos marcados">
              <select name="modalidad" aria-label="Modalidad" className="erp-campo-c erp-campo-barra" defaultValue="acumulada"><option value="acumulada">Acumulada</option><option value="dia">De un solo día</option></select>
              <input name="nota" placeholder="Nota (opcional)" maxLength={500} aria-label="Nota" className="erp-campo-c erp-campo-barra" />
              <BotonEnviar texto="Liquidar" className="boton boton-chico" />
            </BarraSeleccion>
          </form>
        );
      })}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Liquidaciones</h2></div>
        {liqs.length === 0 ? <p className="erp-vacio">Todavía no hay liquidaciones.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Cuadrilla</th><th>Modalidad</th><th className="num">Trabajos</th><th className="num">Total</th><th className="num">Por pagar</th><th>Registró</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {liqs.map((l) => (
                  <tr key={l.id}>
                    <td><strong>E-{l.numero}</strong></td><td>{l.cuadrilla}</td><td>{l.modalidad === 'dia' ? 'Del día' : 'Acumulada'}</td>
                    <td className="num">{l.detalle?.length ? (
                      <details><summary>{l.cargas}</summary>
                        <ul className="erp-lista-simple">{l.detalle.map((d, i) => <li key={i}><span>{d.documento} · {d.concepto}{d.cantidad != null ? ` · ${num(d.cantidad).toLocaleString('es-BO')}` : ''}{d.tarifa != null ? ` × ${monto(num(d.tarifa), 'BOB')}` : ''}</span><strong>{monto(num(d.monto), 'BOB')}</strong></li>)}</ul>
                      </details>
                    ) : l.cargas}</td><td className="num">{monto(num(l.total), 'BOB')}</td>
                    <td className="num">{l.saldo == null ? '—' : num(l.saldo) > 0 ? <Link href="/erp/pagos">{monto(num(l.saldo), 'BOB')}</Link> : 'Pagada'}</td>
                    <td>{l.registrado_por}<span className="erp-secundario">{fechaCorta(l.registrado_en)}</span></td>
                    <td><Chip tono={tonoEstado(l.estado)}>{ESTADOS[l.estado] ?? l.estado}</Chip>{l.motivo ? <span className="erp-secundario">{l.motivo}</span> : null}</td>
                    <td><div className="erp-acciones-fila">{l.estado === 'registrada' && l.puedo_aprobar && <Decidir clase="estiba" id={l.id} volver="/erp/estiba" que={`la liquidación E-${l.numero}`} />}</div></td>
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
