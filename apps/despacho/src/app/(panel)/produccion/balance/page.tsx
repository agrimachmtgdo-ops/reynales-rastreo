import AvisoLectura from '@/componentes/AvisoLectura';
import AvisoSaldoProvisional from '@/componentes/AvisoSaldoProvisional';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { ESTADO_TURNO, fechaLarga, kgTexto } from '@/lib/turnos';
import { SEMAFORO, cifrasRendimiento, diferenciaReferencia, pct, type Balance, type Semaforo } from '@/lib/balance';
import { textoSemana, type DiaSemana } from '@/lib/balanceOficial';
import { claseOee, pctOee, type Oee } from '@/lib/oee';
import { kgConSigno, type ConteoSemana } from '@/lib/conteoSilos';

export const dynamic = 'force-dynamic';

interface TurnoDia {
  id: string; nombre: string; hora_inicio: string; hora_fin: string; estado: keyof typeof ESTADO_TURNO;
  registro: string | null; aprobo: string | null; entradas_kg: number | null; descarte_kg: number | null; recuperado_kg: number | null;
  envasado_kg: number | null; semaforo: Semaforo; diferencia_pct: number | null; oee?: number | null;
}
interface OficialDia { periodo: 'dia'; linea: string; fecha: string; balance: Balance | null; turnos: TurnoDia[]; oee?: Oee | null }
interface OficialSemana { periodo: 'semana'; linea: string; desde: string; hasta: string; dias: DiaSemana[]; excluidos: string[]; balance: Balance | null; oee?: Oee | null }

const clasePildora = (s: Semaforo) => (SEMAFORO[s].clase === 'amarillo' ? 'oro' : SEMAFORO[s].clase);
const textoSemaforo = (s: Semaforo, d: number | null | undefined) =>
  s === 'sin_datos' ? 'Sin datos' : s === 'incompleto' ? 'Incompleto' : s === 'error_datos' ? 'Error de datos' : s === 'estimado' ? 'Estimado' : pct(d);
const hora = (h: string) => h.slice(0, 5);
const diaCorto = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { weekday: 'short', day: 'numeric', timeZone: 'UTC' });
const fechaCorta = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'UTC' });

/**
 * Producción → Balance oficial (diseño Subframe «Balance T1 - día y semana oficial»): el balance que cuenta es el del día
 * y el de la semana (lunes a domingo); un día que no se puede calcular queda fuera de la semana y se nombra.
 * Lo ven administración, producción y gerencia; comercial y logística no.
 */
export default async function PaginaBalanceOficial({ searchParams }: { searchParams: Promise<{ linea?: string; fecha?: string; vista?: string }> }) {
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const fecha = /^\d{4}-\d{2}-\d{2}$/.test(sp.fecha ?? '') && sp.fecha! <= hoy ? sp.fecha! : hoy;
  const vista = sp.vista === 'semana' ? 'semana' : 'dia';
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: lin }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('lineas_planta').select('id, nombre, registro_produccion').eq('activo', true).order('orden'),
  ]);
  if (!permisos.veBalance) redirect('/produccion');
  const lineas = (lin ?? []) as { id: string; nombre: string; registro_produccion?: string | null }[];
  const linea = lineas.find((l) => l.id === sp.linea) ?? lineas[0];
  const url = (cambios: Record<string, string>) => `/produccion/balance?${new URLSearchParams({ linea: linea?.id ?? '', fecha, vista, ...cambios })}`;

  const [{ data, error }, { data: conteoData }] = await Promise.all([
    linea ? supabase.rpc('balance_oficial', { p_linea: linea.id, p_fecha: fecha, p_periodo: vista }) : Promise.resolve({ data: null, error: null }),
    // T3a: el ajuste del conteo de silos de la semana va como línea propia (si la migración no está, no se muestra).
    vista === 'semana' ? supabase.rpc('conteo_silos', { p_fecha: fecha }) : Promise.resolve({ data: null }),
  ]);
  const conteo = conteoData as ConteoSemana | null;
  const o = data as OficialDia | OficialSemana | null;
  const b = o?.balance ?? null;

  const cabecera = (
    <div className="rp-cabecera rp-cabecera-fila pd-cabecera">
      <div>
        <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href={`/produccion/turnos?fecha=${fecha}`}>Turnos</Link> › <span>Balance</span></p>
        <h1>Balance de la línea · {linea?.nombre ?? '—'} <span className="rp-pildora verde bo-oficial">Oficial</span></h1>
        <p className="rp-bajada">{vista === 'dia' ? fechaLarga(fecha).replace(/^./, (c) => c.toUpperCase())
          : o?.periodo === 'semana' ? `Semana del ${fechaCorta(o.desde)} al ${fechaCorta(o.hasta)}` : ''}</p>
      </div>
      <form className="rp-acciones" action="/produccion/balance">
        <input type="hidden" name="vista" value={vista} />
        {lineas.length > 1 && (
          <label><span className="solo-lector">Línea</span>
            <select name="linea" defaultValue={linea?.id}>{lineas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</select>
          </label>
        )}
        {lineas.length === 1 && <input type="hidden" name="linea" value={linea!.id} />}
        <label><span className="solo-lector">Fecha</span><input type="date" name="fecha" defaultValue={fecha} max={hoy} /></label>
        <button className="boton secundario boton-chico">Ver</button>
        {/* Turnos · E4: en una línea estimada por horas, el balance oficial es el corte quincenal. */}
        {linea?.registro_produccion === 'estimado' && <Link className="boton boton-chico" href={`/produccion/balance/corte?linea=${linea.id}`}>Corte quincenal</Link>}
        {linea?.registro_produccion === 'estimado' && <Link className="boton secundario boton-chico" href={`/produccion/balance/factores?linea=${linea.id}`}>Historial de factores</Link>}
      </form>
    </div>
  );

  const pestañas = (
    <nav className="bo-vistas" aria-label="Período">
      <Link href={url({ vista: 'dia' })} className={vista === 'dia' ? 'activo' : undefined} aria-current={vista === 'dia' ? 'page' : undefined}>Día</Link>
      <Link href={url({ vista: 'semana' })} className={vista === 'semana' ? 'activo' : undefined} aria-current={vista === 'semana' ? 'page' : undefined}>Semana</Link>
    </nav>
  );

  if (!linea) return <><AvisoLectura /><AvisoSaldoProvisional /><section className="rp-pagina">{cabecera}<p className="vacio-catalogo">No hay líneas activas. Créelas en Catálogos → Planta.</p></section></>;
  if (error) {
    return <><AvisoLectura /><AvisoSaldoProvisional /><section className="rp-pagina">{cabecera}{pestañas}<div className="mensaje-error">
      {error.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</div></section></>;
  }

  const rend = b ? cifrasRendimiento(b) : null;
  const juzga = b && ['verde', 'amarillo', 'rojo'].includes(b.semaforo);
  const resumen = b && (
    <div className={`bl-resumen bl-${SEMAFORO[b.semaforo].clase}`}>
      <span className="bl-icono" aria-hidden="true">{b.semaforo === 'verde' ? '✓' : b.semaforo === 'sin_datos' || b.semaforo === 'estimado' ? '–' : b.semaforo === 'incompleto' ? '?' : '!'}</span>
      <div className="bl-resumen-texto">
        <p className="bl-titulo"><strong>Diferencia {vista === 'dia' ? 'del día' : 'de la semana'}: {b.diferencia_kg == null ? '—' : kgTexto(Number(b.diferencia_kg))} · {pct(diferenciaReferencia(b))}</strong></p>
        <p>{juzga ? `${SEMAFORO[b.semaforo].texto} de ± ${Number(b.tolerancia_pct).toLocaleString('es-BO')} %.` : SEMAFORO[b.semaforo].texto + '.'}
          {b.abiertos > 0 && ` ${b.abiertos === 1 ? 'Un turno sigue abierto' : `${b.abiertos} turnos siguen abiertos`}: puede cambiar.`}
          {Number(b.envasado_nominal_kg ?? 0) > 0 && ` ${kgTexto(Number(b.envasado_nominal_kg))} envasados con peso nominal (falta balanza o muestra).`}</p>
      </div>
    </div>
  );
  const cifras = rend && (
    <div className="bl-rendimientos">
      {rend.map((c) => <div key={c.clave} className="tarjeta"><small>{c.titulo}</small><strong>{c.valor}</strong><span>{c.detalle}</span></div>)}
    </div>
  );

  if (o?.periodo === 'semana') {
    const excl = o.excluidos ?? [];
    return (
      <>
      <AvisoLectura /><AvisoSaldoProvisional />
      <section className="rp-pagina">
        {cabecera}{pestañas}
        {resumen ?? <p className="vacio-catalogo">Ningún día de esta semana se puede calcular todavía.</p>}
        {cifras}
        <div className="tarjeta bo-semana">
          <div className="bl-tabla-cabeza"><h2>Semana del {fechaCorta(o.desde)} al {fechaCorta(o.hasta)}</h2>
            <small>{textoSemana(o.dias, excl, b ? diferenciaReferencia(b) : null, b?.tolerancia_pct ?? null)}</small></div>
          <div className="bo-dias">
            {o.dias.map((d) => {
              const calcula = ['verde', 'amarillo', 'rojo'].includes(d.semaforo ?? '');
              return (
                <Link key={d.fecha} href={url({ vista: 'dia', fecha: d.fecha })}
                  className={`bo-dia${!d.turnos ? ' vacio' : !calcula ? ' excluido' : ` bl-${SEMAFORO[d.semaforo as Semaforo].clase}`}`}>
                  <small>{diaCorto(d.fecha)}</small>
                  {!d.turnos ? <span>sin turnos</span>
                    : calcula ? <strong>{pct(d.diferencia_pct)}</strong>
                    : <span title={d.aviso ?? undefined}>No se puede calcular</span>}
                  {d.por_aprobar ? <em>{d.por_aprobar} por aprobar</em> : null}
                </Link>
              );
            })}
          </div>
          {conteo && conteo.total > 0 && (
            <div className="cs-linea-balance">
              <span><strong>Ajuste de inventario</strong> · conteo de silos ({conteo.contados} de {conteo.total} contados{conteo.por_aprobar ? `, ${conteo.por_aprobar} por aprobar` : ''}{Number(conteo.cierres ?? 0) > 0 ? `; ${conteo.cierres === 1 ? '1 cierre de lote' : `${conteo.cierres} cierres de lote`}: ${kgConSigno(conteo.cierre_kg)}` : ''})</span>
              <strong className={Number(conteo.ajuste_kg) < 0 ? 'rojo' : undefined}>{kgConSigno(conteo.ajuste_kg)}</strong>
              <Link href="/produccion/silos">Ver conteo</Link>
            </div>
          )}
          {excl.length > 0 && <p className="ayuda">Fuera de la cifra de la semana: {excl.map((f) => fechaLarga(f)).join(', ')}. Corrija sus datos (humedad, consumo o duplicados) para que entren.</p>}
        </div>
        <div className="tarjeta bl-tabla-tarjeta">
          <div className="bl-tabla-cabeza"><h2>OEE y energía</h2><small>OEE = disponibilidad × desempeño × calidad. Sin capacidad de la línea no hay desempeño ni OEE.</small></div>
          <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas oee-tabla">
            <thead><tr><th>Día</th><th className="num">Disp.</th><th className="num">Desemp.</th><th className="num">Calidad</th><th className="num">OEE</th><th className="num">kWh/t</th></tr></thead>
            <tbody>
              {o.dias.filter((d) => d.turnos > 0).map((d) => (
                <tr key={d.fecha}>
                  <td><Link href={url({ vista: 'dia', fecha: d.fecha })}>{diaCorto(d.fecha)}</Link></td>
                  <td data-etiqueta="Disp." className="num">{pctOee(d.oee?.disponibilidad_pct)}</td>
                  <td data-etiqueta="Desemp." className="num">{pctOee(d.oee?.desempeno_pct)}</td>
                  <td data-etiqueta="Calidad" className="num">{pctOee(d.oee?.calidad_pct)}</td>
                  <td data-etiqueta="OEE" className={`num oee-valor ${claseOee(d.oee?.oee)}`}><strong>{pctOee(d.oee?.oee)}</strong></td>
                  <td data-etiqueta="kWh/t" className="num">{d.kwh_t == null ? '—' : Number(d.kwh_t).toLocaleString('es-BO', { maximumFractionDigits: 1 })}</td>
                </tr>
              ))}
              {o.oee && (
                <tr className="bl-total">
                  <td><strong>Semana</strong></td>
                  <td data-etiqueta="Disp." className="num">{pctOee(o.oee.disponibilidad_pct)}</td>
                  <td data-etiqueta="Desemp." className="num">{pctOee(o.oee.desempeno_pct)}</td>
                  <td data-etiqueta="Calidad" className="num">{pctOee(o.oee.calidad_pct)}</td>
                  <td data-etiqueta="OEE" className={`num oee-valor ${claseOee(o.oee.oee)}`}><strong>{pctOee(o.oee.oee)}</strong></td>
                  <td data-etiqueta="kWh/t" className="num">{b?.kwh_t == null ? '—' : Number(b.kwh_t).toLocaleString('es-BO', { maximumFractionDigits: 1 })}</td>
                </tr>
              )}
            </tbody>
          </table></div>
        </div>
        <p className="ayuda">La semana va de lunes a domingo, con tolerancia de ± {Number(b?.tolerancias?.semana ?? 1).toLocaleString('es-BO')} %. Comercial y logística no ven esta página.</p>
      </section>
      </>
    );
  }

  const dia = o as OficialDia | null;
  const turnos = dia?.turnos ?? [];
  const p = b?.proceso;
  const ini = Number(p?.inicio_kg ?? 0), fin = Number(p?.fin_kg ?? 0);
  const md = b?.merma_destino;
  return (
    <>
    <AvisoLectura /><AvisoSaldoProvisional />
    <section className="rp-pagina">
      {cabecera}{pestañas}
      {resumen ?? <p className="vacio-catalogo">No hay turnos de {linea.nombre} este día.</p>}
      {cifras}
      {b && (
        <div className="tarjeta bl-tabla-tarjeta">
          <div className="bl-tabla-cabeza"><h2>Turnos del día</h2><small>El balance de cada turno es informativo; el que cuenta es el total del día.</small></div>
          <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas bl-tabla bo-tabla">
            <thead><tr><th>Turno</th><th className="num">Entradas kg</th><th className="num">Descarte</th><th className="num">HIS-EXT</th><th className="num">Envasado</th><th className="num">Diferencia</th><th className="num">OEE</th><th>Estado</th></tr></thead>
            <tbody>
              {ini > 0 && (
                <tr className="bl-informativa"><td><strong>En proceso al inicio del día</strong><small>{p?.inicio_registrado ? 'Anotado al abrir' : 'Lo que dejó el día anterior'} · estimado</small></td>
                  <td data-etiqueta="Entradas kg" className="num">+ {Math.round(ini).toLocaleString('es-BO')}</td><td /><td /><td /><td /><td /><td data-etiqueta="Estado"><span className="oro">Estimado</span></td></tr>
              )}
              {turnos.map((t) => (
                <tr key={t.id}>
                  <td><Link href={`/produccion/turnos/${t.id}`}><strong>{t.nombre}</strong></Link><small>{hora(t.hora_inicio)} a {hora(t.hora_fin)}{t.registro ? ` · registró ${t.registro}` : ''}</small></td>
                  <td data-etiqueta="Entradas kg" className="num">{Math.round(Number(t.entradas_kg ?? 0)).toLocaleString('es-BO')}</td>
                  <td data-etiqueta="Descarte" className="num">{Math.round(Number(t.descarte_kg ?? 0)).toLocaleString('es-BO')}</td>
                  <td data-etiqueta="HIS-EXT" className="num">{Math.round(Number(t.recuperado_kg ?? 0)).toLocaleString('es-BO')}</td>
                  <td data-etiqueta="Envasado" className="num">{Math.round(Number(t.envasado_kg ?? 0)).toLocaleString('es-BO')}</td>
                  <td data-etiqueta="Diferencia" className="num"><span className={`rp-pildora ${clasePildora(t.semaforo)}`}>{textoSemaforo(t.semaforo, t.diferencia_pct)}</span></td>
                  <td data-etiqueta="OEE" className={`num oee-valor ${claseOee(t.oee)}`}>{pctOee(t.oee)}</td>
                  <td data-etiqueta="Estado"><span className={`rp-pildora ${ESTADO_TURNO[t.estado].clase}`}>{ESTADO_TURNO[t.estado].texto}{t.aprobo ? ` · ${t.aprobo}` : ''}</span></td>
                </tr>
              ))}
              {fin > 0 && (
                <tr className="bl-informativa"><td><strong>En proceso al final del día</strong><small>{p?.fin_registrado ? 'Anotado al cerrar' : ''} · estimado</small></td>
                  <td data-etiqueta="Entradas kg" className="num">− {Math.round(fin).toLocaleString('es-BO')}</td><td /><td /><td /><td /><td /><td data-etiqueta="Estado"><span className="oro">Estimado</span></td></tr>
              )}
              <tr className="bl-total">
                <td><strong>Total del día</strong>{p?.disponible_kg != null && <small>Disponible {kgTexto(Number(p.disponible_kg))}</small>}</td>
                <td data-etiqueta="Entradas kg" className="num">{Math.round(Number(b.entradas.total_kg) + ini - fin).toLocaleString('es-BO')}</td>
                <td data-etiqueta="Descarte" className="num">{Math.round(Number(md?.descarte_kg ?? 0)).toLocaleString('es-BO')}</td>
                <td data-etiqueta="HIS-EXT" className="num">{Math.round(Number(md?.recuperado_kg ?? 0)).toLocaleString('es-BO')}</td>
                <td data-etiqueta="Envasado" className="num">{Math.round(Number(b.envasado_kg)).toLocaleString('es-BO')}</td>
                <td data-etiqueta="Diferencia" className="num"><span className={`rp-pildora ${clasePildora(b.semaforo)}`}>{textoSemaforo(b.semaforo, diferenciaReferencia(b))}</span></td>
                <td data-etiqueta="OEE" className={`num oee-valor ${claseOee(dia?.oee?.oee)}`}><strong>{pctOee(dia?.oee?.oee)}</strong></td>
                <td data-etiqueta="Estado">{SEMAFORO[b.semaforo].texto}</td>
              </tr>
            </tbody>
          </table></div>
        </div>
      )}
      <p className="rp-dias">
        <Link href={url({ fecha: new Date(Date.parse(`${fecha}T00:00:00Z`) - 86_400_000).toISOString().slice(0, 10) })}>‹ Día anterior</Link>
        {fecha !== hoy && <Link href={url({ fecha: hoy })}>Hoy</Link>}
        <Link href={`/produccion/parte?fecha=${fecha}`}>Parte diario</Link>
      </p>
      <p className="ayuda">Envasado con peso real: big bags con peso de balanza y sacos corregidos con la muestra de 5 sacos del turno. Comercial y logística no ven esta página.</p>
    </section>
    </>
  );
}
