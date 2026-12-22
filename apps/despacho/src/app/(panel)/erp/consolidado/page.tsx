import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { detalleError } from '@/lib/errores';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { leerYo } from '@/lib/erp';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { ESTADOS_APERTURA, RUBROS, porPlanta, type Apertura, type Control, type Moneda, type Saldo } from '@/lib/consolidado';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, type Tono } from '../Controles';
import Confirmar from '../Confirmar';
import { anotarApertura, anularApertura, asignarPlanta, crearApertura, decidirApertura, fijarPlantaAcopio, presentarApertura } from '../acciones';

export const dynamic = 'force-dynamic';

type Unidad = { id: string; nombre: string };
type SinPlanta = { tipo: string; id: string; fecha: string; documento: string | null; tercero: string; moneda: Moneda; importe: number };
type Detalle = { unidad: string; titular_id: string | null; titular: string; importe: number };

const TITULO = 'Consolidado por planta';
const UUID = /^[0-9a-f-]{36}$/i;
const TONO: Record<Apertura['estado'], Tono> = { borrador: 'neutral', presentada: 'espera', validada: 'ok', anulada: 'neutral' };
const TIPOS: Record<string, string> = {
  factura: 'Factura', cobro: 'Cobro', compra: 'Compra', pago: 'Pago', soya: 'Soya', soya_ajuste: 'Ajuste de soya', flete: 'Flete', estiba: 'Estiba', ajuste_cierre: 'Ajuste de cierre',
};
const cifra = (n: number | string | null, m: Moneda) => (n === null ? '—' : monto(Number(n), m));

/** ERP › Resumen financiero › Consolidado por planta (F2): saldos al corte, controles y acta de apertura. No cambia ningún saldo. */
export default async function PaginaConsolidado({ searchParams }: {
  searchParams: Promise<{ ok?: string; error?: string; corte?: string; id?: string; rubro?: string; moneda?: string }>;
}) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo } = await supabase.rpc('erp_yo');
  const yo = leerYo(yoCrudo);
  if (!yo.acceso) return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  if (q.id && UUID.test(q.id)) return <><AvisoLectura /><Acta id={q.id} ok={q.ok} error={q.error} /></>;

  const hoy = hoyLaPaz();
  const corte = q.corte && /^\d{4}-\d{2}-\d{2}$/.test(q.corte) ? q.corte : hoy;
  const { data: saldosCrudos, error } = await supabase.rpc('fin_consolidado', { p_corte: corte, p_unidad: null });
  if (error?.code === '42501') return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  if (error) return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  const rubro = q.rubro && q.rubro in RUBROS ? q.rubro : null;
  const moneda: Moneda = q.moneda === 'USD' ? 'USD' : 'BOB';
  const [controlesR, actasR, unidadesR, sinR, detalleR] = await Promise.all([
    supabase.rpc('fin_consolidado_controles', { p_corte: corte }),
    supabase.rpc('fin_aperturas_lista'),
    supabase.rpc('fin_unidades'),
    supabase.rpc('fin_sin_planta'),
    rubro ? supabase.rpc('fin_consolidado_detalle', { p_rubro: rubro, p_moneda: moneda, p_corte: corte, p_unidad: null }) : Promise.resolve({ data: [], error: null }),
  ]);
  const falla = controlesR.error ?? actasR.error ?? unidadesR.error ?? sinR.error ?? detalleR.error;
  if (falla) return <><AvisoLectura /><FaltaMigracion error={falla} titulo={TITULO} /></>;
  const saldos = (saldosCrudos ?? []) as Saldo[];
  const plantas = porPlanta(saldos);
  const controles = ((controlesR.data ?? []) as Control[]).filter((c) => Number(c.cantidad) > 0);
  const actas = (actasR.data ?? []) as Apertura[];
  const unidades = (unidadesR.data ?? []) as Unidad[];
  const sinPlanta = (sinR.data ?? []) as SinPlanta[];
  const detalle = (detalleR.data ?? []) as Detalle[];
  const gerencia = yo.asigna_cargos;
  const libres = unidades.filter((u) => !actas.some((a) => a.unidad_id === u.id && a.estado !== 'anulada'));
  const acopioSinPlanta = saldos.some((s) => !s.unidad_id && (s.rubro === 'productores' || s.rubro === 'anticipos_productores'));

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda={`Saldos al ${fechaCorta(corte)}. Bolivianos y dólares por separado.`}>
        <form className="erp-filtros" action="/erp/consolidado">
          <label className="erp-campo">Fecha de corte<input type="date" name="corte" defaultValue={corte} max={hoy} required /></label>
          <button className="boton secundario">Ver</button>
        </form>
      </Encabezado>
      <ComoFunciona>
        <p>Las cifras salen de los mismos registros que usan Tesorería, Cuentas por cobrar, Cuentas por pagar y las cuentas de productores. Esta pantalla no registra ni cambia ningún saldo.</p>
        <p>Cada caja, banco y operación pertenece a una planta. Lo que todavía no la tiene aparece como «Sin planta» y no se reparte.</p>
        <p>El acta de apertura compara lo que dice el sistema con lo que respaldan los documentos. La prepara administración y la valida el Gerente General; no puede ser la misma persona.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />

      {controles.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Por resolver</h2></div>
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Control</th><th className="num">Cantidad</th><th>Efecto</th></tr></thead>
              <tbody>
                {controles.map((c) => (
                  <tr key={c.clave}>
                    <td>{c.enlace ? <Link href={c.enlace}>{c.titulo}</Link> : c.titulo}</td>
                    <td className="num">{c.cantidad}</td>
                    <td>{c.bloquea ? <Chip tono="espera">Impide validar la apertura</Chip> : <Chip>Informativo</Chip>}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}

      {plantas.length === 0 ? <section className="erp-tarjeta"><p>No hay saldos a esa fecha.</p></section> : null}
      {plantas.map((p) => (
        <section key={p.unidad} className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>{p.unidad}</h2></div>
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Concepto</th><th>Tipo</th><th className="num">Bolivianos</th><th className="num">Dólares</th></tr></thead>
              <tbody>
                {p.filas.map((f) => (
                  <tr key={f.rubro}>
                    <td>{RUBROS[f.rubro] ?? f.rubro}</td>
                    <td>{f.lado === 'activo' ? 'A favor' : 'Se debe'}</td>
                    {(['BOB', 'USD'] as const).map((m) => (
                      <td key={m} className="num">{f[m] === null ? '—' : <Link href={`/erp/consolidado?corte=${corte}&rubro=${f.rubro}&moneda=${m}#detalle`}>{cifra(f[m], m)}</Link>}</td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      ))}

      {rubro && (
        <section id="detalle" className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>{RUBROS[rubro]} · {moneda === 'USD' ? 'dólares' : 'bolivianos'}</h2><Link href={`/erp/consolidado?corte=${corte}`}>Cerrar</Link></div>
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Titular</th><th>Planta</th><th className="num">Saldo</th></tr></thead>
              <tbody>
                {detalle.map((d) => <tr key={`${d.unidad}|${d.titular_id}`}><td>{d.titular}</td><td>{d.unidad}</td><td className="num">{cifra(d.importe, moneda)}</td></tr>)}
                {detalle.length === 0 ? <tr><td colSpan={3}>Sin saldos.</td></tr> : null}
              </tbody>
            </table>
          </div>
        </section>
      )}

      {yo.registra && acopioSinPlanta && (
        <section className="erp-tarjeta">
          <h2>Planta de los productores de acopio</h2>
          <form action={fijarPlantaAcopio} className="erp-filtros">
            <input type="hidden" name="volver" value="/erp/consolidado" />
            <SelectPlanta unidades={unidades} />
            <Confirmar texto="Guardar" titulo="Asignar la planta de los productores" detalle="Las cuentas de productores se mostrarán en esa planta. Sus saldos no cambian." confirmar="Guardar" />
          </form>
        </section>
      )}

      {sinPlanta.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Operaciones sin planta</h2></div>
          <form action={asignarPlanta}>
            <input type="hidden" name="volver" value="/erp/consolidado" />
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr>{yo.registra ? <th>Marcar</th> : null}<th>Fecha</th><th>Operación</th><th>Tercero</th><th className="num">Importe</th></tr></thead>
                <tbody>
                  {sinPlanta.map((s) => (
                    <tr key={`${s.tipo}|${s.id}|${s.moneda}`}>
                      {yo.registra ? <td><input type="checkbox" name="operacion" value={`${s.tipo}|${s.id}`} aria-label={`Marcar ${TIPOS[s.tipo] ?? s.tipo} ${s.documento ?? ''}`} /></td> : null}
                      <td>{fechaCorta(s.fecha)}</td><td>{TIPOS[s.tipo] ?? s.tipo}<span className="erp-secundario">{s.documento}</span></td><td>{s.tercero}</td>
                      <td className="num">{cifra(s.importe, s.moneda)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            {yo.registra && (
              <div className="erp-filtros">
                <SelectPlanta unidades={unidades} />
                <Confirmar texto="Asignar planta" titulo="Asignar la planta a lo marcado" detalle="Solo indica a qué planta pertenece. El documento y su importe no cambian." confirmar="Asignar" motivo />
              </div>
            )}
          </form>
        </section>
      )}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Actas de apertura</h2></div>
        <div className="erp-tabla-envoltura">
          <table className="erp-tabla">
            <thead><tr><th>Planta</th><th>Corte</th><th>Estado</th><th>Preparó</th><th>Validó</th></tr></thead>
            <tbody>
              {actas.map((a) => (
                <tr key={a.id}><td><Link href={`/erp/consolidado?id=${a.id}`}><strong>{a.unidad}</strong></Link></td><td>{fechaCorta(a.corte)}</td>
                  <td><Chip tono={TONO[a.estado]}>{ESTADOS_APERTURA[a.estado]}</Chip></td><td>{a.preparada_por ?? '—'}</td><td>{a.validada_por ?? '—'}</td></tr>
              ))}
              {actas.length === 0 ? <tr><td colSpan={5}>Todavía no hay actas.</td></tr> : null}
            </tbody>
          </table>
        </div>
        {yo.registra && libres.length > 0 && (
          <form action={crearApertura} className="erp-filtros">
            <input type="hidden" name="volver" value="/erp/consolidado" />
            <SelectPlanta unidades={libres} />
            <label className="erp-campo">Fecha de corte<input type="date" name="corte" required max={hoy} defaultValue={corte} /></label>
            <button className="boton">Preparar acta</button>
          </form>
        )}
      </section>
      {gerencia ? <p className="erp-decidir">
        <a href={`/erp/consolidado/paquete?corte=${corte}`} className="boton secundario erp-boton-link">Descargar totales para Gerencia</a>
        <Link href="/erp/consolidado/gerencial" className="boton secundario erp-boton-link">Reunir plantas</Link>
      </p> : null}
    </>
  );
}

function SelectPlanta({ unidades }: { unidades: Unidad[] }) {
  return (
    <label className="erp-campo">Planta<select name="unidad" required defaultValue={unidades.length === 1 ? unidades[0]!.id : ''}>
      <option value="" disabled>Elija…</option>
      {unidades.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}</select></label>
  );
}

async function Acta({ id, ok, error }: { id: string; ok?: string; error?: string }) {
  const supabase = await crearClienteServidor();
  const [{ data: yoCrudo }, { data, error: eA }] = await Promise.all([supabase.rpc('erp_yo'), supabase.rpc('fin_aperturas_lista')]);
  const yo = leerYo(yoCrudo);
  const a = ((data ?? []) as Apertura[]).find((x) => x.id === id);
  if (eA || !a) return <><Encabezado titulo="Acta de apertura" /><Resultado error={eA ? detalleError(eA) : 'No se encontró esa acta.'} /></>;
  const volver = `/erp/consolidado?id=${a.id}`;
  const edita = yo.registra && a.estado === 'borrador';
  const faltan = a.cuadro.filter((l) => l.estado === 'sin_documentar').length;
  const distintas = a.cuadro.filter((l) => l.estado === 'con_diferencia').length;
  return (
    <>
      <Encabezado titulo={`Apertura de ${a.unidad}`} ayuda={`Saldos al ${fechaCorta(a.corte)}.`}>
        <Link href="/erp/consolidado" className="boton secundario erp-boton-link">Volver</Link>
      </Encabezado>
      <Resultado ok={ok} error={error} />
      <section className="erp-cifras" aria-label="Resumen">
        <div className="erp-cifra"><span>Estado</span><strong><Chip tono={TONO[a.estado]}>{ESTADOS_APERTURA[a.estado]}</Chip></strong></div>
        <div className="erp-cifra"><span>Sin documentar</span><strong>{faltan}</strong></div>
        <div className="erp-cifra"><span>Con diferencia</span><strong>{distintas}</strong></div>
      </section>
      {a.motivo ? <p className="erp-secundario">{a.estado === 'anulada' ? 'Anulada' : 'Devuelta'}: {a.motivo}</p> : null}
      {a.estado !== 'anulada' && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Concepto</th><th className="num">Sistema</th><th className="num">Documentado</th><th className="num">Diferencia</th><th>Respaldo</th>{edita ? <th>Acción</th> : null}</tr></thead>
              <tbody>
                {a.cuadro.map((l) => (
                  <tr key={`${l.rubro}|${l.moneda}`}>
                    <td>{RUBROS[l.rubro] ?? l.rubro}</td>
                    <td className="num">{cifra(l.sistema, l.moneda)}</td><td className="num">{cifra(l.documentado, l.moneda)}</td>
                    <td className="num">{l.estado === 'con_diferencia' ? <Chip tono="error">{cifra(l.diferencia, l.moneda)}</Chip> : l.estado === 'conforme' ? <Chip tono="ok">Conforme</Chip> : '—'}</td>
                    <td>{l.fuente ?? 'Sin documentar'}<span className="erp-secundario">{l.responsable}</span></td>
                    {edita ? <td><form action={anotarApertura}>
                      <input type="hidden" name="volver" value={volver} /><input type="hidden" name="id" value={a.id} />
                      <input type="hidden" name="rubro" value={l.rubro} /><input type="hidden" name="moneda" value={l.moneda} />
                      <Confirmar texto={l.documentado === null ? 'Documentar' : 'Corregir'} titulo={`${RUBROS[l.rubro] ?? l.rubro} (${l.moneda === 'USD' ? 'dólares' : 'bolivianos'})`} confirmar="Guardar">
                        <CamposRespaldo l={{ documentado: l.documentado, fuente: l.fuente, responsable: l.responsable }} />
                      </Confirmar></form></td> : null}
                  </tr>
                ))}
                {a.cuadro.length === 0 ? <tr><td colSpan={edita ? 6 : 5}>El sistema no tiene saldos a esa fecha.</td></tr> : null}
              </tbody>
            </table>
          </div>
        </section>
      )}
      <div className="erp-filtros">
        {edita && (
          <>
            <form action={anotarApertura}>
              <input type="hidden" name="volver" value={volver} /><input type="hidden" name="id" value={a.id} />
              <Confirmar texto="Agregar otro saldo" titulo="Saldo que no figura en el sistema" confirmar="Guardar" claseBoton="boton secundario">
                <label className="erp-campo">Concepto<select name="rubro" required defaultValue=""><option value="" disabled>Elija…</option>
                  {Object.entries(RUBROS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
                <label className="erp-campo">Moneda<select name="moneda" defaultValue="BOB"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
                <CamposRespaldo />
              </Confirmar>
            </form>
            <form action={presentarApertura}><input type="hidden" name="volver" value={volver} /><input type="hidden" name="id" value={a.id} />
              <Confirmar texto="Presentar al Gerente General" titulo="Presentar el acta" detalle="Mientras espera la validación no se puede modificar." confirmar="Presentar" /></form>
          </>
        )}
        {a.puedo_validar && (
          <>
            <form action={decidirApertura}><input type="hidden" name="volver" value={volver} /><input type="hidden" name="id" value={a.id} /><input type="hidden" name="decision" value="validar" />
              <Confirmar texto="Validar" titulo="Validar la apertura" detalle="Los importes quedan guardados como apertura de la planta. No se crea ningún movimiento." confirmar="Validar" /></form>
            <form action={decidirApertura}><input type="hidden" name="volver" value={volver} /><input type="hidden" name="id" value={a.id} /><input type="hidden" name="decision" value="devolver" />
              <Confirmar texto="Devolver" titulo="Devolver el acta" confirmar="Devolver" motivo claseBoton="boton secundario" /></form>
          </>
        )}
        {yo.registra && (a.estado === 'borrador' || a.estado === 'presentada') && (
          <form action={anularApertura}><input type="hidden" name="volver" value={volver} /><input type="hidden" name="id" value={a.id} />
            <Confirmar texto="Anular acta" titulo="Anular el acta" confirmar="Anular" peligro motivo /></form>
        )}
      </div>
    </>
  );
}

function CamposRespaldo({ l }: { l?: Pick<Apertura['cuadro'][number], 'documentado' | 'fuente' | 'responsable'> }) {
  return (
    <>
      <label className="erp-campo">Importe según el documento<input name="documentado" required inputMode="decimal" defaultValue={l?.documentado ?? undefined} /></label>
      <label className="erp-campo">Documento de respaldo<input name="fuente" required minLength={5} maxLength={200} defaultValue={l?.fuente ?? undefined} placeholder="Por ejemplo, extracto del 31/12/2026" /></label>
      <label className="erp-campo">Responsable<input name="responsable" required minLength={3} maxLength={120} defaultValue={l?.responsable ?? undefined} /></label>
    </>
  );
}
