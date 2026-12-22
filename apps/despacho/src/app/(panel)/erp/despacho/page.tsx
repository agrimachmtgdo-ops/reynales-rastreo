import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ACCIONES_PESO, kilos, leerYoVentas, num } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip } from '../Controles';
import Confirmar from '../Confirmar';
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
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Control de despacho" /></>;
  const yo = leerYoVentas(yoCrudo);
  const { data: lista } = await supabase.rpc('erp_despachos_control', { p_dias: 7 });
  if (!yo.ve && !yo.autoriza_peso && !(lista ?? []).length) return <><AvisoLectura /><SinAcceso titulo="Control de despacho" /></>;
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

  const signo = (n: number) => `${n > 0 ? '+' : ''}${n.toLocaleString('es-BO')} kg`;

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Control de despacho" ayuda="Camiones que necesitan autorización antes de salir, por crédito del cliente o por peso en báscula." />
      <ComoFunciona>
        <p>Un camión de venta nacional espera la autorización del Gerente General si el cliente tiene deuda vencida o si, con lo que debe,
          supera su límite de crédito.</p>
        <p>En báscula, el peso esperado es sacos × peso por saco más 100 g por cada saco vacío. Si el neto se aparta más de ±100 kg, el gerente
          encargado autoriza la salida con el motivo (recontar, repesar 10 sacos o completar los que faltan).</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      <section className="erp-tarjeta" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 16, flexWrap: 'wrap' }}>
        <div>
          <h2 style={{ fontSize: 16, margin: 0, display: 'flex', alignItems: 'center', gap: 8 }}>
            Control de salida <Chip tono={yo.control_activo ? 'ok' : 'espera'}>{yo.control_activo ? 'Encendido' : 'Solo aviso'}</Chip>
          </h2>
          <p className="ayuda" style={{ margin: '6px 0 0', maxWidth: '70ch' }}>{yo.control_activo
            ? 'Un camión que requiere autorización no puede pasar de «programado» hasta que se autorice aquí.'
            : 'Por ahora el sistema solo avisa: los camiones salen igual. Cuando lo encienda, el que requiera autorización no podrá pasar de «programado».'}</p>
        </div>
        {yo.gg && (
          <form action={fijarControlDespacho}>
            <input type="hidden" name="volver" value="/erp/despacho" />
            <input type="hidden" name="activo" value={yo.control_activo ? 'no' : 'si'} />
            {yo.control_activo ? (
              <Confirmar texto="Apagar" claseBoton="boton boton-chico secundario" titulo="Pasar el control a solo aviso"
                detalle="Los camiones volverán a salir sin esperar autorización; el sistema solo mostrará la alerta de crédito o de peso."
                confirmar="Pasar a solo aviso" />
            ) : (
              <Confirmar texto="Encender control" claseBoton="boton boton-chico" titulo="Encender el control de despacho"
                detalle="Desde ahora, el camión de un cliente con deuda vencida o que supere su límite de crédito esperará la autorización del Gerente General, y el que salga de báscula fuera de ±100 kg esperará la del gerente encargado. No podrá pasar de «programado» hasta entonces."
                confirmar="Encender control" />
            )}
          </form>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Camiones por salir y de los últimos 7 días</h2></div>
        {despachos.length === 0 ? <p className="erp-vacio">No hay camiones de planta con carga en estos días.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Camión</th><th>Cliente</th><th>Crédito</th><th>Báscula</th><th></th></tr></thead>
              <tbody>
                {despachos.map((d) => {
                  const c = d.control;
                  const faltaCredito = c.credito_requiere && !c.credito_autorizado;
                  const faltaPeso = c.peso_requiere && !c.peso_autorizado;
                  return (
                    <tr key={d.asignacion_id}>
                      <td><strong>{d.placa ?? '—'}</strong><span className="erp-secundario">{d.mision ?? ''} · {d.etapa} · {fechaCorta(d.fecha.slice(0, 10))}</span></td>
                      <td>{d.cliente ?? '—'}</td>
                      <td>{!c.nacional ? <span className="ayuda">Exportación</span> : c.credito_requiere
                        ? <><Chip tono={c.credito_autorizado ? 'ok' : 'error'}>{c.credito_autorizado ? 'Autorizado' : 'Requiere autorización'}</Chip>
                          <span className="erp-secundario">Vencido {monto(num(c.vencido_bs), 'BOB')} · debe {monto(num(c.pendiente_bs), 'BOB')}{num(c.limite_bs) > 0 ? ` de ${monto(num(c.limite_bs), 'BOB')}` : ' · sin límite fijado'}</span></>
                        : <Chip>En regla</Chip>}</td>
                      <td>{!c.pesado ? <span className="ayuda">Sin pesar</span> : c.esperado_kg === null ? <span className="ayuda">A granel</span> : (
                        <>{c.peso_requiere
                          ? <Chip tono={c.peso_autorizado ? 'ok' : 'espera'}>{signo(num(c.diferencia_kg))}, {c.peso_autorizado ? 'autorizado' : 'fuera de margen'}</Chip>
                          : <Chip>{signo(num(c.diferencia_kg))}, en margen</Chip>}
                          <span className="erp-secundario">Neto {kilos(num(c.neto_kg))} · esperado {kilos(num(c.esperado_kg))}</span></>
                      )}{d.autorizaciones ? <span className="erp-secundario">{d.autorizaciones}</span> : null}</td>
                      <td>
                        <div className="erp-acciones-fila">
                          {faltaCredito && yo.gg && (
                            <form action={autorizarDespacho}>
                              <input type="hidden" name="asignacion" value={d.asignacion_id} /><input type="hidden" name="tipo" value="credito" />
                              <input type="hidden" name="volver" value="/erp/despacho" />
                              <Confirmar texto="Autorizar crédito" claseBoton="boton boton-chico" titulo={`Autorizar la salida de ${d.placa ?? 'este camión'}`}
                                detalle={`${d.cliente ?? 'El cliente'} tiene deuda vencida o supera su límite. Quedará registrado quién autorizó y por qué.`}
                                confirmar="Autorizar salida" motivo />
                            </form>
                          )}
                          {faltaPeso && yo.autoriza_peso && (
                            <form action={autorizarDespacho}>
                              <input type="hidden" name="asignacion" value={d.asignacion_id} /><input type="hidden" name="tipo" value="peso" />
                              <input type="hidden" name="volver" value="/erp/despacho" />
                              <Confirmar texto="Autorizar salida" claseBoton="boton boton-chico" titulo={`Autorizar el peso de ${d.placa ?? 'este camión'}`}
                                detalle={`Diferencia en báscula: ${signo(num(c.diferencia_kg))}. Indique qué se hizo y el detalle.`}
                                confirmar="Autorizar salida" motivo>
                                <label className="erp-campo">Qué se hizo
                                  <select name="accion">{Object.entries(ACCIONES_PESO).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select>
                                </label>
                              </Confirmar>
                            </form>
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

      {yo.ve && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Límites de crédito (venta nacional)</h2></div>
          {creditos.length === 0 ? <p className="erp-vacio">Ningún cliente tiene límite. Sin límite, cualquier deuda pide autorización.</p> : (
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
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
            <form action={fijarCredito} className="erp-formulario" style={{ padding: 20, borderTop: '1px solid var(--e-borde)' }}>
              <input type="hidden" name="volver" value="/erp/despacho" />
              <h3 style={{ margin: 0, fontSize: 15 }}>Fijar o quitar un límite</h3>
              <div className="erp-rejilla tres">
                <div className="ancho"><SelectTercero terceros={terceros} etiqueta="Cliente" rol="cliente" /></div>
                <label className="erp-campo">Moneda<select name="moneda"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
                <label className="erp-campo">Límite<input name="limite" inputMode="decimal" placeholder="Vacío quita el límite" /></label>
                <label className="erp-campo">Plazo, días<input name="plazo_dias" inputMode="numeric" defaultValue="30" /></label>
              </div>
              <div><button className="boton">Guardar límite</button></div>
            </form>
          )}
        </section>
      )}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza">
          <div>
            <h2>Báscula del mes</h2>
            <span className="ayuda">Sobrante {kilos(sobrante)} · faltante {kilos(Math.abs(faltante))}</span>
          </div>
          <form className="erp-buscar">
            <input type="month" name="mes" defaultValue={mesSel} aria-label="Mes" />
            <button className="boton boton-chico secundario">Ver</button>
          </form>
        </div>
        {bascula.length === 0 ? <p className="erp-vacio">Sin camiones ensacados pesados en el mes.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Fecha</th><th>Camión</th><th>Cliente</th><th className="num">Sacos</th><th className="num">Esperado</th><th className="num">Báscula</th><th>Diferencia</th><th>Autorización</th></tr></thead>
              <tbody>
                {bascula.map((b) => (
                  <tr key={b.asignacion_id}>
                    <td>{fechaCorta(b.fecha)}</td><td>{b.placa ?? '—'}</td><td>{b.cliente ?? '—'}</td><td className="num">{b.sacos}</td>
                    <td className="num">{kilos(num(b.esperado_kg))}</td><td className="num">{kilos(num(b.neto_kg))}</td>
                    <td>{!b.fuera_margen
                      ? <Chip>{signo(num(b.diferencia_kg))}, en margen</Chip>
                      : <Chip tono={b.autorizacion ? 'ok' : 'espera'}>{signo(num(b.diferencia_kg))}, {b.autorizacion ? 'autorizado' : 'sin autorizar'}</Chip>}</td>
                    <td>{b.autorizacion ?? (b.fuera_margen ? <span className="ayuda">Sin autorización</span> : '—')}</td>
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
