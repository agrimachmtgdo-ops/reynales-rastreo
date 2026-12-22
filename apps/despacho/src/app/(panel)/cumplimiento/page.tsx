import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaBo } from '@/lib/fechas';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarCumplimiento, cargarTransportistas } from '@/lib/cumplimientoServidor';
import { cargarReporte } from '@/lib/reportesServidor';
import {
  cumplimientoPorCliente, filtrarR2b, fichasUnicas, INCOTERMS, leerFiltrosCumplimiento, motivoFalla, otifPorSemana,
  parametrosCumplimiento, resumirCumplimiento, textoCausa, type EnvioCumplimiento, type FiltrosCumplimiento,
} from '@/lib/cumplimiento';
import { fichasTransportistas, formatoHoras, formatoPct, formatoTn } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import BotonImprimir from '@/componentes/BotonImprimir';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import FormularioAccion from '@/componentes/FormularioAccion';
import { BarraMeta, GraficoBarras, GraficoColumnas } from '@/componentes/GraficosReporte';
import NavReportes from '@/componentes/NavReportes';
import { cargarMetas } from '@/lib/metasServidor';
import { confirmarCausa, fijarAjustesCumplimiento, reabrirExclusion, validarExclusion } from './acciones';
import {
  CAUSAS_FALLA, estadoFalla, fallasPorResponsable, nombreCausaFalla, nombrePunto, NOMBRE_RESPONSABLE, ordenPorResolver, PUNTOS,
  resumirR2b, TEXTO_ESTADO, textoSugerencia,
} from '@/lib/causasFalla';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

const fechaCorta = (f: string) => fechaBo(f);
const de = (a: number, b: number) => (b > 0 ? `${a} de ${b}` : 'sin datos');

function Cifra({ titulo, valor, detalle }: { titulo: string; valor: string; detalle?: string }) {
  return (
    <div className="cifra">
      <span className="cifra-titulo">{titulo}</span>
      <span className="cifra-valor">{valor}</span>
      {detalle && <span className="cifra-detalle">{detalle}</span>}
    </div>
  );
}

/** Cumplimiento de entregas (OTIF) y de transportistas, para gerencia. */
export default async function PaginaCumplimiento({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const filtros = leerFiltrosCumplimiento(await searchParams);
  const supabase = await crearClienteServidor();
  const [{ data: clientes }, { data: permisos }] = await Promise.all([
    supabase.from('clientes').select('id, razon_social').order('razon_social'),
    consultarPermisos(supabase),
  ]);
  const esComercial = permisos.soloClientesPropios;
  const validaExclusiones = permisos.esAdmin || permisos.perfiles.includes('gerencia');
  const confirmaCausas = permisos.editaOperacion || permisos.perfiles.includes('gerencia');
  const vista = esComercial || (filtros.vista === 'exclusiones' && !validaExclusiones) ? 'envios' : filtros.vista;
  const hayFiltros = !!(filtros.cliente || filtros.incoterm || filtros.responsable || filtros.punto);

  return (
    <>
      <AvisoLectura />
      <NavReportes activa={vista === 'transportistas' ? 'transportistas' : 'cumplimiento'} esComercial={esComercial} veCostos={permisos.veCostos}
        titulo={vista === 'transportistas' ? 'Transportistas' : 'Cumplimiento'}
        descripcion={vista === 'envios'
          ? `Envíos con entrega comprometida del ${fechaCorta(filtros.desde)} al ${fechaCorta(filtros.hasta)}: ¿llegaron a tiempo y completos (OTIF)?`
          : `Camiones pedidos para envíos con carga del ${fechaCorta(filtros.desde)} al ${fechaCorta(filtros.hasta)}.`}
        acciones={<>
          <a className="boton secundario" href={`/cumplimiento/exportar?${parametrosCumplimiento({ ...filtros, vista })}`}>Excel</a>
          <BotonImprimir principal texto="Imprimir" />
        </>} />
      <section className="tarjeta">
        {!esComercial && (
          <nav className="pestanas no-imprimir" aria-label="Vistas de cumplimiento">
            {(['envios', ...(validaExclusiones ? ['exclusiones' as const] : []), 'transportistas'] as const).map((v) => (
              <Link key={v} href={`/cumplimiento?${parametrosCumplimiento(filtros, { vista: v })}`}
                className={v === vista ? 'activa' : undefined} aria-current={v === vista ? 'page' : undefined}>
                {v === 'envios' ? 'Envíos (OTIF)' : v === 'exclusiones' ? 'Exclusiones para validar' : 'Transportistas'}
              </Link>
            ))}
          </nav>
        )}

        <FiltrosAutomaticos className="filtros-reporte no-imprimir">
          {vista !== 'envios' && <input type="hidden" name="vista" value={vista} />}
          <label>{vista === 'envios' ? 'Comprometidos desde' : 'Carga desde'}<input type="date" name="desde" defaultValue={filtros.desde} /></label>
          <label>Hasta<input type="date" name="hasta" defaultValue={filtros.hasta} /></label>
          {vista !== 'transportistas' && (
            <>
              <label>Cliente
                <select name="cliente" defaultValue={filtros.cliente ?? ''}>
                  <option value="">Todos</option>
                  {(clientes ?? []).map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
                </select>
              </label>
              <label>Incoterm
                <select name="incoterm" defaultValue={filtros.incoterm ?? ''}>
                  <option value="">Todos</option>
                  {INCOTERMS.map((i) => <option key={i} value={i}>{i}</option>)}
                </select>
              </label>
              <label>Responsable
                <select name="responsable" defaultValue={filtros.responsable ?? ''}>
                  <option value="">Todos</option>
                  {Object.entries(NOMBRE_RESPONSABLE).map(([k, n]) => <option key={k} value={k}>{n}</option>)}
                  <option value="sin_causa">Sin causa</option>
                </select>
              </label>
              <label>Dónde se mide
                <select name="punto" defaultValue={filtros.punto ?? ''}>
                  <option value="">Todos</option>
                  {PUNTOS.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
                </select>
              </label>
              <div className="acciones-filtro">
                <button className="boton">Aplicar</button>
                {hayFiltros && <Link href={`/cumplimiento?${parametrosCumplimiento({ ...filtros, cliente: undefined, incoterm: undefined, responsable: undefined, punto: undefined })}`} className="enlace-cancelar">Quitar filtros</Link>}
              </div>
            </>
          )}
        </FiltrosAutomaticos>
      </section>

      {vista === 'envios' ? <VistaEnvios filtros={filtros} esAdmin={permisos.esAdmin} confirmaCausas={confirmaCausas} />
        : vista === 'exclusiones' ? <VistaExclusiones filtros={filtros} />
        : <VistaTransportistas filtros={filtros} />}
    </>
  );
}

async function VistaEnvios({ filtros, esAdmin, confirmaCausas }: { filtros: FiltrosCumplimiento; esAdmin: boolean; confirmaCausas: boolean }) {
  const supabase = await crearClienteServidor();
  const [{ datos, error }, { data: transportistas }, { count: sinPunto, error: errorPunto }] = await Promise.all([
    cargarCumplimiento(filtros),
    confirmaCausas ? supabase.from('transportistas').select('id, razon_social').order('razon_social') : Promise.resolve({ data: [] }),
    supabase.from('pedidos').select('id', { count: 'exact', head: true }).is('punto_medicion', null).in('estado', ['borrador', 'confirmado', 'en_ejecucion']),
  ]);
  if (error || !datos) return <section className="tarjeta mensaje-error">No se pudo calcular el cumplimiento: {error}</section>;
  const { ajustes } = datos;
  const envios = filtrarR2b(datos.envios, filtros);
  const r = resumirCumplimiento(envios);
  const r2 = resumirR2b(envios);
  const tieneR2b = datos.envios.some((e) => e.punto_confirmado !== undefined);
  const porResponsable = fallasPorResponsable(envios);
  const meta = Number(ajustes.meta_pct) / 100;
  const semanas = otifPorSemana(envios, filtros);
  const clientes = cumplimientoPorCliente(envios);
  const fallas = envios.filter((e) => e.otif === false).sort((a, b) => ordenPorResolver(a) - ordenPorResolver(b));
  const listaTransportistas = (transportistas ?? []) as { id: string; razon_social: string }[];
  const pctC = r2.conOtifControlable > 0 ? r2.otifControlable / r2.conOtifControlable : null;
  const excluidasTexto = Object.entries(r2.excluidasPor).map(([k, n]) => `${NOMBRE_RESPONSABLE[k as keyof typeof NOMBRE_RESPONSABLE].toLowerCase()} ${n}`).join(', ');

  return (
    <>
      <section className="tarjeta">
        {datos.solo_propios && <p className="ayuda" style={{ marginTop: 0 }}>Ve solo los clientes a su cargo.</p>}
        {!errorPunto && (sinPunto ?? 0) > 0 && (
          <p className="aviso-envio-completo no-imprimir" style={{ marginTop: 0 }}>
            {sinPunto} {sinPunto === 1 ? 'pedido abierto no tiene' : 'pedidos abiertos no tienen'} confirmado dónde se mide la entrega (se miden como antes).{' '}
            <Link href="/pedidos/punto-medicion">Revisarlos</Link>
          </p>
        )}
        {tieneR2b && (
          <div className="r2b-cifras">
            <div className="r2b-cifra principal">
              <span className="r2b-cifra-titulo">OTIF bruto · cuenta todo</span>
              <span className="r2b-cifra-valor">{formatoPct(r.pctOtif)} <small>meta {ajustes.meta_pct} %</small></span>
              <span className="r2b-cifra-detalle">{de(r.otif, r.conOtif)} envíos completos y a tiempo · {r2.fallas} {r2.fallas === 1 ? 'falla' : 'fallas'} · la meta se lee contra esta cifra</span>
            </div>
            <div className="r2b-cifra">
              <span className="r2b-cifra-titulo">OTIF controlable</span>
              <span className="r2b-cifra-valor">{formatoPct(pctC)}</span>
              <span className="r2b-cifra-detalle">{de(r2.otifControlable, r2.conOtifControlable)}{r2.excluidas ? ` · deja fuera ${r2.excluidas} ${r2.excluidas === 1 ? 'falla ajena validada' : 'fallas ajenas validadas'} por gerencia (${excluidasTexto})` : ' · ninguna falla excluida por gerencia'}</span>
            </div>
            <div className={`r2b-cifra ${r2.sinCausa ? 'alerta' : ''}`}>
              <span className="r2b-cifra-titulo">Fallas sin causa</span>
              <span className="r2b-cifra-valor">{r2.sinCausa}</span>
              <span className="r2b-cifra-detalle">Logística confirma la causa en la lista de abajo · hasta confirmarla cuenta como propia</span>
            </div>
            <div className="r2b-cifra dorada">
              <span className="r2b-cifra-titulo">Exclusiones por validar</span>
              <span className="r2b-cifra-valor">{r2.pendientes}</span>
              <span className="r2b-cifra-detalle">Gerencia decide si salen del controlable · mientras tanto cuentan en los dos</span>
            </div>
          </div>
        )}
        <div className="cifras" style={{ marginTop: tieneR2b ? 16 : 0 }}>
          {!tieneR2b && <Cifra titulo="OTIF" valor={formatoPct(r.pctOtif)} detalle={`${de(r.otif, r.conOtif)} envíos · meta ${ajustes.meta_pct} %`} />}
          <Cifra titulo="A tiempo" valor={formatoPct(r.pctATiempo)} detalle={`${de(r.aTiempo, r.medidos)} · tolerancia ${ajustes.tolerancia_dias} ${Number(ajustes.tolerancia_dias) === 1 ? 'día' : 'días'}${r.porHora ? ` · ${r.porHora} por hora (±${ajustes.tolerancia_min} min)` : ''}`} />
          <Cifra titulo="Completo" valor={formatoPct(r.pctCompleto)} detalle={`${de(r.completos, r.conPeso)} con peso · ±${ajustes.tolerancia_pct} %`} />
          <Cifra titulo="Envíos medidos" valor={String(r.medidos)}
            detalle={`${r.vencidos} ${r.vencidos === 1 ? 'vencido' : 'vencidos'} sin entregar · ${r.cancelados} ${r.cancelados === 1 ? 'cancelado' : 'cancelados'} por causa propia`} />
          <Cifra titulo="Atraso promedio" valor={r.diasAtrasoPromedio === null ? '—' : `${r.diasAtrasoPromedio.toFixed(1).replace('.', ',')} días`} detalle="de los envíos que llegaron tarde" />
          <Cifra titulo="Toneladas faltantes" valor={`${formatoTn(r.toneladasFaltantes)} TN`} detalle="en envíos incompletos" />
          {(() => {
            const entregados = envios.filter((e) => e.hito === 'entrega' && e.medicion === 'medido');
            const confirmados = entregados.filter((e) => e.recibido_confirmado).length;
            return entregados.length > 0 && envios.some((e) => e.recibido_confirmado !== undefined) ? (
              <Cifra titulo="Recepción confirmada" valor={`${confirmados} de ${entregados.length}`}
                detalle="envíos entregados con prueba de entrega; los demás se miden con el peso de fábrica" />
            ) : null;
          })()}
        </div>
        <p className="ayuda" style={{ marginBottom: 0 }}>
          Se mide contra la fecha y las toneladas comprometidas con el cliente; solo los cambios que pidió el cliente las mueven.
          Un envío vencido sin entregar ya cuenta como atrasado. Los que aún no vencen no se cuentan.
        </p>
      </section>

      {envios.length === 0 ? (
        <section className="tarjeta"><p>No hay envíos con entrega comprometida vencida o cumplida en este período{filtros.cliente || filtros.incoterm ? ' con estos filtros' : ''}.</p></section>
      ) : (
        <>
          <section className="tarjeta rejilla-graficos">
            <div>
              <BarraMeta titulo="OTIF del período" valor={r.pctOtif} meta={meta} rotulo="OTIF"
                detalle={r.conOtif ? `${r.otif} de ${r.conOtif} envíos a tiempo y completos` : 'Aún no hay envíos con resultado.'} />
            </div>
            <div>
              <GraficoColumnas titulo="OTIF por semana (% de envíos)" unidad="%"
                datos={semanas.map((s) => ({ etiqueta: fechaCorta(s.semana), valor: s.pct === null ? 0 : Math.round(s.pct * 100), detalle: `${s.otif} de ${s.medidos} envíos` }))} />
              <details className="tabla-grafico">
                <summary>Ver tabla</summary>
                <table><thead><tr><th>Semana del</th><th>Envíos medidos</th><th>OTIF</th></tr></thead>
                  <tbody>{semanas.map((s) => <tr key={s.semana}><td>{fechaCorta(s.semana)}</td><td>{s.medidos}</td><td>{formatoPct(s.pct)}</td></tr>)}</tbody></table>
              </details>
            </div>
          </section>

          {porResponsable.length > 0 && (
            <section className="tarjeta">
              <h2 style={{ marginBottom: 4 }}>Fallas por responsable · {r2.fallas}</h2>
              <p className="ayuda" style={{ marginTop: 0 }}>Verde = propias (cuentan en los dos OTIF) · gris = ajenas validadas (solo en el bruto) · dorado = esperando a gerencia.</p>
              <ul className="r2b-responsables">
                {porResponsable.map((f) => (
                  <li key={f.clave} className={f.clave === 'sin_causa' ? 'sin-causa' : undefined}>
                    <Link href={`/cumplimiento?${parametrosCumplimiento(filtros, { responsable: f.clave })}`} className="r2b-resp-nombre">{f.nombre}</Link>
                    <span className="r2b-barra" role="img" aria-label={`${f.total} de ${r2.fallas} fallas`}>
                      {f.validadas > 0 && <span className="validada" style={{ width: `${(f.validadas / r2.fallas) * 100}%` }} />}
                      {f.pendientes > 0 && <span className="pendiente" style={{ width: `${(f.pendientes / r2.fallas) * 100}%` }} />}
                      {f.propias > 0 && <span className={f.clave === 'sin_causa' ? 'sin-causa' : 'propia'} style={{ width: `${(f.propias / r2.fallas) * 100}%` }} />}
                    </span>
                    <span className="r2b-resp-detalle">{f.total}{f.detalle ? ` · ${f.detalle}` : ''}</span>
                  </li>
                ))}
              </ul>
              <p className="ayuda" style={{ marginBottom: 0 }}>Solo cliente, aduana, bloqueo y clima pueden salir del controlable, y solo con la validación de gerencia.</p>
            </section>
          )}

          <section className="tarjeta">
            <h2>Por cliente</h2>
            <div className="tabla-desplazable"><table className="tabla-tarjetas">
              <thead><tr><th>Cliente</th><th>Envíos</th><th>OTIF</th><th>A tiempo</th><th>Completo</th><th>Atraso promedio</th><th>TN faltantes</th></tr></thead>
              <tbody>{clientes.map((c) => (
                <tr key={c.cliente_id}>
                  <td><Link href={`/cumplimiento?${parametrosCumplimiento({ ...filtros, cliente: c.cliente_id })}`}>{c.cliente}</Link></td>
                  <td data-etiqueta="Envíos">{c.medidos}</td>
                  <td data-etiqueta="OTIF" className={c.pctOtif !== null && c.pctOtif < meta ? 'docs-faltan' : undefined}>{formatoPct(c.pctOtif)}</td>
                  <td data-etiqueta="A tiempo">{formatoPct(c.pctATiempo)}</td>
                  <td data-etiqueta="Completo">{formatoPct(c.pctCompleto)}</td>
                  <td data-etiqueta="Atraso promedio">{c.diasAtrasoPromedio === null ? '—' : `${c.diasAtrasoPromedio.toFixed(1).replace('.', ',')} días`}</td>
                  <td data-etiqueta="TN faltantes">{formatoTn(c.toneladasFaltantes)}</td>
                </tr>
              ))}</tbody>
            </table></div>
          </section>

          <section className="tarjeta">
            <h2 style={{ marginBottom: 4 }}>Envíos que no cumplieron ({fallas.length})</h2>
            {tieneR2b && <p className="ayuda" style={{ marginTop: 0 }}>Primero los que esperan una acción. El sistema sugiere la causa con lo que ya sabe; {confirmaCausas ? 'usted la confirma o la cambia' : 'logística la confirma o la cambia'}.</p>}
            {fallas.length === 0 ? <p>Todos los envíos medidos llegaron a tiempo y completos.</p>
              : tieneR2b ? <TablaFallas envios={fallas} confirma={confirmaCausas} transportistas={listaTransportistas} />
              : <TablaEnvios envios={fallas} />}
            {envios.length > fallas.length && (
              <details className="agregar" style={{ marginTop: 12 }}>
                <summary>Ver todos los envíos medidos ({envios.length})</summary>
                <TablaEnvios envios={envios} />
              </details>
            )}
          </section>
        </>
      )}

      {esAdmin && (
        <section className="tarjeta no-imprimir">
          <details>
            <summary>Ajustes de cumplimiento (tolerancias)</summary>
            <p className="ayuda">La meta de OTIF se cambia en <Link href="/reportes/indicadores">Indicadores y metas</Link>.</p>
            <FormularioAccion accion={fijarAjustesCumplimiento} boton="Guardar ajustes">
              <input type="hidden" name="meta" value={ajustes.meta_pct} />
              <div className="rejilla">
                <label>Días de tolerancia para «a tiempo»<input name="dias" type="number" min={0} max={10} inputMode="numeric" defaultValue={ajustes.tolerancia_dias} required /></label>
                <label>Tolerancia de toneladas (± %)<input name="pct" inputMode="decimal" defaultValue={ajustes.tolerancia_pct} required /></label>
                <label>Tolerancia de puntualidad (min): llegada a fábrica y ventana del cliente<input name="min" type="number" min={0} max={600} inputMode="numeric" defaultValue={ajustes.tolerancia_min} required /></label>
              </div>
            </FormularioAccion>
          </details>
        </section>
      )}
    </>
  );
}

function TablaEnvios({ envios }: { envios: EnvioCumplimiento[] }) {
  return (
    <div className="tabla-desplazable"><table className="tabla-tarjetas">
      <thead><tr><th>Envío</th><th>Cliente</th><th>Entrega</th><th>Comprometida</th><th>Real</th><th>Resultado</th><th className="numero">TN comprometidas</th><th className="numero">TN reales</th><th>Causa</th><th>Misión</th></tr></thead>
      <tbody>{envios.map((e) => (
        <tr key={e.envio_id}>
          <td><Link href={`/pedidos/${e.pedido_id}`}>{e.pedido_codigo}</Link> · envío {e.numero}</td>
          <td data-etiqueta="Cliente">{e.cliente}</td>
          <td data-etiqueta="Entrega">{e.incoterm} {e.destino ?? ''}{e.punto ? ` → se mide en ${nombrePunto(e.punto).toLowerCase()}` : e.hito === 'carga' ? ' (se mide la carga)' : ''}</td>
          <td data-etiqueta="Comprometida">{formatoFecha(e.comprometida)}{e.por_hora && e.ventana && <span className="ayuda-campo" style={{ display: 'block' }}>ventana {e.ventana} (hora local)</span>}</td>
          <td data-etiqueta="Real">{formatoFecha(e.fecha_real)}{e.embarque ? ` · embarque ${formatoFecha(e.embarque)}` : ''}</td>
          <td data-etiqueta="Resultado">{e.otif ? '✓ A tiempo y completo' : e.otif === null && e.a_tiempo ? 'A tiempo · falta el peso' : <span className="docs-faltan">{motivoFalla(e)}</span>}</td>
          <td data-etiqueta="TN comprometidas" className="numero">{formatoTn(Number(e.toneladas_comprometidas))}</td>
          <td data-etiqueta="TN reales" className="numero">
            {e.toneladas_reales === null ? '—' : formatoTn(Number(e.toneladas_reales))}
            {e.toneladas_reales !== null && e.hito === 'entrega' && e.medicion === 'medido' && e.recibido_confirmado !== undefined && (
              <span className="ayuda-campo" style={{ display: 'block' }}>{e.recibido_confirmado ? 'recibidas' : 'de fábrica · sin confirmar'}</span>
            )}
          </td>
          <td data-etiqueta="Causa">{e.otif ? '—' : e.falla ? nombreCausaFalla(e.falla.causa) : textoCausa(e.causa)}</td>
          <td data-etiqueta="Misión">{e.mision_id ? <Link href={`/misiones/${e.mision_id}`}>{e.mision_codigo}</Link> : '—'}</td>
        </tr>
      ))}</tbody>
    </table></div>
  );
}

async function VistaTransportistas({ filtros }: { filtros: FiltrosCumplimiento }) {
  const supabase = await crearClienteServidor();
  const [{ lista, toleranciaMin, error: errorLista }, viajes, { data: rechazosData, error: errorRechazos }, { data: mermasData, error: errorMermas }, { metas }] = await Promise.all([
    cargarTransportistas(filtros),
    cargarReporte({ desde: filtros.desde, hasta: filtros.hasta }),
    supabase.rpc('rechazos_inspeccion', { p_desde: filtros.desde, p_hasta: filtros.hasta }),
    supabase.rpc('mermas_entrega', { p_desde: filtros.desde, p_hasta: filtros.hasta }),
    cargarMetas(),
  ]);
  const senalMinima = metas.senal_pct / 100;
  // Faltantes en la entrega (null si la base aún no tiene la prueba de entrega).
  const mermas = errorMermas ? null : ((mermasData ?? []) as {
    transportista_id: string; transportista: string; destino: string; entregas: number; con_novedad: number;
    kg_despachados: number | null; kg_recibidos: number | null; merma_kg: number | null;
  }[]);
  const rechazos = new Map(((rechazosData ?? []) as { transportista_id: string; camiones_inspeccionados: number; camiones_rechazados: number; rechazos: number }[])
    .map((r) => [r.transportista_id, r]));
  // Si falla una de las fuentes, se avisa en vez de mostrar viajes o rechazos en 0 (R1, QA-R8).
  const error = errorLista ?? viajes.error ?? (errorRechazos ? detalleError(errorRechazos) : null);
  if (error) return <section className="tarjeta mensaje-error">No se pudo calcular el cumplimiento de transportistas: {error}</section>;
  const fichas = fichasUnicas(lista, fichasTransportistas(viajes.filas, senalMinima));

  return (
    <section className="tarjeta">
      <h2 style={{ marginTop: 0 }}>Transportistas</h2>
      <p className="ayuda">
        De peor a mejor presentación. Confirmación = camiones confirmados sobre los pedidos que respondieron. Presentación = camiones
        que llegaron a fábrica sobre los cargados con placa. Puntual = llegó hasta {toleranciaMin} min después de la hora de presentación.
        Viajes, señal GPS e incidencias: misiones entregadas en el período; «señal baja» = viajes con menos del {metas.senal_pct} % del recorrido con señal. Rechazos: camiones que almacén rechazó en la inspección
        (piso sucio, olores, lona rota…) sobre los inspeccionados en el período.
      </p>
      {fichas.length === 0 ? <p>No se pidieron camiones ni se entregaron viajes en este período.</p> : (
        <>
          <div className="tabla-desplazable"><table className="tabla-tarjetas">
            <thead><tr>
              <th>Transportista</th><th>Camiones pedidos</th><th>Confirmación</th><th>Sin respuesta</th><th>Presentación</th>
              <th>Puntualidad</th><th>Ausencias</th><th>Viajes</th><th>Duración (mediana)</th><th>Señal GPS</th><th>Con incidencias</th>
              <th>Etapas marcadas por el chofer</th><th>Rechazos en inspección</th>
            </tr></thead>
            <tbody>{fichas.map((t) => {
              const v = t.viaje;
              const etapas = v ? v.etapasChofer + v.etapasSistema + v.etapasDespacho : 0;
              return (
                <tr key={t.transportista_id}>
                  <td>{t.transportista}</td>
                  <td data-etiqueta="Camiones pedidos">{t.pedidos}</td>
                  <td data-etiqueta="Confirmación">{formatoPct(t.pctConfirmacion)} <span className="ayuda-campo" style={{ display: 'inline' }}>({de(t.confirmados, t.respondidos)})</span></td>
                  <td data-etiqueta="Sin respuesta">{t.sin_respuesta}</td>
                  <td data-etiqueta="Presentación" className={t.pctPresentacion !== null && t.pctPresentacion < 1 ? 'docs-faltan' : undefined}>
                    {formatoPct(t.pctPresentacion)} <span className="ayuda-campo" style={{ display: 'inline' }}>({de(t.llegaron, t.asignados)})</span>
                  </td>
                  <td data-etiqueta="Puntualidad">{formatoPct(t.pctPuntualidad)} <span className="ayuda-campo" style={{ display: 'inline' }}>({de(t.puntuales, t.con_hora)})</span></td>
                  <td data-etiqueta="Ausencias" className={t.ausencias > 0 ? 'docs-faltan' : undefined}>{t.ausencias}</td>
                  <td data-etiqueta="Viajes">{v?.viajes ?? 0}</td>
                  <td data-etiqueta="Duración (mediana)">{formatoHoras(v?.duracionMediana)}</td>
                  <td data-etiqueta="Señal GPS" className={v?.pctSenal != null && v.pctSenal < senalMinima ? 'docs-faltan' : undefined}>
                    {formatoPct(v?.pctSenal)}
                    {v && v.viajesSenalBaja > 0 && <span className="ayuda-campo" style={{ display: 'inline' }}> ({v.viajesSenalBaja} con señal baja)</span>}
                  </td>
                  <td data-etiqueta="Con incidencias" className={v && v.conIncidencias > 0 ? 'docs-faltan' : undefined}>
                    {v ? <>{v.conIncidencias} <span className="ayuda-campo" style={{ display: 'inline' }}>de {v.viajes}</span></> : '—'}
                  </td>
                  <td data-etiqueta="Etapas marcadas por el chofer">
                    {etapas > 0 ? <>{formatoPct(v!.etapasChofer / etapas)} <span className="ayuda-campo" style={{ display: 'inline' }}>({v!.etapasChofer} de {etapas})</span></> : '—'}
                  </td>
                  {(() => {
                    const r = rechazos.get(t.transportista_id);
                    return (
                      <td data-etiqueta="Rechazos en inspección" className={r && r.camiones_rechazados > 0 ? 'docs-faltan' : undefined}>
                        {r ? <>{r.camiones_rechazados} <span className="ayuda-campo" style={{ display: 'inline' }}>(de {r.camiones_inspeccionados} inspeccionados)</span></> : '—'}
                      </td>
                    );
                  })()}
                </tr>
              );
            })}</tbody>
          </table></div>

          {mermas && (
            <>
              <h3 style={{ marginTop: 24 }}>Faltantes en la entrega</h3>
              <p className="ayuda">
                Según las pruebas de entrega registradas en el período (chofer o logística): lo recibido por el cliente contra lo despachado.
              </p>
              {mermas.length === 0 ? <p>No hay pruebas de entrega en este período.</p> : (
                <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-mermas">
                  <thead><tr><th>Transportista</th><th>Destino</th><th>Entregas</th><th>Con novedad</th><th className="numero">Kg despachados</th><th className="numero">Kg recibidos</th><th className="numero">Faltante</th></tr></thead>
                  <tbody>{mermas.map((m) => {
                    const pct = m.kg_despachados ? (Number(m.merma_kg ?? 0) / Number(m.kg_despachados)) * 100 : null;
                    return (
                      <tr key={`${m.transportista_id}-${m.destino}`}>
                        <td>{m.transportista}</td>
                        <td data-etiqueta="Destino">{m.destino}</td>
                        <td data-etiqueta="Entregas">{m.entregas}</td>
                        <td data-etiqueta="Con novedad" className={m.con_novedad > 0 ? 'docs-faltan' : undefined}>{m.con_novedad}</td>
                        <td data-etiqueta="Kg despachados" className="numero">{m.kg_despachados == null ? '—' : Number(m.kg_despachados).toLocaleString('es-BO')}</td>
                        <td data-etiqueta="Kg recibidos" className="numero">{m.kg_recibidos == null ? '—' : Number(m.kg_recibidos).toLocaleString('es-BO')}</td>
                        <td data-etiqueta="Faltante" className={`numero${Number(m.merma_kg ?? 0) > 0 ? ' merma' : ''}`}>
                          {m.merma_kg == null ? '—' : `${Number(m.merma_kg).toLocaleString('es-BO')} kg`}
                          {pct != null && Number(m.merma_kg) > 0 && ` (${pct.toFixed(2).replace('.', ',')} %)`}
                        </td>
                      </tr>
                    );
                  })}</tbody>
                </table></div>
              )}
            </>
          )}

          {fichas.some((t) => t.detalle_ausencias.length > 0) && (
            <>
              <h3 style={{ marginTop: 24 }}>Camiones que no se presentaron</h3>
              <div className="tabla-desplazable"><table className="tabla-tarjetas">
                <thead><tr><th>Transportista</th><th>Carga</th><th>Envío</th><th>Placa</th><th>Chofer</th><th>Causa</th></tr></thead>
                <tbody>{fichas.flatMap((t) => t.detalle_ausencias.map((a, i) => (
                  <tr key={`${t.transportista_id}-${i}`}>
                    <td>{t.transportista}</td>
                    <td data-etiqueta="Carga">{formatoFecha(a.carga)}</td>
                    <td data-etiqueta="Envío">{a.pedido_codigo} · envío {a.numero}</td>
                    <td data-etiqueta="Placa">{a.placa}</td>
                    <td data-etiqueta="Chofer">{a.chofer}</td>
                    <td data-etiqueta="Causa">{a.causa}</td>
                  </tr>
                )))}</tbody>
              </table></div>
            </>
          )}
        </>
      )}
    </section>
  );
}

/** R2b: fallas con su causa (sugerida o confirmada), responsable y estado; logística confirma aquí. */
function TablaFallas({ envios, confirma, transportistas }: {
  envios: EnvioCumplimiento[]; confirma: boolean; transportistas: { id: string; razon_social: string }[];
}) {
  return (
    <div className="tabla-desplazable"><table className="tabla-tarjetas r2b-fallas">
      <thead><tr><th>Envío · pedido</th><th>Cliente · dónde se mide</th><th>Qué falló</th><th>Causa</th><th>Responsable</th><th>Estado</th></tr></thead>
      <tbody>{envios.map((e) => {
        const estado = estadoFalla(e);
        const sugerencia = textoSugerencia(e);
        return (
          <tr key={e.envio_id} className={estado === 'sin_causa' ? 'r2b-sin-causa' : estado === 'pendiente' ? 'r2b-pendiente' : undefined}>
            <td><Link href={`/pedidos/${e.pedido_id}`}>{e.pedido_codigo}</Link> · envío {e.numero}
              {e.mision_id && <span className="ayuda-campo" style={{ display: 'block' }}><Link href={`/misiones/${e.mision_id}`}>{e.mision_codigo}</Link></span>}</td>
            <td data-etiqueta="Cliente · dónde se mide">{e.cliente}
              <span className="ayuda-campo" style={{ display: 'block' }}>{e.destino ?? '—'} · {e.incoterm} → {nombrePunto(e.punto)}{e.punto_confirmado ? '' : ' (sin confirmar)'}</span></td>
            <td data-etiqueta="Qué falló"><span className="docs-faltan">{motivoFalla(e)}</span>
              <span className="ayuda-campo" style={{ display: 'block' }}>comprometido {formatoFecha(e.comprometida)}{e.fecha_real ? ` · real ${formatoFecha(e.fecha_real)}` : ''}</span></td>
            <td data-etiqueta="Causa">
              {e.falla ? (
                <>
                  <span>{nombreCausaFalla(e.falla.causa)}{e.falla.transportista ? ` · ${e.falla.transportista}` : ''}</span>
                  <span className="ayuda-campo" style={{ display: 'block' }}>
                    Confirmada{e.falla.confirmado_por ? ` por ${e.falla.confirmado_por}` : ''}{e.falla.nota ? ` · «${e.falla.nota}»` : ''}
                    {e.falla.validado_en ? ` · ${e.falla.exclusion === 'validada' ? 'validada' : 'rechazada'} por ${e.falla.validado_por ?? 'gerencia'}` : ''}
                  </span>
                </>
              ) : sugerencia ? (
                <span className="r2b-sugerida"><strong>Sugerida:</strong> {sugerencia}</span>
              ) : <span className="ayuda-campo">Sin sugerencia: elija la causa.</span>}
              {confirma && <FormularioCausa envio={e} transportistas={transportistas} />}
            </td>
            <td data-etiqueta="Responsable">{e.falla ? `${NOMBRE_RESPONSABLE[e.falla.responsable]}${e.falla.ajena ? ' (ajena)' : ''}` : '—'}</td>
            <td data-etiqueta="Estado">{estado && <span className={`r2b-estado ${estado}`}>{TEXTO_ESTADO[estado]}</span>}</td>
          </tr>
        );
      })}</tbody>
    </table></div>
  );
}

function FormularioCausa({ envio: e, transportistas }: { envio: EnvioCumplimiento; transportistas: { id: string; razon_social: string }[] }) {
  const elegida = e.falla?.causa ?? e.sugerida ?? '';
  const transportista = e.falla?.transportista_id ?? e.sugerida_transportista_id ?? '';
  return (
    <details className="r2b-confirmar no-imprimir">
      <summary className="boton secundario">{e.falla ? 'Cambiar causa' : e.sugerida ? 'Confirmar o cambiar' : 'Elegir causa'}</summary>
      <FormularioAccion accion={confirmarCausa} boton="Guardar causa" cancelar>
        <input type="hidden" name="envio" value={e.envio_id} />
        <input type="hidden" name="sugerida" value={e.sugerida ?? ''} />
        <fieldset className="r2b-causas">
          <legend>Causa (cada una tiene su responsable)</legend>
          <p className="r2b-grupo">Propias · cuentan en los dos OTIF</p>
          {CAUSAS_FALLA.filter((c) => !c.ajena).map((c) => (
            <label key={c.id} className="r2b-opcion"><input type="radio" name="causa" value={c.id} defaultChecked={c.id === elegida} required />
              {c.nombre}{c.id === e.sugerida && <span className="r2b-marca">Sugerida</span>}</label>
          ))}
          <p className="r2b-grupo">Ajenas · salen del controlable solo si gerencia lo valida</p>
          {CAUSAS_FALLA.filter((c) => c.ajena).map((c) => (
            <label key={c.id} className="r2b-opcion"><input type="radio" name="causa" value={c.id} defaultChecked={c.id === elegida} />
              {c.nombre}{c.id === e.sugerida && <span className="r2b-marca">Sugerida</span>}</label>
          ))}
        </fieldset>
        <label>Transportista responsable (solo para causas del transportista)
          <select name="transportista" defaultValue={transportista}>
            <option value="">—</option>
            {transportistas.map((t) => <option key={t.id} value={t.id}>{t.razon_social}</option>)}
          </select>
        </label>
        <label>Nota {e.sugerida ? '(obligatoria si cambia la sugerida)' : '(opcional)'}
          <textarea name="nota" rows={3} maxLength={1000} placeholder="Qué pasó, con quién se habló…" defaultValue={e.falla?.nota ?? ''} />
        </label>
      </FormularioAccion>
    </details>
  );
}

/** R2b: gerencia valida o rechaza las fallas ajenas que piden salir del OTIF controlable. */
async function VistaExclusiones({ filtros }: { filtros: FiltrosCumplimiento }) {
  const { datos, error } = await cargarCumplimiento(filtros);
  if (error || !datos) return <section className="tarjeta mensaje-error">No se pudo calcular el cumplimiento: {error}</section>;
  const ajenas = filtrarR2b(datos.envios, filtros).filter((e) => e.otif === false && e.falla?.ajena);
  const pendientes = ajenas.filter((e) => e.falla!.exclusion === 'pendiente');
  const resueltas = ajenas.filter((e) => e.falla!.exclusion !== 'pendiente');
  return (
    <>
      <section className="tarjeta">
        <h2 style={{ marginBottom: 4 }}>{pendientes.length === 0 ? 'No hay exclusiones por validar' : `${pendientes.length} ${pendientes.length === 1 ? 'falla pide' : 'fallas piden'} salir del OTIF controlable`}</h2>
        <p className="ayuda" style={{ marginTop: 0 }}>Si valida, la falla sigue en el OTIF bruto y sale del controlable. Si la rechaza, pasa a propia (con su nota) y logística lo ve.</p>
        <div className="r2b-exclusiones">
          {pendientes.map((e) => (
            <article key={e.envio_id} className="r2b-exclusion">
              <header>
                <div><strong>{e.pedido_codigo} · envío {e.numero} · {e.cliente}</strong>
                  <span className="ayuda-campo" style={{ display: 'block' }}>{motivoFalla(e)} · se mide en {nombrePunto(e.punto).toLowerCase()} ({e.incoterm} {e.destino ?? ''})</span></div>
                <span className="r2b-estado pendiente">{NOMBRE_RESPONSABLE[e.falla!.responsable]}</span>
              </header>
              <p>{e.falla!.nota ? `«${e.falla!.nota}»` : 'Sin nota.'} · {e.falla!.confirmado_por ?? 'logística'}, {formatoFecha(e.falla!.confirmado_en.slice(0, 10))}</p>
              {e.mision_id && <p className="ayuda-campo">Respaldo: revise la misión <Link href={`/misiones/${e.mision_id}`}>{e.mision_codigo}</Link> (recorrido, bloqueos y novedades).</p>}
              <div className="r2b-decision">
                <FormularioAccion accion={validarExclusion} boton="Validar exclusión">
                  <input type="hidden" name="envio" value={e.envio_id} />
                  <input type="hidden" name="decision" value="validar" />
                </FormularioAccion>
                <details>
                  <summary className="boton secundario">Rechazar (es propia)</summary>
                  <FormularioAccion accion={validarExclusion} boton="Rechazar" cancelar>
                    <input type="hidden" name="envio" value={e.envio_id} />
                    <input type="hidden" name="decision" value="rechazar" />
                    <label>Por qué la falla es propia<textarea name="nota" rows={2} maxLength={1000} required /></label>
                  </FormularioAccion>
                </details>
              </div>
            </article>
          ))}
        </div>
        <p className="ayuda" style={{ marginBottom: 0 }}>Cada validación guarda quién, cuándo y la nota. Una exclusión resuelta se puede reabrir con motivo.</p>
      </section>
      {resueltas.length > 0 && (
        <section className="tarjeta">
          <h2>Ya resueltas ({resueltas.length})</h2>
          <div className="tabla-desplazable"><table className="tabla-tarjetas">
            <thead><tr><th>Envío</th><th>Cliente</th><th>Causa</th><th>Decisión</th><th></th></tr></thead>
            <tbody>{resueltas.map((e) => (
              <tr key={e.envio_id}>
                <td><Link href={`/pedidos/${e.pedido_id}`}>{e.pedido_codigo}</Link> · envío {e.numero}</td>
                <td data-etiqueta="Cliente">{e.cliente}</td>
                <td data-etiqueta="Causa">{nombreCausaFalla(e.falla!.causa)}</td>
                <td data-etiqueta="Decisión">{e.falla!.exclusion === 'validada' ? 'Validada' : 'Rechazada'}{e.falla!.validado_por ? ` por ${e.falla!.validado_por}` : ''}{e.falla!.nota_validacion ? ` · «${e.falla!.nota_validacion}»` : ''}</td>
                <td>
                  <details className="no-imprimir">
                    <summary className="boton secundario">Reabrir</summary>
                    <FormularioAccion accion={reabrirExclusion} boton="Reabrir" cancelar>
                      <input type="hidden" name="envio" value={e.envio_id} />
                      <label>Motivo<textarea name="motivo" rows={2} maxLength={1000} required /></label>
                    </FormularioAccion>
                  </details>
                </td>
              </tr>
            ))}</tbody>
          </table></div>
        </section>
      )}
    </>
  );
}
