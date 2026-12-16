import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ACCIONES_PESO, kilos, leerYoVentas, num } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import SelectTercero from '../SelectTercero';
import { autorizarDespacho, fijarControlDespacho, fijarCredito } from '../acciones';

export const dynamic = 'force-dynamic';

type Control = {
  nacional: boolean; vencido_bs: number; pendiente_bs: number; limite_bs: number; credito_requiere: boolean; credito_autorizado: boolean;
  pesado: boolean; sacos: number | null; esperado_kg: number | null; neto_kg: number | null; diferencia_kg: number | null; margen_kg: number;
  peso_requiere: boolean; peso_autorizado: boolean;
};
type Despacho = { asignacion_id: string; placa: string | null; mision: string | null; cliente: string | null; etapa: string; fecha: string; control: Control; autorizaciones: string | null };
type Bascula = { asignacion_id: string; fecha: string; placa: string | null; cliente: string | null; sacos: number; esperado_kg: number; neto_kg: number; diferencia_kg: number; fuera_margen: boolean; autorizacion: string | null };
type Credito = { tercero_id: string; moneda: 'BOB' | 'USD'; limite: number; plazo_dias: number };

/** ERP › Control de despacho: deuda vencida o límite de crédito superado, y báscula fuera de ±100 kg, piden autorización antes de salir. */
export default async function PaginaControlDespacho({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; mes?: string }> }) {
  const { ok, error, mes } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_ventas');
  if (eYo) return <FaltaMigracion titulo="Control de despacho" fase={2} />;
  const yo = leerYoVentas(yoCrudo);
  const { data: lista } = await supabase.rpc('erp_despachos_control', { p_dias: 7 });
  if (!yo.ve && !yo.autoriza_peso && !(lista ?? []).length) return <SinAcceso titulo="Control de despacho" />;
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const mesSel = /^\d{4}-\d{2}$/.test(mes ?? '') ? (mes as string) : hoy.slice(0, 7);
  const [basculaR, creditoR, tercerosR] = await Promise.all([
    supabase.rpc('erp_bascula_mensual', { p_mes: `${mesSel}-01` }),
    yo.ve ? supabase.from('erp_credito').select('tercero_id, moneda, limite, plazo_dias') : Promise.resolve({ data: [] }),
    yo.ve ? supabase.rpc('erp_terceros', { p_buscar: null }) : Promise.resolve({ data: [] }),
  ]);
  const despachos = (lista ?? []) as Despacho[];
  const bascula = (basculaR.data ?? []) as Bascula[];
  const terceros = (tercerosR.data ?? []) as { id: string; nombre: string; documento: string | null; roles: string[] }[];
  const nombre = new Map(terceros.map((t) => [t.id, t.nombre]));
  const creditos = ((creditoR.data ?? []) as Credito[]).sort((a, b) => (nombre.get(a.tercero_id) ?? '').localeCompare(nombre.get(b.tercero_id) ?? ''));
  const sobrante = bascula.reduce((s, b) => s + Math.max(num(b.diferencia_kg), 0), 0);
  const faltante = bascula.reduce((s, b) => s + Math.min(num(b.diferencia_kg), 0), 0);

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">ERP · Despacho</p>
          <h1>Control de despacho</h1>
          <p className="ayuda">Un camión de venta nacional espera la autorización del Gerente General si el cliente tiene deuda vencida o si con lo
            que debe supera su límite de crédito. En báscula, el peso esperado es sacos × peso por saco más 100 g por cada saco vacío; si el neto
            se aparta más de ±100 kg, el gerente encargado autoriza la salida con el motivo (recontar, repesar 10 sacos o completar los que faltan).</p>
        </div>
      </div>
      <PestanasErp activa="despacho" />
      <Resultado ok={ok} error={error} />

      <section className="tarjeta">
        <h2>Control {yo.control_activo ? 'encendido' : 'en modo aviso'}</h2>
        <p className="ayuda">{yo.control_activo
          ? 'Un camión que requiere autorización no puede pasar de «programado» hasta que se autorice aquí.'
          : 'Por ahora el sistema solo avisa: los camiones salen igual. Cuando lo encienda, el que requiera autorización no podrá pasar de «programado».'}</p>
        {yo.gg && (
          <form action={fijarControlDespacho} className="erp-decidir">
            <input type="hidden" name="volver" value="/erp/despacho" />
            <input type="hidden" name="activo" value={yo.control_activo ? 'no' : 'si'} />
            <button className={`boton boton-chico${yo.control_activo ? ' secundario' : ''}`}>{yo.control_activo ? 'Pasar a solo aviso' : 'Encender el control'}</button>
          </form>
        )}
      </section>

      <section className="tarjeta teso-tabla-tarjeta">
        <h2 style={{ padding: '16px 20px 0' }}>Camiones por salir y de los últimos 7 días</h2>
        {despachos.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No hay camiones de planta con carga en estos días.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Camión</th><th>Cliente</th><th>Crédito</th><th>Báscula</th><th></th></tr></thead>
              <tbody>
                {despachos.map((d) => {
                  const c = d.control;
                  const faltaCredito = c.credito_requiere && !c.credito_autorizado;
                  const faltaPeso = c.peso_requiere && !c.peso_autorizado;
                  return (
                    <tr key={d.asignacion_id}>
                      <td>{d.placa ?? '—'}<br /><span className="ayuda">{d.mision ?? ''} · {d.etapa} · {fechaCorta(d.fecha.slice(0, 10))}</span></td>
                      <td>{d.cliente ?? '—'}</td>
                      <td>{!c.nacional ? <span className="ayuda">Exportación</span> : c.credito_requiere
                        ? <><strong>{c.credito_autorizado ? 'Autorizado' : 'Requiere autorización'}</strong><br />
                          <span className="ayuda">Vencido {monto(num(c.vencido_bs), 'BOB')} · debe {monto(num(c.pendiente_bs), 'BOB')}{num(c.limite_bs) > 0 ? ` de ${monto(num(c.limite_bs), 'BOB')}` : ' · sin límite fijado'}</span></>
                        : 'En regla'}</td>
                      <td>{!c.pesado ? <span className="ayuda">Sin pesar</span> : c.esperado_kg === null ? <span className="ayuda">A granel</span> : (
                        <>{c.peso_requiere ? <strong>{c.peso_autorizado ? 'Autorizado' : 'Fuera de margen'}</strong> : 'Dentro de margen'}
                          <br /><span className="ayuda">Neto {kilos(num(c.neto_kg))} · esperado {kilos(num(c.esperado_kg))} · {num(c.diferencia_kg) > 0 ? '+' : ''}{num(c.diferencia_kg).toLocaleString('es-BO')} kg</span></>
                      )}{d.autorizaciones ? <><br /><span className="ayuda">{d.autorizaciones}</span></> : null}</td>
                      <td>
                        {faltaCredito && yo.gg && (
                          <form action={autorizarDespacho} className="erp-decidir">
                            <input type="hidden" name="asignacion" value={d.asignacion_id} /><input type="hidden" name="tipo" value="credito" />
                            <input type="hidden" name="volver" value="/erp/despacho" />
                            <input name="motivo" required placeholder="Motivo" aria-label="Motivo de la autorización de crédito" maxLength={300} />
                            <button className="boton boton-chico">Autorizar crédito</button>
                          </form>
                        )}
                        {faltaPeso && yo.autoriza_peso && (
                          <form action={autorizarDespacho} className="erp-decidir">
                            <input type="hidden" name="asignacion" value={d.asignacion_id} /><input type="hidden" name="tipo" value="peso" />
                            <input type="hidden" name="volver" value="/erp/despacho" />
                            <select name="accion" aria-label="Qué se hizo">{Object.entries(ACCIONES_PESO).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select>
                            <input name="motivo" required placeholder="Detalle" aria-label="Detalle de la autorización de peso" maxLength={300} />
                            <button className="boton boton-chico">Autorizar salida</button>
                          </form>
                        )}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {yo.ve && (
        <section className="tarjeta">
          <h2>Límites de crédito (venta nacional)</h2>
          {creditos.length === 0 ? <p className="ayuda">Ningún cliente tiene límite. Sin límite, cualquier deuda pide autorización.</p> : (
            <div className="tabla-desplazable">
              <table className="teso-tabla">
                <thead><tr><th>Cliente</th><th className="num">Límite</th><th className="num">Plazo</th></tr></thead>
                <tbody>
                  {creditos.map((c) => (
                    <tr key={c.tercero_id}>
                      <td><Link href={`/erp/cobros?cliente=${c.tercero_id}`}>{nombre.get(c.tercero_id) ?? 'Cliente'}</Link></td>
                      <td className="num">{monto(num(c.limite), c.moneda)}</td><td className="num">{c.plazo_dias} días</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          {yo.gg && (
            <form action={fijarCredito} className="formulario-pedido">
              <input type="hidden" name="volver" value="/erp/despacho" />
              <div className="rejilla">
                <SelectTercero terceros={terceros} etiqueta="Cliente" rol="cliente" />
                <label>Moneda<select name="moneda"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
                <label>Límite<input name="limite" inputMode="decimal" placeholder="Vacío quita el límite" /></label>
                <label>Plazo, días<input name="plazo_dias" inputMode="numeric" defaultValue="30" /></label>
              </div>
              <button className="boton">Guardar límite</button>
            </form>
          )}
        </section>
      )}

      <section className="tarjeta teso-tabla-tarjeta">
        <div className="teso-filtros" style={{ padding: '16px 20px 0' }}>
          <h2>Báscula del mes: sobrante {kilos(sobrante)} · faltante {kilos(Math.abs(faltante))}</h2>
          <form className="erp-decidir">
            <input type="month" name="mes" defaultValue={mesSel} aria-label="Mes" />
            <button className="boton boton-chico secundario">Ver</button>
          </form>
        </div>
        {bascula.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Sin camiones ensacados pesados en el mes.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Fecha</th><th>Camión</th><th>Cliente</th><th className="num">Sacos</th><th className="num">Esperado</th><th className="num">Báscula</th><th className="num">Diferencia</th><th>Autorización</th></tr></thead>
              <tbody>
                {bascula.map((b) => (
                  <tr key={b.asignacion_id}>
                    <td>{fechaCorta(b.fecha)}</td><td>{b.placa ?? '—'}</td><td>{b.cliente ?? '—'}</td><td className="num">{b.sacos}</td>
                    <td className="num">{kilos(num(b.esperado_kg))}</td><td className="num">{kilos(num(b.neto_kg))}</td>
                    <td className="num">{b.fuera_margen ? <strong>{num(b.diferencia_kg) > 0 ? '+' : ''}{num(b.diferencia_kg).toLocaleString('es-BO')} kg</strong> : `${num(b.diferencia_kg) > 0 ? '+' : ''}${num(b.diferencia_kg).toLocaleString('es-BO')} kg`}</td>
                    <td>{b.autorizacion ?? (b.fuera_margen ? 'Sin autorización' : '—')}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  );
}
