import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { randomUUID } from 'node:crypto';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaLarga, horaConDia } from '@/lib/turnos';
import { SELECT_CIERRE, avisoRendimiento, cierraPorDia, cierreAtrasado, grupoMerma, pct, type CierreDia, type LineaCierre } from '@/lib/cierreDia';
import { aprobarCierreDia, anularCierreDia, registrarCierreDia } from '@/app/planta/acciones';
import ResumenVivo from './ResumenVivo';
import RepartoVivo from './RepartoVivo';
import FichaDia from './FichaDia';
import { CLASES_SALIDA, claseSalida, type FichaCierre, type Jornada } from '@/lib/balanceMasa';
import { cantidadTexto, unidadDe, type TurnoBorradorDia } from '@/lib/borradorMermas';
import { conLateralVerde } from '@/lib/menuLateral';
import { balanceCaptura, conceptosCierre, filasCierre, filasRegistradas, turnosPorVerificar, type FilaCaptura, type FilaCierre, type Horario, type PesajesDia } from '@/lib/cierreCaptura';
import FormularioCierre from './FormularioCierre';
import TablaCierre from './TablaCierre';
import TurnosDia from './TurnosDia';

export const dynamic = 'force-dynamic';

const esId = (v: unknown): v is string => typeof v === 'string' && /^[0-9a-f-]{36}$/i.test(v);
const esFecha = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v);
const kg = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const ayer = (hoy: string) => new Date(Date.parse(`${hoy}T12:00:00Z`) - 86_400_000).toISOString().slice(0, 10);

interface TurnoDia { id: string; estado: string; hora_inicio: string | null; hora_fin: string | null; correccion_hasta: string | null; turno: { nombre: string } | null }
interface Motivo { id: string; nombre: string; destino: string | null; etapa_id: string | null; clasificacion: string | null; lineas: string[] | null; silo: { codigo: string } | null }
interface SiloSoya { id: string; codigo: string; nombre: string | null; saldo: number }

const ETIQUETA_FUENTE: Record<string, string> = { tolva: 'báscula de tolva', nivel_silo: 'nivel del silo', bascula: 'báscula', otro: 'otra forma' };

/**
 * Turnos · E1: Cierre del día de una línea «por día» (diseño Subframe «Cierre diario D1 - registrar cierre del día»).
 * El jefe de día registra las mermas pesadas del día y firma; la salida de soya se calcula y se reparte a los turnos.
 * Producción (otra persona) aprueba el día y con él sus turnos. Para corregir, se anula y se registra de nuevo.
 */
export default async function PaginaCierreDia({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const supabase = await crearClienteServidor();
  const { data: lineasData } = await supabase.from('lineas_planta').select('*').eq('activo', true).order('orden');
  const lineas = ((lineasData ?? []) as LineaCierre[]).filter((l) => l.registro_consumo === 'dia');
  const linea = lineas.find((l) => l.id === sp.linea) ?? lineas[0];
  const fecha = esFecha(sp.fecha) && sp.fecha <= hoy ? sp.fecha : ayer(hoy);

  const migas = <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href="/produccion/turnos">Turnos</Link> › <span>Cierre del día</span></p>;
  if (!linea || !esId(linea.id)) {
    return (
      <>
      <AvisoLectura />
      <section className="rp-pagina">
        <div className="rp-cabecera">{migas}<h1>Cierre del día</h1></div>
        <p className="vacio-catalogo">Ninguna línea registra el consumo y las mermas por día. Hoy todas las líneas lo hacen en cada turno.</p>
      </section>
      </>
    );
  }
  const porDia = cierraPorDia(linea, fecha);
  // Fase 2 (opción A): rendimiento de la línea para el aviso del día (Catálogos › Planta › Líneas).
  const rendimientoLinea = (linea as LineaCierre & { rendimiento_plan_pct?: number | string | null }).rendimiento_plan_pct ?? null;
  const planPct = rendimientoLinea == null ? null : Number(rendimientoLinea);

  const [{ data: permisos }, { data: turnosData, error: errorTurnos }, { data: cierreData, error: errorCierre }, { data: anuladosData }, { data: motivosData, error: errorMotivos }, { data: silosData }, { data: jefesData }, { data: ultimo }, { data: usuario }, { data: etapasData }, { data: medicionObligatoria }, { data: sede }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('turnos_planta').select('id, estado, hora_inicio, hora_fin, correccion_hasta, turno:turnos_plantilla(nombre)').eq('linea_id', linea.id).eq('fecha', fecha).order('hora_inicio'),
    supabase.from('cierres_dia_planta').select(SELECT_CIERRE).eq('linea_id', linea.id).eq('fecha', fecha).neq('estado', 'anulado').maybeSingle(),
    supabase.from('cierres_dia_planta').select(SELECT_CIERRE).eq('linea_id', linea.id).eq('fecha', fecha).eq('estado', 'anulado').order('anulado_en', { ascending: false }),
    supabase.from('motivos_planta').select('id, nombre, destino, etapa_id, clasificacion, lineas, silo:silos(codigo)').eq('tipo', 'merma').eq('activo', true).order('orden').order('nombre'),
    supabase.rpc('silos_para_consumo'),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
    supabase.from('cierres_dia_planta').select('silo_id').eq('linea_id', linea.id).neq('estado', 'anulado').order('fecha', { ascending: false }).limit(1).maybeSingle(),
    supabase.auth.getUser(),
    // Fase 1: puntos de rechazo (etapas de la línea) y si la soya medida es obligatoria.
    supabase.from('etapas_planta').select('id, nombre').eq('linea_id', linea.id).eq('activo', true).order('orden'),
    supabase.rpc('control_activo', { p_clave: 'cierre_dia_consumo_medido' }),
    supabase.from('empresa').select('ciudad').maybeSingle(),
  ]);
  // J3: borrador de mermas de cada turno y personal que puede haber pesado (solo quien opera la planta).
  const [{ data: borradorData }, { data: opcionesData }] = await Promise.all([
    supabase.rpc('borrador_mermas_dia', { p_linea: linea.id, p_fecha: fecha }),
    permisos.operaPlanta ? supabase.rpc('personal_turno_opciones', { p_linea: linea.id }) : Promise.resolve({ data: null }),
  ]);
  const borrador = (borradorData ?? null) as { aplica: boolean; turnos: TurnoBorradorDia[] } | null;
  const conPesaje = borrador?.aplica === true;
  const opciones = (opcionesData ?? null) as { mi_trabajador: string | null; personal: { id: string; nombre: string; puesto: string | null }[] } | null;
  const personal = opciones?.personal ?? [];
  const etapas = (etapasData ?? []) as { id: string; nombre: string }[];
  const medir = medicionObligatoria === true;
  const turnos = (turnosData ?? []) as unknown as TurnoDia[];
  const ids = turnos.map((t) => t.id);
  const { data: envData } = ids.length
    ? await supabase.from('eventos_turno').select('turno_id, kg, unidades').in('turno_id', ids).eq('tipo', 'envasado').is('anulado_en', null)
    : { data: [] };
  const env = new Map<string, { kg: number; unidades: number }>();
  for (const e of (envData ?? []) as { turno_id: string; kg: number; unidades: number | null }[]) {
    const x = env.get(e.turno_id) ?? { kg: 0, unidades: 0 };
    env.set(e.turno_id, { kg: x.kg + Number(e.kg), unidades: x.unidades + (e.unidades ?? 0) });
  }
  const envasadoKg = [...env.values()].reduce((s, x) => s + x.kg, 0);
  const cierre = cierreData as unknown as CierreDia | null;
  const anulados = (anuladosData ?? []) as unknown as CierreDia[];
  const motivos = ((motivosData ?? []) as unknown as Motivo[]).filter((m) => !m.lineas || m.lineas.includes(linea.id));
  const nGrupos = new Set(motivos.map(claseSalida)).size;
  const { data: fichaData } = cierre ? await supabase.rpc('cierre_dia_ficha', { p_cierre: cierre.id }) : { data: null };
  const ficha = (fichaData ?? null) as FichaCierre | null;
  const silos: SiloSoya[] = ((silosData ?? []) as { id: string; codigo: string; nombre: string | null; lotes: { clase: string; estado: string; saldo_kg: number }[] }[])
    .map((s) => ({ id: s.id, codigo: s.codigo, nombre: s.nombre, saldo: s.lotes.filter((l) => l.clase === 'materia_prima' && l.estado === 'liberado').reduce((a, l) => a + Number(l.saldo_kg), 0) }))
    .filter((s) => s.saldo > 0);
  // E3 (M6): primero el silo de soya de la línea (Catálogos → Planta), luego el del último cierre, luego el de más saldo.
  const siloLinea = (linea as LineaCierre & { silo_materia_prima_id?: string | null }).silo_materia_prima_id ?? null;
  const siloPorDefecto = (siloLinea && silos.some((s) => s.id === siloLinea) ? siloLinea : null) ?? (ultimo as { silo_id: string } | null)?.silo_id ?? [...silos].sort((a, b) => b.saldo - a.saldo)[0]?.id ?? '';
  const jefes = (jefesData ?? []) as { id: string; nombre: string }[];
  const uid = usuario?.user?.id ?? null;

  // ¿Quien mira registró el día (el cierre o alguno de sus turnos)? Producción no lo aprueba; el administrador sí, con motivo.
  let propio = !!cierre && cierre.registrado_por === uid;
  if (cierre && !propio && cierre.estado === 'registrado') {
    const r = await Promise.all(ids.map((id) => supabase.rpc('registro_turno', { p_turno: id })));
    propio = r.some((x) => x.data === true);
  }

  const abiertos = turnos.filter((t) => t.estado === 'abierto');
  const enCorreccion = turnos.filter((t) => t.correccion_hasta && Date.parse(t.correccion_hasta) > Date.now());
  const listoParaCerrar = turnos.length > 0 && abiertos.length === 0 && enCorreccion.length === 0;
  const nombreTurno = (t: TurnoDia) => t.turno?.nombre?.split(' - ')[0] ?? 'Turno';
  const fechaTitulo = fechaLarga(fecha);
  // Pesajes individuales (Yacuiba): horario de la línea, parada del día y lo ya guardado. Otra planta conserva su formulario.
  const yac = conLateralVerde((sede as { ciudad: string | null } | null)?.ciudad);
  const [{ data: plantillasData }, { data: paradaData }, { data: diaData, error: errorDia }, { data: capturaData }] = yac && porDia
    ? await Promise.all([
      supabase.from('turnos_plantilla').select('nombre, hora_inicio, hora_fin, activo').eq('linea_id', linea.id).order('orden'),
      supabase.from('paradas_planta').select('motivo').eq('fecha', fecha).maybeSingle(),
      supabase.rpc('cierre_dia_pesajes', { p_linea: linea.id, p_fecha: fecha }),
      cierre ? supabase.from('cierres_dia_planta').select('captura').eq('id', cierre.id).maybeSingle() : Promise.resolve({ data: null }),
    ])
    : [{ data: null }, { data: null }, { data: null, error: null }, { data: null }];
  const plantillas = (plantillasData ?? []) as (Horario & { activo: boolean })[];
  const sinTurno = turnosPorVerificar(plantillas.filter((x) => x.activo), turnos.map((t) => ({ nombre: '', hora_inicio: t.hora_inicio, hora_fin: t.hora_fin })), plantillas);
  const dia = (diaData ?? { pesajes: [], conceptos: [], historial: [] }) as PesajesDia;
  const filas = yac && !cierre ? filasCierre(conceptosCierre(motivos), dia) : [];
  const enInvestigacion = filas.some((x) => x.estado === 'sin_respaldo');
  const captura = (capturaData as { captura: FilaCaptura[] | null } | null)?.captura ?? null;
  const registradas = captura ? filasRegistradas(captura, dia) : null;
  const sinLectura = yac && !!(errorTurnos || errorCierre || errorMotivos || errorDia);
  const siguiente = new Date(Date.parse(`${fecha}T12:00:00Z`) + 86_400_000).toISOString().slice(0, 10);

  const estadoPildora = cierre
    ? cierre.estado === 'aprobado' ? { texto: 'Aprobado', clase: 'gris' } : { texto: 'Por aprobar', clase: 'oro' }
    : enInvestigacion ? { texto: 'Pendiente de investigación', clase: 'rojo' }
    : cierreAtrasado(fecha) ? { texto: 'Falta registrar · atrasado', clase: 'rojo' } : { texto: 'Falta registrar', clase: 'oro' };

  const turnosDia = (
    <TurnosDia sinTurno={sinTurno} parada={(paradaData as { motivo: string } | null)?.motivo ?? null} estadoCierre={enInvestigacion ? 'En investigación' : filas.some((x) => x.estado !== 'pendiente') ? 'Con pesajes' : 'Sin registrar'}
      turnos={turnos.map((t) => ({
        id: t.id, nombre: nombreTurno(t), horario: t.hora_inicio && t.hora_fin ? `${t.hora_inicio.slice(0, 5)} a ${t.hora_fin.slice(0, 5)}` : null, kg: env.get(t.id)?.kg ?? 0, sacos: env.get(t.id)?.unidades ?? 0,
        estado: t.estado === 'abierto' ? 'abierto' as const : enCorreccion.includes(t) ? 'correccion' as const : t.estado === 'aprobado' ? 'aprobado' as const : 'cerrado' as const,
      }))} />
  );
  const cierresAnulados = anulados.length > 0 && (
    <section className="cd-tarjeta cd-anulados">
      <h2>Cierres anulados de este día</h2>
      <ul>{anulados.map((a) => (
        <li key={a.id}>Salida {kg(a.salida_kg)} · registrado por {a.registrador?.nombre ?? '—'} {horaConDia(a.registrado_en, fecha)} · anulado {a.anulado_en ? horaConDia(a.anulado_en, fecha) : ''}: «{a.motivo_anulacion}»</li>
      ))}</ul>
    </section>
  );
  const control = (
    <div className="cd-control">
      <strong>Control real</strong>
      {medir
        ? <p>Con la soya medida, la diferencia real con lo envasado y las mermas aparece el mismo día como diferencia pendiente de investigación.</p>
        : <p>La soya usada se calcula con lo envasado y las mermas pesadas (rendimiento de la línea); se compara al cerrar el lote.</p>}
      <p><Link href={`/produccion/turnos/jornadas?linea=${linea.id}`}>Balance por jornada</Link> · <Link href={`/produccion/rechazos?linea=${linea.id}`}>Rechazos por punto</Link> · <Link href="/produccion/controles">Controles de producción</Link> · <Link href="/produccion/trazabilidad">Trazabilidad de un lote</Link></p>
    </div>
  );

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina cd-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          {migas}
          <h1>Cierre del día · {fechaTitulo} <span className={`rp-pildora ${estadoPildora.clase}`}>{estadoPildora.texto}</span></h1>
          <p className="rp-bajada">{linea.nombre} · turnos del {fechaTitulo} (hasta las 03:00 del {fechaLarga(siguiente)}). Registre lo pesado del día; {yac && !cierre ? 'el consumo de soya se calcula con lo que declare' : 'la salida de soya se calcula sola'}.</p>
        </div>
        <form className="cd-elegir no-imprimir" method="get">
          {lineas.length > 1 && (
            <label>Línea<select name="linea" defaultValue={linea.id}>{lineas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</select></label>
          )}
          {lineas.length === 1 && <input type="hidden" name="linea" value={linea.id} />}
          <label>Día<input type="date" name="fecha" defaultValue={fecha} max={hoy} min={linea.cierre_dia_desde ?? undefined} /></label>
          <button className="boton secundario boton-chico">Ver</button>
        </form>
      </div>

      {!porDia ? (
        <p className="vacio-catalogo">El {fechaTitulo} la línea todavía registraba el consumo y las mermas en cada turno (el cierre del día rige desde el {fechaLarga(linea.cierre_dia_desde ?? fecha)}).</p>
      ) : sinLectura ? (
        <p className="mensaje-error" role="alert">No se pudo leer el día completo. Recargue la página antes de registrar nada.</p>
      ) : yac && !cierre ? (
        turnos.length > 0 && motivos.length > 0 ? (
          <FormularioCierre key={`${linea.id}-${fecha}`} lineaId={linea.id} fecha={fecha} fechaTexto={fechaTitulo} hoy={hoy} uid={randomUUID()} conceptos={conceptosCierre(motivos)} dia={dia} etapas={etapas}
            opera={permisos.operaPlanta} espera={abiertos.length ? `Falta cerrar: ${abiertos.map(nombreTurno).join(', ')}. Los pesajes ya se pueden anotar; el cierre se firma cuando terminen los turnos.`
              : enCorreccion.length ? `En corrección: ${enCorreccion.map(nombreTurno).join(', ')}. Termine la corrección antes del cierre del día.` : null}
            unidades={Object.fromEntries(motivos.map((m) => [m.id, unidadDe(m.destino)]))} envasadoKg={envasadoKg} planPct={planPct} medir={medir} conPesaje={conPesaje}
            turnos={turnos.map((t) => {
              const b = borrador?.turnos.find((x) => x.turno_id === t.id);
              return { turno_id: t.id, nombre: nombreTurno(t), envasado_kg: env.get(t.id)?.kg ?? 0, guardado_en: b?.guardado_en ?? null, cantidades: b?.cantidades ?? {} };
            })}
            sinTurno={sinTurno} personal={personal} jefes={jefes} silos={silos.map((s) => ({ id: s.id, texto: `${s.codigo}${s.nombre ? ` · ${s.nombre}` : ''} · ${kg(s.saldo)} disponibles` }))}
            siloPorDefecto={siloPorDefecto} antes={turnosDia} despues={cierresAnulados} control={control} />
        ) : (
          <div className="cd-columnas">
            <div className="cd-principal">
              {turnosDia}
              <p className="mensaje-aviso">{turnos.length === 0 ? 'Sin turnos en este día: no hay nada que cerrar.' : 'La línea no tiene conceptos de cierre en el catálogo. Revíselo en Catálogos → Planta.'}</p>
              {cierresAnulados}
            </div>
            <aside className="cd-lateral">{control}</aside>
          </div>
        )
      ) : (
        <div className="cd-columnas">
          <div className="cd-principal">
            <section className="cd-tarjeta">
              <h2>{cierre ? 'Turnos del día' : '1. Turnos del día'}</h2>
              {turnos.length === 0 && <p className="ayuda">No hay turnos registrados en este día.</p>}
              {turnos.map((t) => {
                const e = env.get(t.id);
                const est = t.estado === 'abierto' ? { texto: 'Abierto', clase: 'verde' } : t.estado === 'aprobado' ? { texto: 'Aprobado', clase: 'gris' } : { texto: 'Cerrado', clase: 'oro' };
                return (
                  <div key={t.id} className="cd-turno">
                    <Link href={`/produccion/turnos/${t.id}`}><strong>{nombreTurno(t)}</strong></Link>
                    <span>{kg(e?.kg ?? 0)}{e?.unidades ? ` · ${e.unidades.toLocaleString('es-BO')} sacos` : ''}
                      {cierre && cierre.estado !== 'anulado' && <small> · parte del día {pct(e?.kg ?? 0, cierre.envasado_kg)?.toLocaleString('es-BO') ?? '—'} %</small>}</span>
                    <span className={`rp-pildora ${est.clase}`}>{est.texto}</span>
                  </div>
                );
              })}
              <p className="ayuda">Si un turno sigue abierto o en corrección, el cierre del día espera a que termine.</p>
            </section>

            {cierre ? (
              <CierreRegistrado filas={registradas} hoy={hoy} ficha={ficha} planPct={planPct} cierre={cierre} lineaId={linea.id} propio={propio} permisos={permisos} nombres={Object.fromEntries(turnos.map((t) => [t.id, nombreTurno(t)]))} />
            ) : !listoParaCerrar ? (
              <p className="mensaje-aviso">
                {turnos.length === 0 ? 'Sin turnos en este día: no hay nada que cerrar.'
                  : abiertos.length ? `Falta cerrar: ${abiertos.map(nombreTurno).join(', ')}.`
                    : `En corrección: ${enCorreccion.map(nombreTurno).join(', ')}. Termine la corrección antes del cierre del día.`}
              </p>
            ) : !permisos.operaPlanta ? (
              <p className="mensaje-aviso">El cierre del día lo registra el jefe de día (tableta de planta, producción o el administrador).</p>
            ) : (
              <FormularioAccion accion={registrarCierreDia.bind(null, linea.id, fecha)} boton="Registrar cierre del día" clase="cd-form" id="cierre-dia">
                <input type="hidden" name="uid" value={randomUUID()} />
                {CLASES_SALIDA.filter((g) => motivos.some((m) => claseSalida(m) === g.id)).map((g, i) => {
                  const lista = motivos.filter((m) => claseSalida(m) === g.id);
                  return (
                    <section key={g.id} className="cd-tarjeta">
                      <h2>{i + 2}. {g.titulo} <small>· {g.destino}</small></h2>
                      {lista.map((m) => (
                        <label key={m.id} className="cd-merma">
                          <span>{m.nombre}</span>
                          <span className="cd-kg"><input name={`merma_${m.id}`} inputMode="decimal" autoComplete="off" placeholder="0" aria-label={`${m.nombre}, kg`} /><small>kg</small></span>
                          <small>{g.id === 'reproceso' ? 'No suma' : m.silo?.codigo ? `Va a ${m.silo.codigo}` : 'No va a un silo'}</small>
                          {etapas.length > 0 && (
                            <select name={`etapa_${m.id}`} defaultValue={m.etapa_id ?? ''} aria-label={`Punto donde salió ${m.nombre}`}>
                              <option value="">Punto: sin indicar</option>
                              {etapas.map((e) => <option key={e.id} value={e.id}>Punto: {e.nombre}</option>)}
                            </select>
                          )}
                        </label>
                      ))}
                    </section>
                  );
                })}
                {/* Auditoría de turnos · Fase B: la soya de la leche no se mide (se calcula al 98 %); la sección aparece solo
                    si producción enciende «Cierre del día con soya medida». */}
                {medir && (
                <section className="cd-tarjeta">
                  <h2>{nGrupos + 2}. Soya medida <small>· obligatoria</small></h2>
                  <label>Kg de soya que salieron del silo
                    <span className="cd-kg"><input name="consumo_kg" inputMode="decimal" autoComplete="off" placeholder="Ej. 36.100" required /><small>kg</small></span>
                    <small>Lo medido es lo que se descuenta del silo. Si es más que lo envasado y las mermas, la diferencia queda pendiente de investigación.</small>
                  </label>
                  <label>Cómo se midió
                    <select name="consumo_fuente" defaultValue="tolva">
                      <option value="tolva">Báscula de tolva</option>
                      <option value="nivel_silo">Nivel del silo (altura)</option>
                      <option value="bascula">Báscula</option>
                      <option value="otro">Otra forma (escríbala)</option>
                    </select>
                  </label>
                  <label>Nota de la medición (opcional)<input name="consumo_nota" maxLength={300} autoComplete="off" placeholder="Ej. Lectura de tolva 06:00 a 06:00" /></label>
                </section>
                )}
                {conPesaje && (
                  <RepartoVivo formId="cierre-dia" motivos={Object.fromEntries(motivos.map((m) => [m.id, { nombre: m.nombre, unidad: unidadDe(m.destino), reproceso: grupoMerma(m.destino) === 'reproceso' }]))}
                    turnos={turnos.map((t) => {
                      const b = borrador?.turnos.find((x) => x.turno_id === t.id);
                      return { turno_id: t.id, nombre: nombreTurno(t), envasado_kg: env.get(t.id)?.kg ?? 0, guardado_en: b?.guardado_en ?? null, cantidades: b?.cantidades ?? {} };
                    })} />
                )}
                {conPesaje && (
                  <section className="cd-tarjeta">
                    <h2>{nGrupos + (medir ? 3 : 2)}. Pesaje del día <small>· obligatorio</small></h2>
                    <div className="cd-firma jb-pesaje">
                      <label>Quién pesó las mermas
                        <select name="pesado_por" required defaultValue="">
                          <option value="">Elija…</option>
                          {personal.map((p) => <option key={p.id} value={p.id}>{p.nombre}{p.puesto ? ` · ${p.puesto}` : ''}</option>)}
                        </select>
                      </label>
                      <label>Hora del pesaje<input type="datetime-local" name="pesado_en" required min={`${fecha}T00:00`} /></label>
                    </div>
                    <small className="ayuda">Si la misma persona pesó y registra este cierre, el día lo aprueba gerencia o el administrador.</small>
                  </section>
                )}
                <section className="cd-tarjeta">
                  <h2>{nGrupos + 2 + (medir ? 1 : 0) + (conPesaje ? 1 : 0)}. Silo de soya y firma del jefe de día</h2>
                  <label>Silo del que salió la soya
                    <select name="silo_id" defaultValue={siloPorDefecto} required>
                      <option value="">Elija…</option>
                      {silos.map((s) => <option key={s.id} value={s.id}>{s.codigo}{s.nombre ? ` · ${s.nombre}` : ''} · {kg(s.saldo)} disponibles</option>)}
                    </select>
                    <small>Se descuenta por orden de llegada de los lotes.</small>
                  </label>
                  <div className="cd-firma">
                    <label>Jefe de día<select name="jefe_id" required defaultValue=""><option value="">Elija…</option>{jefes.map((j) => <option key={j.id} value={j.id}>{j.nombre}</option>)}</select></label>
                    <label>PIN<input name="pin" type="password" inputMode="numeric" autoComplete="off" pattern="[0-9]{4,8}" required /></label>
                  </div>
                  <label>Novedades del día (opcional)<textarea name="novedades" rows={2} maxLength={500} placeholder="Por ejemplo: cambio de criba en la Tarde." /></label>
                </section>
              </FormularioAccion>
            )}

            {cierresAnulados}
          </div>

          <aside className="cd-lateral">
            {cierre ? <ResumenFijo c={cierre} j={ficha?.jornada ?? null} planPct={planPct} />
              : listoParaCerrar && permisos.operaPlanta && <ResumenVivo formId="cierre-dia" envasadoKg={envasadoKg} planPct={planPct} grupos={Object.fromEntries(motivos.map((m) => [m.id, claseSalida(m)]))} />}
            {control}
          </aside>
        </div>
      )}
    </section>
    </>
  );
}

function ResumenFijo({ c, j, planPct }: { c: CierreDia; j: Jornada | null; planPct: number | null }) {
  // Sobre la soya procesada: con producto en proceso anotado no es lo mismo que lo que salió del silo.
  const entro = Number(j?.procesada_kg ?? c.consumo_medido_kg ?? c.salida_kg);
  const proceso = j?.en_proceso_inicial_kg != null && j.en_proceso_final_kg != null;
  const p = (n: number) => `${(pct(n, entro) ?? 0).toLocaleString('es-BO')} %`;
  const aviso = avisoRendimiento(Number(c.envasado_kg) + Number(c.his_ext_kg), entro, planPct);
  return (
    <div className="cd-resumen">
      <h2>Resumen del día</h2>
      <dl>
        <div><dt>Envasado ({c.turnos.length} turno{c.turnos.length === 1 ? '' : 's'})</dt><dd>{kg(c.envasado_kg)}</dd></div>
        <div><dt>+ Subproductos para extrusión</dt><dd className="oro">{kg(c.his_ext_kg)}</dd></div>
        <div><dt>+ Descartes para venta</dt><dd>{kg(j?.descarte_kg ?? c.descarte_kg)}</dd></div>
        {Number(j?.por_clasificar_kg) > 0 && <div><dt>+ Por clasificar</dt><dd>{kg(Number(j!.por_clasificar_kg))}</dd></div>}
        {Number(j?.merma_real_kg) > 0 && <div><dt>+ Merma real</dt><dd className="rojo">{kg(Number(j!.merma_real_kg))}</dd></div>}
        <div className="cd-total"><dt>= {proceso ? 'Total de salidas' : 'Salida de soya'}</dt><dd>{kg(c.salida_kg)}</dd></div>
        {proceso && <><div><dt>+ En proceso al final − al inicio</dt><dd>{kg(Number(j!.en_proceso_final_kg) - Number(j!.en_proceso_inicial_kg))}</dd></div>
          {c.consumo_medido_kg == null && <div className="cd-total"><dt>= Salida de soya</dt><dd>{kg(Number(j!.consumo_kg))}</dd></div>}</>}
        {c.consumo_medido_kg != null && <div><dt>Soya medida ({ETIQUETA_FUENTE[c.consumo_fuente ?? ''] ?? 'otra forma'})</dt><dd>{kg(c.consumo_medido_kg)}</dd></div>}
        {c.merma_no_explicada_kg != null && <div><dt>Diferencia pendiente de investigación</dt><dd className="rojo">{kg(c.merma_no_explicada_kg)} · {(pct(c.merma_no_explicada_kg, c.consumo_medido_kg ?? 0) ?? 0).toLocaleString('es-BO')} %</dd></div>}
      </dl>
      {c.consumo_medido_kg == null && <p className="cd-nota">Sin soya medida: la salida se calculó de lo envasado y las mermas{proceso ? ', con el producto en proceso' : ''}.</p>}
      {Number(c.reproceso_kg) > 0 && <p className="cd-nota">Reproceso {kg(c.reproceso_kg)}: volvió a la línea, no suma.</p>}
      <p className="cd-nota">Se descontó de {c.silo?.codigo ?? 'el silo'} por orden de llegada: {c.lotes.map((l) => `${l.codigo} ${kg(l.kg)}`).join(' y ')}.</p>
      <div className="cd-barra" aria-hidden="true">
        <span className="env" style={{ width: `${pct(c.envasado_kg, c.salida_kg) ?? 0}%` }} /><span className="his" style={{ width: `${pct(c.his_ext_kg, c.salida_kg) ?? 0}%` }} /><span className="des" />
      </div>
      <p className="cd-nota">Envasado {p(c.envasado_kg)} · A extrusión {p(c.his_ext_kg)} · Descarte y otros {p(c.descarte_kg)}{c.merma_no_explicada_kg ? ` · Sin explicar ${p(Number(c.merma_no_explicada_kg))}` : ''}</p>
      {aviso && <AvisoRendimiento aviso={aviso} />}
    </div>
  );
}

/** Fase 2 (opción A): el día rindió menos que el rendimiento de la línea. */
function AvisoRendimiento({ aviso }: { aviso: { pct: number; plan: number; faltaKg: number } }) {
  return (
    <p className="mensaje-aviso cd-aviso-rendimiento" role="status">
      Producto más extrusión {aviso.pct.toLocaleString('es-BO')} %, por debajo de la referencia de {aviso.plan.toLocaleString('es-BO')} %
      ({kg(aviso.faltaKg)} menos). Revise lo anotado; la referencia está por validar.
    </p>
  );
}

type Permisos = Awaited<ReturnType<typeof consultarPermisos>>['data'];

function CierreRegistrado({ filas, hoy, ficha, planPct, cierre: c, lineaId, propio, permisos, nombres }: { filas: FilaCierre[] | null; hoy: string; ficha: FichaCierre | null; planPct: number | null; cierre: CierreDia; lineaId: string; propio: boolean; permisos: Permisos; nombres: Record<string, string> }) {
  const admin = permisos.reabreTurnos;
  // J3: si pesó y registró la misma persona, aprueba gerencia o el administrador (no producción); si no, producción o el administrador.
  const misma = c.misma_persona_pesaje === true;
  const gerencia = permisos.perfiles.includes('gerencia');
  const apruebaEste = misma ? admin || gerencia : permisos.apruebaTurnos;
  const puedeAprobar = c.estado === 'registrado' && apruebaEste && (!propio || admin);
  const conReparto = c.mermas.filter((m) => (m.reparto?.length ?? 0) > 0);
  const turnosReparto = c.turnos.map((t) => t.turno_id);
  const puedeAnular = (c.estado === 'registrado' && permisos.apruebaTurnos) || (c.estado === 'aprobado' && admin);
  return (
    <>
      {ficha ? <FichaDia f={ficha} planPct={planPct} /> : <p className="mensaje-aviso">No se pudo leer el detalle del cierre. Recargue la página.</p>}
      {filas && <TablaCierre titulo="Pesajes registrados" filas={filas} hoy={hoy} b={balanceCaptura(filas, Number(c.envasado_kg), c.consumo_medido_kg == null ? null : Number(c.consumo_medido_kg), false,
        ficha ? { inicial: ficha.jornada.en_proceso_inicial_kg ?? null, final: ficha.jornada.en_proceso_final_kg ?? null } : null)} />}
      {conReparto.length > 0 && (
        <section className="cd-tarjeta jb-reparto">
          <h2>Reparto entre los turnos <small>· {c.reparto_por === 'borrador' ? 'por el borrador de cada jefe' : 'por lo envasado (faltó algún borrador)'}</small></h2>
          <div className="jb-tabla-envoltura">
            <table className="jb-tabla">
              <thead><tr><th>Motivo</th>{turnosReparto.map((id) => <th key={id}>{nombres[id] ?? c.turnos.find((t) => t.turno_id === id)?.nombre?.split(' - ')[0] ?? 'Turno'}</th>)}</tr></thead>
              <tbody>
                {conReparto.map((m) => (
                  <tr key={m.motivo_id}>
                    <th>{m.motivo}{m.reparto_por === 'envasado' && c.reparto_por === 'borrador' ? <small> · sin borrador, por envasado</small> : null}</th>
                    {turnosReparto.map((id) => {
                      const x = m.reparto?.find((r) => r.turno_id === id);
                      return <td key={id}>{kg(Number(x?.kg ?? 0))}{m.reparto_por === 'borrador' && x?.cantidad != null ? <small>{cantidadTexto(Number(x.cantidad), m.unidad ?? unidadDe(m.destino))}</small> : null}</td>;
                    })}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}
      <section className="cd-tarjeta">
        <h2>Firma</h2>
        {c.pesado_en && <p>Pesó <strong>{c.pesador?.nombre ?? '—'}</strong> el {horaConDia(c.pesado_en, c.fecha)}{misma ? <span className="rp-pildora oro">Pesó y registró la misma persona · aprueba gerencia</span> : null}</p>}
        <p>Jefe de día <strong>{c.jefe?.nombre ?? '—'}</strong> · registrado por {c.registrador?.nombre ?? '—'} el {horaConDia(c.registrado_en, c.fecha)}</p>
        {c.novedades && <p>Novedades: «{c.novedades}»</p>}
        {c.estado === 'aprobado' && <p>Aprobado por <strong>{c.aprobador?.nombre ?? 'Producción'}</strong>{c.aprobado_en ? ` el ${horaConDia(c.aprobado_en, c.fecha)}` : ''}{c.motivo_aprobacion ? ` · con motivo: «${c.motivo_aprobacion}»` : ''}. Sus turnos quedaron aprobados.</p>}
      </section>

      {c.estado === 'registrado' && misma && permisos.apruebaTurnos && !admin && !gerencia && (
        <p className="mensaje-aviso">Pesó y registró la misma persona: este día lo aprueba gerencia o el administrador.</p>
      )}
      {c.estado === 'registrado' && apruebaEste && propio && !admin && (
        <p className="mensaje-aviso">Usted registró este día: lo aprueba otra persona de producción o el administrador.</p>
      )}
      {puedeAprobar && (
        <details className="agregar panel-nuevo t3-aprobar no-imprimir" open={propio}>
          <summary><span className="si-cerrado">Aprobar el día</span><span className="si-abierto"><strong>{propio ? 'Aprobar un día que usted registró' : '¿Aprobar el día?'}</strong>
            <span>{propio ? 'Como administrador puede aprobarlo: escriba el motivo, quedará en el historial de cada turno.' : 'Se aprueban juntos el cierre y sus turnos. Después, solo el administrador puede anularlo, con motivo.'}</span></span></summary>
          <FormularioAccion accion={aprobarCierreDia.bind(null, c.id, lineaId, c.fecha)} boton={propio ? 'Aprobar con motivo' : 'Sí, aprobar el día'} cancelar>
            {propio ? <label>Motivo<textarea name="motivo" required minLength={5} rows={2} maxLength={300} placeholder="Ej. Jefe de día ausente: registré el cierre con sus datos" /></label>
              : <label>Motivo <small>(solo si la diferencia de balance o el rendimiento están fuera de lo esperado)</small><textarea name="motivo_extra" rows={2} maxLength={300} placeholder="Ej. La soya del día vino más húmeda" /></label>}
          </FormularioAccion>
        </details>
      )}
      {puedeAnular && (
        <details className="agregar panel-nuevo no-imprimir">
          <summary><span className="si-cerrado">Anular para corregir</span><span className="si-abierto"><strong>Anular el cierre del día</strong>
            <span>La soya vuelve al silo y las mermas salen de sus silos. {c.estado === 'aprobado' ? 'Los turnos vuelven a «Por aprobar». ' : ''}Después se registra de nuevo.</span></span></summary>
          <FormularioAccion accion={anularCierreDia.bind(null, c.id, lineaId, c.fecha)} boton="Anular cierre" claseBoton="boton peligro" cancelar>
            <label>Motivo<textarea name="motivo" required minLength={3} rows={2} maxLength={300} placeholder="Ej. Granillo mal pesado" /></label>
          </FormularioAccion>
        </details>
      )}
    </>
  );
}
