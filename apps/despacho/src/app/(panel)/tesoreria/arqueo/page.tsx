import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import FormularioAccion from '@/componentes/FormularioAccion';
import { MOTIVO_ARQUEO, fechaCorta, monto, periodoLibro, type Moneda } from '@/lib/tesoreria';
import PestanasTesoreria from '../Pestanas';
import { resolverArqueo } from '../accionesControl';
import ArqueoCaja, { type PersonaOpcion, type PrevioArqueo } from './ArqueoCaja';

export const dynamic = 'force-dynamic';

interface Caja { id: string; banco: string; moneda: Moneda; activa: boolean }
interface FilaArqueo {
  id: string; fecha: string; contado_en: string; custodio: string | null; motivo: string; contado: number; esperado: number; diferencia: number;
  pendientes: number; explicacion: string | null; responsable: string | null; vence: string | null; estado: 'cuadra' | 'por_resolver' | 'resuelto';
  nota_resolucion: string | null; ajuste_numero: string | null; ajuste_estado: string | null; registrado_por: string | null; es_mio: boolean; moneda: Moneda;
}

const fechaValida = (v: string | undefined) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);
const hora = (iso: string) => new Date(iso).toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', timeZone: 'America/La_Paz' });

function estadoArqueo(a: FilaArqueo, hoy: string): { texto: string; clase: string } {
  if (a.estado === 'cuadra') return { texto: 'Cuadra', clase: 'teso-chip' };
  if (a.estado === 'resuelto') return { texto: a.ajuste_numero ? `Ajustado (${a.ajuste_numero})` : 'Resuelto sin ajuste', clase: 'teso-chip teso-chip-gris' };
  if (a.ajuste_estado === 'por_aprobar') return { texto: `Ajuste ${a.ajuste_numero} por aprobar`, clase: 'teso-chip teso-chip-oro' };
  const vencido = a.vence !== null && a.vence < hoy;
  return { texto: `Por resolver · ${vencido ? 'venció' : 'vence'} ${fechaCorta(a.vence)}`, clase: `teso-chip ${vencido ? 'teso-chip-rojo' : 'teso-chip-oro'}` };
}

/** ERP · E3 · Arqueo de caja (diseño «Tesorería - E3 arqueo de caja»). */
export default async function PaginaArqueo({ searchParams }: { searchParams: Promise<{ cuenta?: string; fecha?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const hoy = hoyLaPaz();
  const [ctas, cor, per, pend] = await Promise.all([
    supabase.from('cuentas_bancarias').select('id, banco, moneda, activa').eq('clase', 'caja').eq('activa', true).order('banco'),
    supabase.rpc('tesoreria_fecha_corte'),
    supabase.rpc('personas_tesoreria'),
    supabase.from('tesoreria_operaciones').select('id', { count: 'exact', head: true }).in('estado', ['por_aprobar', 'por_revisar']),
  ]);
  const cajas = (ctas.data ?? []) as Caja[];
  const corte = (cor.data as string | null) ?? null;
  const { inicio, abierto } = periodoLibro(hoy, corte);
  const caja = cajas.find((c) => c.id === sp.cuenta) ?? cajas[0] ?? null;
  const fecha = fechaValida(sp.fecha) && sp.fecha! <= hoy && (!inicio || sp.fecha! >= inicio) ? sp.fecha! : hoy;
  const personas = ((per.data ?? []) as PersonaOpcion[]).map((p) => ({ id: p.id, nombre: p.nombre }));

  const [prev, lista] = caja && abierto
    ? await Promise.all([
      supabase.rpc('tesoreria_arqueo_previo', { p_cuenta: caja.id, p_fecha: fecha }),
      supabase.rpc('tesoreria_arqueos_lista', { p_cuenta: caja.id, p_limite: 60 }),
    ])
    : [{ data: null, error: null }, { data: [], error: null }];
  const sinMigracion = !!lista.error && /tesoreria_arqueos_lista|function/.test(lista.error.message);
  const p = prev.data as Record<string, unknown> | null;
  const previo: PrevioArqueo | null = p ? {
    caja: String(p.caja), moneda: p.moneda as Moneda, custodio_id: (p.custodio_id as string | null) ?? null,
    anterior: Number(p.anterior), entra: Number(p.entra), sale: Number(p.sale), esperado: Number(p.esperado),
    pendientes: Number(p.pendientes), pendientes_monto: Number(p.pendientes_monto),
  } : null;
  const arqueos = ((lista.data ?? []) as FilaArqueo[]).map((a) => ({ ...a, contado: Number(a.contado), esperado: Number(a.esperado), diferencia: Number(a.diferencia) }));
  const porResolver = arqueos.filter((a) => a.estado === 'por_resolver');

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería · Arqueo de caja</p>
          <h1>{caja ? `Contar la ${caja.banco}` : 'Arqueo de caja'}</h1>
          <p className="ayuda">Se cuenta al cerrar cada día con movimientos y en cada cambio de custodio. El conteo no cambia el saldo del libro: una diferencia se explica y, si hace falta, se ajusta con aprobación de otra persona.</p>
        </div>
      </div>
      <PestanasTesoreria activa="arqueo" conteos={{ revisar: pend.count ?? 0 }} />

      {sinMigracion ? (
        <section className="tarjeta"><div className="mensaje-error">Esta función todavía no está habilitada. Avise al administrador del sistema.</div></section>
      ) : !cajas.length ? (
        <section className="tarjeta"><p>No hay cajas activas. Agréguelas en <Link href="/tesoreria?ver=cuentas">Cuentas y cajas</Link>.</p></section>
      ) : !abierto && inicio ? (
        <section className="tarjeta teso-aviso-inicio">
          <h2>Los arqueos empiezan el {fechaCorta(inicio)}</h2>
          <p>Lo que hay en cada caja al corte del {fechaCorta(corte)} se carga como saldo inicial en <Link href="/tesoreria?ver=cuentas">Cuentas y cajas</Link>, con el arqueo de ese día como soporte.</p>
        </section>
      ) : (
        <>
          <form action="/tesoreria/arqueo" className="tarjeta teso-form-linea teso-libro-filtro">
            <label>Caja
              <select name="cuenta" defaultValue={caja?.id}>
                {cajas.map((c) => <option key={c.id} value={c.id}>{c.banco} · {c.moneda === 'USD' ? 'USD' : 'Bs'}</option>)}
              </select>
            </label>
            <label>Fecha del conteo<input type="date" name="fecha" defaultValue={fecha} min={inicio ?? undefined} max={hoy} /></label>
            <button className="boton secundario" type="submit">Ver</button>
          </form>
          {prev.error ? (
            <section className="tarjeta"><div className="mensaje-error">{detalleError(prev.error)}</div>
              {/saldo inicial/i.test(prev.error.message) && <p><Link href="/tesoreria?ver=cuentas">Cargar el saldo inicial</Link></p>}</section>
          ) : previo && caja && (
            <ArqueoCaja key={`${caja.id}-${fecha}`} cuentaId={caja.id} fecha={fecha} previo={previo} personas={personas} />
          )}

          {porResolver.length > 0 && (
            <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-resolver">
              <div className="teso-tabla-cabeza"><h2 id="titulo-resolver">Diferencias por resolver · {porResolver.length}</h2></div>
              <div className="teso-resolver-lista">
                {porResolver.map((a) => (
                  <div key={a.id} className="teso-resolver">
                    <div>
                      <strong className={a.diferencia < 0 ? 'teso-rojo' : 'teso-verde'}>{a.diferencia < 0 ? 'Faltante' : 'Sobrante'} {monto(Math.abs(a.diferencia), a.moneda)}</strong>
                      <span className="sub-celda">Arqueo del {fechaCorta(a.fecha)} · {a.explicacion} · resuelve {a.responsable ?? '—'} hasta {fechaCorta(a.vence)}</span>
                    </div>
                    {a.ajuste_estado === 'por_aprobar' ? (
                      <span className="ayuda">El ajuste {a.ajuste_numero} espera aprobación en <Link href="/tesoreria/revisar">Por revisar</Link>.</span>
                    ) : (
                      <div className="teso-botones-fila">
                        <FormularioAccion accion={resolverArqueo.bind(null, a.id, 'sin_ajuste')} boton="Se recuperó: cerrar" claseBoton="boton secundario" clase="teso-form-linea"
                          confirmar={{ titulo: 'Cerrar la diferencia sin ajuste', texto: 'El libro no cambia. Use esto si el dinero apareció o se devolvió.', accion: 'Cerrar sin ajuste', motivo: { etiqueta: 'Qué pasó (al menos 10 letras)', minimo: 10 } }}
                          campoMotivo="nota"><span /></FormularioAccion>
                        <FormularioAccion accion={resolverArqueo.bind(null, a.id, 'ajustar')} boton="Pedir ajuste" clase="teso-form-linea"
                          confirmar={{ titulo: `Pedir ajuste de ${monto(Math.abs(a.diferencia), a.moneda)}`, texto: `Se registra «${a.diferencia < 0 ? 'Faltante' : 'Sobrante'} de caja» por aprobar. Lo aprueba otra persona (administración o gerencia) y recién ahí cambia el libro.`, accion: 'Pedir ajuste', motivo: { etiqueta: 'Por qué no se recuperó (al menos 10 letras)', minimo: 10 } }}
                          campoMotivo="nota"><span /></FormularioAccion>
                      </div>
                    )}
                  </div>
                ))}
              </div>
            </section>
          )}

          <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-arqueos">
            <div className="teso-tabla-cabeza">
              <h2 id="titulo-arqueos">Arqueos de esta caja</h2>
              <span className="ayuda">{arqueos[0] ? `Último: ${fechaCorta(arqueos[0].fecha)} ${hora(arqueos[0].contado_en)}` : 'Todavía sin arqueos'} · no se editan ni se borran</span>
            </div>
            <div className="tabla-desplazable">
              <table className="tabla-tarjetas teso-tabla">
                <thead><tr><th>Cuándo</th><th>Custodio · explicación</th><th className="num">Libro</th><th className="num">Contado</th><th className="num">Diferencia</th><th>Estado</th></tr></thead>
                <tbody>
                  {arqueos.map((a) => {
                    const e = estadoArqueo(a, hoy);
                    return (
                      <tr key={a.id}>
                        <td data-etiqueta="Cuándo">{fechaCorta(a.fecha)} · {hora(a.contado_en)}</td>
                        <td data-etiqueta="Custodio">
                          <strong>{a.custodio ?? 'Sin custodio'}</strong>
                          <span className="sub-celda">{[MOTIVO_ARQUEO[a.motivo] ?? a.motivo, a.explicacion, a.nota_resolucion, a.registrado_por ? `contó ${a.es_mio ? 'usted' : a.registrado_por}` : null].filter(Boolean).join(' · ')}</span>
                        </td>
                        <td className="num" data-etiqueta="Libro">{monto(a.esperado, a.moneda)}</td>
                        <td className="num" data-etiqueta="Contado">{monto(a.contado, a.moneda)}</td>
                        <td className={`num ${a.diferencia < 0 ? 'teso-rojo' : a.diferencia > 0 ? 'teso-verde' : ''}`} data-etiqueta="Diferencia">
                          <strong>{a.diferencia === 0 ? '0,00' : `${a.diferencia < 0 ? '− ' : '+ '}${monto(Math.abs(a.diferencia), a.moneda)}`}</strong>
                        </td>
                        <td data-etiqueta="Estado"><span className={e.clase}>{e.texto}</span></td>
                      </tr>
                    );
                  })}
                  {!arqueos.length && <tr><td colSpan={6} className="ayuda">Todavía no se contó esta caja.</td></tr>}
                </tbody>
              </table>
            </div>
          </section>
        </>
      )}
    </div>
    </>
  );
}
