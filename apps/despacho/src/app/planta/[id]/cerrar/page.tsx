import { cargarExtrusoras } from '../../extrusoras';
import { marchaParaCierre } from '@/lib/extrusorasTurno';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_EVENTO, SELECT_TURNO, leerPlazoRegistroH, plazoTurnoH, kgTexto, kwh, resumenEventos, tituloTurno, turnoEstimado, unidadesTexto, vencimientoTurno, type EventoTurno, type TurnoPlanta } from '@/lib/turnos';
import CierreConCola from '../../CierreConCola';
import CamposFirma from '../../CamposFirma';
import CamposEnProceso from '../../CamposEnProceso';
import ControlesCierre, { type Controles } from '../../ControlesCierre';
import { SinPendientes } from '../../PendientesTurno';
import IngredientesCierre from '../../IngredientesCierre';
import type { LineaTurno } from '@/lib/lineaContinua';
import HisExtDelTurno from '../../HisExtDelTurno';
import type { HisExtTurno } from '@/lib/hisExt';
import { relojParaCierre, type TurnoOp } from '@/lib/operacionTurno';
import { medidoParaCierre, type MedicionTurno } from '@/lib/medicionTurno';
import SeccionBorrador from '../../SeccionBorrador';
import type { BorradorTurno } from '@/lib/borradorMermas';
import type { EnergiaTurno } from '@/lib/estimado';
import { cargarVivoHarina, etapasEnProceso } from '../../MarcoTurno';
import type { AvisoCierre, DatosCierre } from '../../CierreVivo';
import { TOLERANCIA_HOROMETRO_MIN, duracionTexto, horaLaPaz, puntosHumedad, textoApertura, type DuracionTurno, type EtapaHumedad } from '@/lib/turnoPlanta';

export const dynamic = 'force-dynamic';

/**
 * Cerrar y entregar el turno (diseño «Cerrar el turno», escritorio y celular; observaciones 19 a 27): dos columnas,
 * a la izquierda el horómetro, los aditivos, el producto en proceso y la firma; a la derecha el resumen en vivo
 * (harina estimada al silo y la materia prima a descontar) y un solo aviso agrupado. Las horas cuentan desde la apertura real.
 */
export default async function PaginaCerrarTurno({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('turnos_planta').select(SELECT_TURNO).eq('id', id).maybeSingle();
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta;
  t.plazo_h = await leerPlazoRegistroH(supabase);
  if (t.estado !== 'abierto') redirect(`/planta/${id}`);
  const harina = turnoEstimado(t);
  const [{ data: equ }, { data: lect }, { data: jef }, { data: ev }, etapasProceso, { data: eta }, { data: proc }, { data: du }, { data: bloquea }, { data: tol }, { data: equH }, { data: en }, vivo, { data: fal }, { data: equC }, { data: hAnot }] = await Promise.all([
    supabase.from('equipos_planta').select('id, nombre').eq('linea_id', t.linea_id).eq('activo', true).eq('medidor_energia', true).order('nombre'),
    supabase.from('lecturas_energia_turno').select('equipo_id, lectura').eq('turno_id', id).eq('momento', 'apertura'),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
    supabase.from('eventos_turno').select(SELECT_EVENTO).eq('turno_id', id),
    etapasEnProceso(supabase, t.linea_id),
    supabase.from('etapas_planta').select('id, nombre, humedad_entrada, humedad_salida, humedad_min, humedad_max').eq('linea_id', t.linea_id).eq('activo', true).order('orden'),
    supabase.from('en_proceso_turno').select('etapa_id, kg').eq('turno_id', id).eq('momento', 'cierre'),
    supabase.rpc('duracion_turno', { p_turno: id }),
    supabase.rpc('control_activo', { p_clave: 'horometro_dentro_turno' }),
    supabase.rpc('control_valor', { p_clave: 'horometro_dentro_turno', p_defecto: TOLERANCIA_HOROMETRO_MIN }),
    supabase.from('equipos_planta').select('id, nombre, capacidad_kg_h, potencia_kw').eq('linea_id', t.linea_id).eq('activo', true).eq('horometro', true).order('nombre'),
    supabase.rpc('energia_turno', { p_turno: id }),
    harina ? cargarVivoHarina(supabase, t) : Promise.resolve(null),
    // Plan de datos reales (16-dic): qué falta anotar (horas de extrusoras y aditivos pesados) y lo ya anotado.
    harina ? supabase.rpc('faltantes_cierre_turno', { p_turno: id }) : Promise.resolve({ data: null }),
    supabase.from('equipos_planta').select('id, nombre, capacidad_kg_h, potencia_kw').eq('linea_id', t.linea_id).eq('activo', true).gt('capacidad_kg_h', 0).order('nombre'),
    harina ? supabase.from('horas_efectivas_turno').select('equipo_id, horas').eq('turno_id', id) : Promise.resolve({ data: [] }),
  ]);
  // J2b: controles del cierre (equipo, paradas del sensor, tramos de 2 h, cierre tardío) y horas-hombre.
  const [{ data: ctl }, { data: hhT }, { data: bm }, { data: lin }, { data: hx }, { data: reloj }, { data: op }, { data: med }] = await Promise.all([
    supabase.rpc('controles_cierre_turno', { p_turno: id }),
    supabase.rpc('horas_hombre_turno', { p_turno: id }),
    supabase.rpc('borrador_mermas_turno', { p_turno: id }),
    harina ? supabase.rpc('turno_ingredientes_ver', { p_turno: id }) : Promise.resolve({ data: null }),
    harina ? supabase.rpc('turno_his_ext_ver', { p_turno: id }) : Promise.resolve({ data: null }),
    supabase.rpc('control_activo', { p_clave: 'exigir_arranque_parada' }),
    supabase.rpc('op_turno_ver', { p_turno: id }),
    // INDREY IoT · paso 3: horas y kWh del ESP32 puesto en servicio durante todo el turno.
    harina ? supabase.rpc('iot_medicion_turno', { p_turno: id }) : Promise.resolve({ data: [] }),
  ]);
  // Operación de turno: las horas salen de la marcha declarada (el jefe las confirma) y el producto en proceso, de su sección.
  const operacion = (op as TurnoOp | { activo: false } | null)?.activo ? op as TurnoOp : null;
  const linea = (lin as LineaTurno | null)?.activo ? lin as LineaTurno : null;
  const hisExt = (hx as HisExtTurno | null)?.aplica ? hx as HisExtTurno : null;
  const porDeclarar = Number(hisExt?.pendiente_kg ?? 0);
  const borrador = bm as BorradorTurno | null;
  const controles = (ctl ?? null) as Controles | null;
  const eventos = ((ev ?? []) as unknown as (EventoTurno & { etapa_id?: string | null })[]);
  const vivos = eventos.filter((e) => !e.anulado_en);
  const procCierre = new Map(((proc ?? []) as { etapa_id: string; kg: number }[]).map((x) => [x.etapa_id, Number(x.kg)]));
  const r = resumenEventos(eventos);
  const equipos = (equ ?? []) as { id: string; nombre: string }[];
  const inicio = new Map(((lect ?? []) as { equipo_id: string; lectura: number }[]).map((l) => [l.equipo_id, Number(l.lectura)]));
  const jefes = (jef ?? []) as { id: string; nombre: string }[];
  const vencido = vencimientoTurno(t).estado === 'vencido';
  const duracion = du && typeof du === 'object' && 'desde' in du ? du as DuracionTurno : null;
  const desde = duracion?.desde ?? t.abierto_en ?? new Date().toISOString();
  const energia = (en ?? null) as EnergiaTurno | null;
  const est = vivo?.est ?? null;
  const ahora = Date.now();
  const nf = (n: number, d = 0) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: d });

  // Horómetro al abrir de cada extrusora (cierre del turno anterior), con capacidad y potencia para el cálculo en vivo.
  const aperturas = new Map((vivo?.extrusoras ?? []).map((x) => [x.id, x.apertura]));
  const extrusoras = ((equH ?? []) as { id: string; nombre: string; capacidad_kg_h: number | null; potencia_kw: number | null }[]).map((e) => ({
    id: e.id, nombre: e.nombre, apertura: aperturas.get(e.id) ?? null, capacidad_kg_h: Number(e.capacidad_kg_h ?? 0), potencia_kw: e.potencia_kw != null ? Number(e.potencia_kw) : null,
  }));

  // Plan de datos reales: con el interruptor «Cierre con horas y aditivos anotados» encendido, el cierre pide las horas
  // efectivas de cada extrusora (no el horómetro) y el peso real de cada aditivo de la línea.
  const faltantes = (fal ?? null) as { aplica?: boolean; aditivos?: { codigo: string; producto: string }[] } | null;
  const manual = harina && faltantes?.aplica === true;
  const anotadas = new Map(((hAnot ?? []) as { equipo_id: string; horas: number }[]).map((x) => [x.equipo_id, Number(x.horas)]));
  const medicion = new Map(((med ?? []) as MedicionTurno[]).map((m) => [m.equipo_id, m]));
  const marcha = manual && !operacion ? await cargarExtrusoras(supabase, id) : null;
  const equiposHoras = manual ? ((equC ?? []) as { id: string; nombre: string; capacidad_kg_h: number | null; potencia_kw: number | null }[]).map((e) => ({
    id: e.id, nombre: e.nombre, capacidad_kg_h: Number(e.capacidad_kg_h ?? 0), potencia_kw: e.potencia_kw != null ? Number(e.potencia_kw) : null, horas: anotadas.get(e.id) ?? null, ...(operacion && !anotadas.has(e.id) ? relojParaCierre(operacion.marcha, e.id, ahora) : null), ...(anotadas.has(e.id) ? null : marchaParaCierre(marcha, e.id)),
    ...medidoParaCierre(medicion.get(e.id)),
  })) : [];
  const faltanAditivos = manual ? (faltantes?.aditivos ?? []).map((a) => (linea ? a.producto : `${a.producto} (${a.codigo})`)) : [];

  // Aditivos pesados (harina): textos de la línea, sin hablar de soya (obs. 25).
  const aditivos = vivos.filter((e) => e.tipo === 'consumo' && e.clase === 'aditivo' && !e.asiento_estimado);
  const lotesAdit = [...new Set(aditivos.flatMap((a) => (a.detalle ?? []).map((d) => d.lote_id)).filter(Boolean))];
  const { data: la } = lotesAdit.length ? await supabase.from('lotes_producidos').select('id, producto:productos(nombre)').in('id', lotesAdit) : { data: [] };
  const productoLote = new Map(((la ?? []) as unknown as { id: string; producto: { nombre: string } | null }[]).map((x) => [x.id, x.producto?.nombre ?? '']));
  const nombreAditivo = (a: EventoTurno) => [...new Set((a.detalle ?? []).map((d) => productoLote.get(d.lote_id)).filter(Boolean))].join(', ') || 'Aditivo';
  const recetaPct = Number(est?.aditivos_receta_pct ?? 0);

  // Humedad de entrada y salida (lo último medido en cada punto).
  const puntos = puntosHumedad((eta ?? []) as EtapaHumedad[], harina);
  const humedad = (p: (typeof puntos)[number] | undefined) => {
    if (!p) return null;
    const u = [...vivos].reverse().find((e) => e.tipo === 'humedad' && e.etapa_id === p.etapa.id);
    return u ? Number(u.valor) : null;
  };
  const hEntrada = humedad(puntos.find((p) => p.punto === 'entrada'));
  const hSalida = humedad(puntos.find((p) => p.punto === 'salida'));
  const pct = (h: number | null) => (h == null ? 'sin medir' : `${nf(h, 1)} %`);

  // Un solo aviso agrupado (obs. 21): lo que conviene revisar antes de firmar.
  const avisos: AvisoCierre[] = [];
  const paradaAbierta = vivos.find((e) => e.tipo === 'parada' && e.parada_inicio && !e.parada_fin);
  if (paradaAbierta) avisos.push({ tono: 'oro', texto: `La parada desde las ${horaLaPaz(paradaAbierta.parada_inicio)} sigue abierta: al cerrar termina a la hora del cierre.` });
  if (harina && puntos.length) {
    const faltan = [hEntrada == null ? 'entrada' : null, hSalida == null ? 'salida' : null].filter(Boolean);
    if (faltan.length) avisos.push({ tono: 'oro', texto: `Falta la humedad de ${faltan.join(' y de ')} de extrusora.` });
    else avisos.push({ tono: 'verde', texto: 'Humedad de entrada y de salida medidas.' });
  }
  if (harina && !linea && recetaPct > 0 && aditivos.length === 0 && !faltanAditivos.length) avisos.push({ tono: 'oro', texto: 'La fórmula lleva aditivos y no hay ninguno pesado en el turno.' });
  if (porDeclarar > 0) avisos.push({ tono: 'oro', texto: `HIS-EXT por declarar (hasta ${kgTexto(porDeclarar)}): regístrelo o confirme que no se usó. ${hisExt?.entrega?.obligatoria ? (hisExt.entrega.excepcion?.vigente ? 'Puede entregar con la excepción autorizada' : 'Para entregar sin la cantidad hace falta una excepción autorizada') : 'Puede cerrar'}, pero el turno no se aprueba hasta resolverlo.` });
  else if (hisExt?.entrega?.sin_declarar) avisos.push({ tono: 'oro', texto: `Falta decir si se usó HIS-EXT, aunque en libros no haya saldo: confirme que no se usó o anote la incidencia.${hisExt.entrega.obligatoria ? ' Sin esa respuesta el turno no se entrega.' : ''}` });
  if (linea) for (const a of linea.avisos ?? []) avisos.push({ tono: 'oro', texto: a });
  if (!linea && est?.aditivos_fuera_receta) avisos.push({ tono: 'oro', texto: `Los aditivos se alejan de la receta (${nf(recetaPct, 1)} %): revise el pesaje.` });
  if (energia && energia.equipos_sin_potencia > 0) avisos.push({ tono: 'oro', texto: `${energia.equipos_sin_potencia} equipo${energia.equipos_sin_potencia === 1 ? '' : 's'} sin potencia: su energía no se cuenta.` });
  if (vencido) avisos.push({ tono: 'rojo', texto: 'El turno está vencido: al cerrarlo ya no se pueden agregar registros.' });

  const totalEst = Number(est?.total_kg ?? 0);
  const mermaDetalle = [r.reprocesoKg > 0 ? `reproceso ${kgTexto(r.reprocesoKg)}` : '', totalEst > 0 ? `${nf((r.descarteKg / totalEst) * 100, 1)} % de lo estimado` : ''].filter(Boolean).join(' · ');
  const conHis = !linea && !!vivo?.siloHis && Number(est?.his_ext_kg ?? 0) > 0;
  const conMp = !linea && !!vivo?.siloMp && Number(est?.soya_kg ?? 0) > 0;
  const datos: DatosCierre = {
    exigeReloj: reloj === true,
    desde, ahora, abiertoEn: t.abierto_en,
    bloquea: bloquea === true, toleranciaMin: Number(tol ?? TOLERANCIA_HOROMETRO_MIN),
    harina, extrusoras: manual ? [] : extrusoras, manual, equiposHoras, faltanAditivos, factor: Number(est?.factor ?? 1), factorCarga: Number(energia?.factor_carga ?? 1),
    siloLlenado: est?.silo_llenado?.codigo ?? null, estimadoKg: totalEst,
    materiaPrimaKg: est?.materia_prima_kg != null ? Number(est.materia_prima_kg) : null,
    materiaPrimaDe: linea ? 'Mezcla total estimada: ingredientes registrados + soya estimada' : [conHis ? `De ${vivo!.siloHis}` : null, conMp ? `${conHis ? 'y' : 'De'} ${vivo!.siloMp}` : null, porDeclarar > 0 ? `· ${kgTexto(porDeclarar)} de HIS-EXT por declarar` : null].filter(Boolean).join(' '),
    pideMarcha: harina, ingredientes: !!linea,
    resumen: harina ? [
      { etiqueta: 'Merma', valor: kgTexto(r.descarteKg), detalle: mermaDetalle || undefined },
      { etiqueta: 'Paradas', valor: `${r.paradaMin} min`, detalle: `${r.paradas} parada${r.paradas === 1 ? '' : 's'}`, tono: r.paradaMin ? 'oro' : undefined },
      ...(puntos.length ? [{ etiqueta: 'Humedad', valor: `${pct(hEntrada)} → ${pct(hSalida)}`, detalle: 'entrada → salida de extrusora' }] : []),
    ] : [
      { etiqueta: 'Entró', valor: kgTexto(r.soyaKg + r.subproductoKg + r.aditivosKg), detalle: r.aditivosKg ? `aditivos ${kgTexto(r.aditivosKg)}` : undefined },
      { etiqueta: 'Envasado', valor: kgTexto(r.envasadoKg), detalle: [unidadesTexto(r), r.transferidoKg ? `subproducto a silo ${kgTexto(r.transferidoKg)}` : ''].filter(Boolean).join(' · ') || undefined },
      { etiqueta: 'Descarte', valor: kgTexto(r.descarteKg), detalle: `HIS-EXT ${kgTexto(r.hisExtKg)}${r.reprocesoKg > 0 ? ` · reproceso ${kgTexto(r.reprocesoKg)}` : ''}` },
      { etiqueta: 'Paradas', valor: `${r.paradaMin} min`, detalle: `${r.paradas} parada${r.paradas === 1 ? '' : 's'}`, tono: r.paradaMin ? 'oro' : undefined },
    ],
    avisos,
  };

  const apertura = duracion ? textoApertura(duracion) : { texto: '', fuera: false };
  const minutos = duracion?.minutos ?? Math.round((ahora - Date.parse(desde)) / 60_000);

  return (
    <>
    <AvisoLectura />
    <div className="tn-turno pt">
      <div className="rp-cabecera rp-cabecera-fila tn-cabeza">
        <div>
          <p className="rp-migas"><Link href={`/planta/${id}`}>{tituloTurno(t)}</Link> › <span>Cerrar el turno</span></p>
          <h1>Cerrar el turno</h1>
          <p className="rp-bajada">{tituloTurno(t)} · {horaLaPaz(desde)} a {horaLaPaz(ahora)} · {duracionTexto(minutos)}
            {apertura.fuera ? <> · <span className="pt-fuera-horario">{apertura.texto}</span></> : null}{vencido ? ' · turno vencido' : ''}</p>
        </div>
        <div className="rp-acciones">
          <Link href={`/planta/${id}`} className="boton secundario">{vencido ? 'Volver' : 'Seguir registrando'}</Link>
        </div>
      </div>

      {borrador?.aplica && <SeccionBorrador turnoId={id} b={borrador} abierta />}
      {controles && <ControlesCierre turnoId={id} c={controles} envasadoKg={r.envasadoKg} bolsas={r.sacos} hh={Number(hhT ?? 0)} />}
      {hisExt && <div id="his-ext"><HisExtDelTurno turnoId={id} v={hisExt} /></div>}
      <SinPendientes turnoId={id}>
        <CierreConCola turnoId={id} titulo={tituloTurno(t)} datos={datos}
          aditivos={linea ? <IngredientesCierre turnoId={id} v={linea} faltan={faltanAditivos} /> : harina ? (
            <div className="pl-aditivos">
              {aditivos.length === 0
                ? <p className="ayuda">{recetaPct > 0
                  ? `La fórmula de ${t.linea?.nombre ?? 'la línea'} lleva ${nf(recetaPct, 1)} % de aditivos: registre lo que se pesó antes de cerrar.`
                  : `La fórmula de ${t.linea?.nombre ?? 'la línea'} no lleva aditivos. Agregue solo si se usó alguno.`}</p>
                : aditivos.map((a) => (
                  <div key={a.id} className="pl-aditivos-fila">
                    <span>{nombreAditivo(a)}{a.detalle?.[0]?.codigo ? <small> · {(a.detalle ?? []).map((d) => d.codigo).join(', ')}</small> : null}</span>
                    <strong>{kgTexto(Number(a.kg))}</strong>
                  </div>
                ))}
              {faltanAditivos.length > 0 && (
                <p role="alert" className="pt-alerta rojo"><strong>Falta el peso real de {faltanAditivos.join(', ')}.</strong> Péselo y regístrelo antes de cerrar.</p>
              )}
              {aditivos.length > 0 && <div className="pl-aditivos-fila pl-aditivos-total"><span>Total aditivos{est?.aditivos_pct != null ? ` · ${nf(est.aditivos_pct, 1)} % de lo producido` : ''}</span><strong>{kgTexto(r.aditivosKg)}</strong></div>}
              <Link href={`/planta/${id}/registrar?tipo=aditivo`} className="boton secundario">+ Agregar aditivo</Link>
            </div>
          ) : undefined}
          enProceso={operacion ? (operacion.etapas.length ? (
            <section className="pt-seccion"><h2>Producto en proceso al entregar</h2>
              {operacion.etapas.map((e) => <div key={e.id} className="pl-aditivos-fila"><span>{e.nombre}</span><strong>{e.declarado.cierre ? (e.declarado.cierre.metodo === 'vacio' ? 'Vacío confirmado' : e.declarado.cierre.kg == null ? 'Sin medir' : kgTexto(Number(e.declarado.cierre.kg))) : 'Sin declarar'}</strong></div>)}
              <Link href={`/planta/${id}#ot-proceso`} className="boton secundario">Declarar por etapa</Link></section>
          ) : undefined) : etapasProceso.length ? (
            <CamposEnProceso etapas={etapasProceso} valores={procCierre} titulo="Producto en proceso al cerrar"
              ayuda="Lo que queda dentro de la línea, a ojo. Pasa al turno siguiente." />
          ) : undefined}
          extra={equipos.length > 0 ? (
            <section className="pt-seccion">
              <h2>Lectura final del medidor <small className="pl-sub">opcional, para comparar</small></h2>
              <div className="pl-lecturas-cierre">
                {equipos.map((e) => (
                  <label key={e.id}>
                    <strong>{e.nombre}</strong>
                    <small>Inicio {kwh(inicio.get(e.id))}</small>
                    <input name={`lectura_${e.id}`} inputMode="decimal" autoComplete="off" placeholder="Opcional" />
                  </label>
                ))}
              </div>
            </section>
          ) : undefined}
          novedades={(
            <label className="pl-novedades"><span className="solo-lector">Novedades</span>
              <textarea name="novedades" rows={3} maxLength={1000} placeholder="Ej. Extrusora 1 con ruido en el rodamiento; mantenimiento avisado." />
            </label>
          )}
          firma={(<>
            <CamposFirma jefes={jefes} jefe={jefes.some((j) => j.id === t.jefe_apertura_id) ? t.jefe_apertura_id : undefined} />
            <p className="ayuda">{vencido ? 'Al cerrarlo ya no se pueden agregar registros.' : 'Hasta 2 horas después de cerrar se pueden completar o anular registros.'} Después, producción lo corrige con motivo dentro de {plazoTurnoH(t)} horas desde la hora de fin.</p>
          </>)}
        />
      </SinPendientes>
    </div>
    </>
  );
}
