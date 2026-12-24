import { EnlacePantalla } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import AvisoSaldoProvisional from '@/componentes/AvisoSaldoProvisional';
import Link from 'next/link';
import { minutosSinPrueba } from '@/lib/calidad';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fijarBloqueoLotes } from './acciones';
import PestanasLotes from './PestanasLotes';
import { ETIQUETA_ETAPA, type Etapa } from '@reynales/shared';
import type { FilaLote } from '@/lib/lotesServidor';
import { buscarDestinos } from '@/lib/lotesServidor';
import {
  agruparDestinos, agruparPorProducto, anidarSacos, calibreDe, coincideLote, estadoMostrado, lineaMovimiento, mapasEnvasado, normalizarBusqueda,
  resumenMovimientos, sinEnvasado, textoCargaNeta, textoGrupo, textoMovimiento, textoOrigen, textoOrigenEnvasado, ubicacion, venceMostrado,
  type MovimientoInventario, type ParteEnvasado, type TurnoOrigen,
} from '@/lib/inventarioLotes';
import { formatoKg, nombrePresentacion } from '@/lib/lotes';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import {
  ajustesNetoKg, inicioDiaBolivia, numResumen, rangoPeriodo, resumenPorProducto, salidaNetaKg, type CifrasResumen, type MovResumen,
} from '@/lib/resumenProductoLotes';
import {
  AVISO_VENCIMIENTO_DIAS, coberturaPrograma, mapaBase, nombreEstadoLote, ordenarFefo, resumenInventario, saldoTexto, situacionVencimiento,
  MOTIVOS_AJUSTE, TIPOS_MOVIMIENTO, toneladas, type LoteProducido,
} from '@/lib/lotesProducidos';
import './inventario.css';

const sumarDiasIso = (d: string, n: number) => {
  const f = new Date(`${d}T12:00:00Z`);
  f.setUTCDate(f.getUTCDate() + n);
  return f.toISOString().slice(0, 10);
};

export const dynamic = 'force-dynamic';

const VISTAS = {
  disponibles: 'Con saldo',
  liberados: 'Liberados',
  en_proceso: 'En silo, producción o análisis',
  retenidos: 'Retenidos',
  por_vencer: 'Por vencer',
  agotados: 'Agotados',
} as const;
type Vista = keyof typeof VISTAS;

/** «11/06/27» a partir de «2027-06-11». */
const fecha = (d: string | null) => (d ? `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)}` : '—');

/** «03/12» a partir de «2026-12-03». */
const fechaCorta = (d: string) => `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)}`;

type LoteFila = LoteProducido & {
  turno_id: string | null; silo_id: string | null;
  producto: { nombre: string; clase_tamano: string | null } | null; turno: (TurnoOrigen & { estado?: string | null }) | null;
};
interface ProductoInfo { id: string; producto_base_id: string | null; dias_liberacion: number | null; vida_util_dias: number | null; tipo_material: string | null }
interface EnvasadoFila { id: string; detalle: { partes?: { origen_id?: string | null; origen?: string | null; lote_id: string; codigo: string; kg: number }[] } | null; silo: { codigo: string } | null }

/**
 * Inventario de lotes producidos (Fase B1, L3; obs. 52 a 60 del registro guiado del 13/12/2026, diseño Subframe «Lotes»):
 * tabla compacta agrupada por producto, con los sacos envasados desde silo sangrados bajo su granel, el granel en silo,
 * el análisis atrasado y el último movimiento en una línea. Búsqueda de a dónde fue un lote.
 */
export default async function PaginaLotes({ searchParams }: { searchParams: Promise<{ q?: string; ver?: string; producto?: string }> }) {
  const { q: qTexto = '', ver: verTexto, producto } = await searchParams;
  const q = qTexto.trim();
  const ver: Vista = verTexto && verTexto in VISTAS ? (verTexto as Vista) : 'disponibles';
  const supabase = await crearClienteServidor();
  const hoy = hoyBolivia();
  const hasta = sumarDiasIso(hoy, 7);
  const [{ data: permisos }, { data: filas, error }, { data: productos }, { data: config }, { data: pruebasRf }, { data: envios }, { data: cfgBloqueo }, { data: familias }, { data: historicos }, { data: movsSemana }, { data: envasados }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('lotes_producidos')
      .select('id, producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen, unidades_producidas, kg_producidos, saldo_unidades, saldo_kg, observaciones, creado_en, turno_id, silo_id, producto:productos(nombre, clase_tamano), turno:turnos_planta(fecha, estado, turno:turnos_plantilla(nombre), linea:lineas_planta(nombre))').eq('clase', 'terminado')
      .order('fecha_produccion', { ascending: false }).limit(2000),
    supabase.from('productos').select('id, nombre, control_rojo_fenol, intervalo_rojo_fenol_min').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
    supabase.from('configuracion').select('valor').eq('clave', 'lotes_aviso_vencimiento_dias').maybeSingle(),
    supabase.from('pruebas_rojo_fenol').select('lote_id, creado_en, lote:lotes_producidos!inner(estado)')
      .eq('lote.estado', 'en_produccion').order('creado_en', { ascending: false }).limit(2000),
    // B3: envíos del Programa que se cargan en los próximos 7 días, con lo ya cargado.
    supabase.from('programa_envios')
      .select('id, toneladas, fecha_carga_planificada, pedido:pedidos!inner(producto_id, entrega_hasta), misiones(etapa, asignaciones(tramo, kg_lotes, etapa))')
      .in('estado', ['pendiente', 'en_curso']).or(`fecha_carga_planificada.lte.${hasta},fecha_carga_planificada.is.null`).limit(500),
    supabase.from('configuracion').select('valor').eq('clave', 'lotes_bloquear_no_liberado').maybeSingle(),
    // Plan de producción P0: las variantes (Soya en grano C-1) cuentan para su producto base. Obs. 55-56: plazo de liberación y vida útil.
    supabase.from('productos').select('id, producto_base_id, dias_liberacion, vida_util_dias, tipo_material'),
    // L3: cargas anteriores al módulo, con código escrito a mano y sin lote del inventario.
    supabase.from('cargas_lote').select('lote').is('lote_producido_id', null).limit(200),
    // Movimientos de esta semana (lunes a hoy) por producto, para la cabecera de cada grupo.
    supabase.from('movimientos_lote')
      .select('lote_id, tipo, kg, unidades, creado_en, envasado_silo_id, lote:lotes_producidos!movimientos_lote_lote_id_fkey!inner(producto_id, presentacion)')
      .eq('lote.clase', 'terminado').gte('creado_en', inicioDiaBolivia(rangoPeriodo('semana', hoy).desde)).limit(5000),
    // Obs. 52-53: envasados desde silo vigentes (de qué lote de silo salió cada lote de sacos).
    supabase.from('envasados_silo').select('id, detalle, silo:silos(codigo)').is('anulado_en', null).order('envasado_en', { ascending: false }).limit(1000),
  ]);
  // Última prueba de rojo fenol por lote en producción, para avisar si pasó el intervalo (B2).
  const ultimaPrueba = new Map<string, string>();
  for (const p of (pruebasRf ?? []) as { lote_id: string; creado_en: string }[]) if (!ultimaPrueba.has(p.lote_id)) ultimaPrueba.set(p.lote_id, p.creado_en);
  const intervaloRf = new Map((productos ?? []).filter((p) => p.control_rojo_fenol).map((p) => [p.id, Number(p.intervalo_rojo_fenol_min) || 120]));
  const faltaRojoFenol = (l: Pick<LoteProducido, 'id' | 'producto_id' | 'estado' | 'creado_en'>) => {
    const intervalo = intervaloRf.get(l.producto_id);
    return intervalo != null && l.estado === 'en_produccion' && minutosSinPrueba(ultimaPrueba.get(l.id) ?? null, l.creado_en) > intervalo;
  };
  const aviso = Number(config?.valor) > 0 ? Number(config?.valor) : AVISO_VENCIMIENTO_DIAS;
  const info = new Map(((familias ?? []) as ProductoInfo[]).map((p) => [p.id, p]));
  // Plazo de liberación: el del producto o el de su producto base. Vida útil: la del producto o la de su primera variante terminada.
  const diasLib = (id: string) => { const p = info.get(id); return Number(p?.dias_liberacion) || Number(info.get(p?.producto_base_id ?? '')?.dias_liberacion) || 0; };
  const vidaUtil = (id: string) => Number(info.get(id)?.vida_util_dias)
    || Number([...info.values()].find((x) => x.producto_base_id === id && x.tipo_material === 'terminado' && Number(x.vida_util_dias) > 0)?.vida_util_dias) || 0;
  const todos = ((filas ?? []) as unknown as LoteFila[]).filter((l) => !producto || l.producto_id === producto || info.get(l.producto_id)?.producto_base_id === producto);
  const baseDe = mapaBase((familias ?? []) as { id: string; producto_base_id: string | null }[]);
  type EnvioProg = { toneladas: number; fecha_carga_planificada: string | null; pedido: { producto_id: string | null; entrega_hasta: string | null } | null;
    misiones: { etapa: string; asignaciones: { tramo: number | null; kg_lotes: number | null; etapa: string }[] }[] };
  // Pendiente de cargar = toneladas del envío − kg de lotes ya subidos a sus camiones de fábrica.
  const demanda = ((envios ?? []) as unknown as EnvioProg[]).map((e) => {
    const cargado = e.misiones.filter((m) => m.etapa !== 'cancelado').flatMap((m) => m.asignaciones)
      .filter((a) => (a.tramo ?? 1) === 1 && a.etapa !== 'cancelado').reduce((t, a) => t + Number(a.kg_lotes ?? 0), 0);
    return {
      producto_id: e.pedido?.producto_id ?? null, kg: Math.max(0, Number(e.toneladas) * 1000 - cargado),
      fecha: e.fecha_carga_planificada, hasta: e.pedido?.entrega_hasta ?? null,
    };
  });
  const cobertura = coberturaPrograma(demanda, (filas ?? []) as unknown as LoteProducido[], hoy, baseDe)
    .filter((c) => !producto || c.producto_id === baseDe(producto));
  const nombreProducto = (id: string) => (productos ?? []).find((p) => p.id === id)?.nombre ?? 'Producto';
  const bloqueo = (cfgBloqueo as { valor: unknown } | null)?.valor === true;
  const conSaldo = todos.filter((l) => Number(l.saldo_kg) > 0);
  const filtro: Record<Vista, (l: LoteProducido) => boolean> = {
    disponibles: (l) => Number(l.saldo_kg) > 0,
    liberados: (l) => Number(l.saldo_kg) > 0 && l.estado === 'liberado',
    en_proceso: (l) => Number(l.saldo_kg) > 0 && (l.estado === 'en_produccion' || l.estado === 'en_analisis'),
    retenidos: (l) => Number(l.saldo_kg) > 0 && ['retenido', 'rechazado', 'en_reproceso'].includes(l.estado),
    por_vencer: (l) => Number(l.saldo_kg) > 0 && ['por_vencer', 'vencido'].includes(situacionVencimiento(l.vence, hoy, aviso)?.tipo ?? ''),
    agotados: (l) => Number(l.saldo_kg) <= 0,
  };
  // L3: el buscador de arriba filtra la tabla por número de lote, o por los lotes que fueron al cliente o placa buscados.
  const destinos = q.length >= 2 ? await buscarDestinos(q) : { filas: [] as FilaLote[], error: null, por: 'lote' as const };
  const codigosDestino = new Set(destinos.filas.map((f) => f.lote.toUpperCase()));
  const buscados = q ? todos.filter((l) => coincideLote(l.codigo, q, codigosDestino)) : todos;
  const cuenta = (v: Vista) => buscados.filter(filtro[v]).length;
  const visibles = ver === 'agotados' ? buscados.filter(filtro.agotados) : ordenarFefo(buscados.filter(filtro[ver]));
  const grupos = agruparPorProducto(visibles);

  // Obs. 52-53: origen de los lotes de sacos y destino de cada salida de granel por envasado desde silo.
  const partes: ParteEnvasado[] = ((envasados ?? []) as unknown as EnvasadoFila[]).flatMap((e) => (e.detalle?.partes ?? []).map((p) => ({
    envasado_id: e.id, silo: e.silo?.codigo ?? 'silo', origen_id: p.origen_id ?? null, origen: p.origen ?? null, lote_id: p.lote_id, codigo: p.codigo, kg: Number(p.kg),
  })));
  const { origenDe, destinoDe } = mapasEnvasado(partes);

  // Obs. 54: semana por producto, con el envasado neutro (no es entrada ni salida) y el inventario inicial aparte.
  type MovSemana = MovResumen & { envasado_silo_id: string | null };
  const semana = rangoPeriodo('semana', hoy);
  const todosSemana = (movsSemana ?? []) as unknown as MovSemana[];
  const { movs: semanaSinEnvasado } = sinEnvasado(todosSemana);
  const cifrasSemana = new Map<string, CifrasResumen>();
  for (const g of resumenPorProducto(semanaSinEnvasado, [], semana).grupos) cifrasSemana.set(g.id, g);
  const envasadoSemana = (pid: string) => sinEnvasado(todosSemana.filter((m) => m.lote?.producto_id === pid)).envasadoKg;

  // Último movimiento y ajustes de la semana de los lotes que se muestran.
  const ids = visibles.slice(0, 300).map((l) => l.id);
  const { data: movs } = ids.length
    ? await supabase.from('movimientos_lote')
      .select('lote_id, tipo, motivo_tipo, unidades, kg, creado_en, envasado_silo_id, asignacion:asignaciones(mision:misiones(codigo))')
      .in('lote_id', ids).order('creado_en', { ascending: false }).limit(3000)
    : { data: [] };
  const ahora = Date.now();
  const ultimos = resumenMovimientos(((movs ?? []) as unknown as (MovimientoInventario & { envasado_silo_id: string | null })[])
    .map((m) => ({ ...m, envasadoA: m.envasado_silo_id ? destinoDe.get(`${m.envasado_silo_id}|${m.lote_id}`) ?? null : null })), ahora);
  const enlace = (cambios: Record<string, string | undefined>) => {
    const p = new URLSearchParams();
    const datos = { q: q || undefined, producto, ver: ver === 'disponibles' ? undefined : ver, ...cambios };
    for (const [k, v] of Object.entries(datos)) if (v) p.set(k, v);
    const s = p.toString();
    return s ? `/lotes?${s}` : '/lotes';
  };
  const exportar = `/lotes/inventario/exportar${producto ? `?producto=${producto}` : ''}`;

  const rb = resumenInventario(buscados, hoy, aviso);
  const sacosLiberados = buscados.filter(filtro.liberados).filter((l) => l.presentacion !== 'granel').reduce((t, l) => t + Number(l.saldo_unidades ?? 0), 0);
  const estadoDe = (l: LoteFila) => estadoMostrado(l, hoy, diasLib(l.producto_id), nombreEstadoLote);
  const atrasados = buscados.filter(filtro.en_proceso).filter((l) => estadoDe(l).atraso > 0);
  const kgAtrasado = atrasados.reduce((t, l) => t + Number(l.saldo_kg), 0);
  /** «Esta semana: entró +2.850 kg · inventario inicial +123.000 kg · salió −8.100 kg · envasado a sacos 1.000 kg». */
  const textoSemana = (pid: string) => {
    const c = cifrasSemana.get(pid);
    const env = envasadoSemana(pid);
    const partesT: string[] = [];
    if (c) {
      const entro = c.produccionKg + c.otrosIngresosKg;
      if (Math.round(entro)) partesT.push(`entró ${numResumen(entro, true)} kg`);
      if (Math.round(c.inventarioInicialKg)) partesT.push(`inventario inicial ${numResumen(c.inventarioInicialKg, true)} kg`);
      if (salidaNetaKg(c)) partesT.push(`salió ${numResumen(-salidaNetaKg(c), true)} kg`);
      if (c.otrasSalidasKg) partesT.push(`otras salidas ${numResumen(-c.otrasSalidasKg, true)} kg`);
      if (c.ajustes) partesT.push(`ajustes ${ajustesNetoKg(c) === 0 ? '± 0' : numResumen(ajustesNetoKg(c), true)} kg`);
    }
    if (env) partesT.push(`envasado a sacos ${numResumen(env)} kg`);
    return partesT.length ? `Esta semana: ${partesT.join(' · ')}` : 'Esta semana: sin movimientos';
  };
  const tarjetas: { vista: Vista; titulo: string; cifra: string; tono?: string; detalle: string; tonoDetalle?: string }[] = [
    { vista: 'liberados', titulo: 'Liberado', cifra: toneladas(rb.liberadoKg), tono: 'verde', detalle: `${cuenta('liberados')} ${cuenta('liberados') === 1 ? 'lote' : 'lotes'}${sacosLiberados > 0 ? ` · ${sacosLiberados.toLocaleString('es-BO')} sacos` : ''}` },
    { vista: 'en_proceso', titulo: 'En análisis o en silo', cifra: toneladas(rb.enProcesoKg),
      detalle: `${cuenta('en_proceso')} ${cuenta('en_proceso') === 1 ? 'lote' : 'lotes'}${atrasados.length ? ` · ${atrasados.length} ${atrasados.length === 1 ? 'atrasado' : 'atrasados'} (${toneladas(kgAtrasado)})` : ''}`,
      tonoDetalle: atrasados.length ? 'rojo' : undefined },
    { vista: 'retenidos', titulo: 'Retenido', cifra: toneladas(rb.retenidoKg), tono: rb.retenidoKg > 0 ? 'rojo' : undefined, detalle: cuenta('retenidos') ? `${cuenta('retenidos')} ${cuenta('retenidos') === 1 ? 'lote' : 'lotes'}` : 'ningún lote' },
    { vista: 'por_vencer', titulo: `Por vencer (${aviso} días)`, cifra: String(rb.porVencer + rb.vencidos), tono: rb.porVencer + rb.vencidos > 0 ? 'ambar' : undefined, detalle: rb.vencidos > 0 ? `${rb.vencidos} vencido${rb.vencidos === 1 ? '' : 's'}` : 'ninguno vencido' },
  ];
  const liberadosSinNave = visibles.filter((l) => l.estado === 'liberado' && ubicacion(l)?.tono === 'rojo' && Number(l.saldo_kg) > 0).length;
  const porUbicar = visibles.filter((l) => ubicacion(l)?.tono === 'gris' && Number(l.saldo_kg) > 0).length;

  return (
    <>
    <AvisoLectura /><AvisoSaldoProvisional />
    <section className="li-pagina">
      <header className="li-cabecera">
        <div>
          <h1>Lotes</h1>
          <p>Inventario de producto terminado: saldo, calidad, vencimiento y último movimiento. Primero el que vence antes.</p>
        </div>
        <div className="li-acciones no-imprimir">
          <a href="#modo-lotes" className={`li-modo${bloqueo ? ' bloqueo' : ''}`} title={bloqueo ? 'Un lote no liberado o vencido no se puede cargar.' : 'Un lote no liberado o vencido se puede cargar, pero deja una alerta en la misión.'}>
            {bloqueo ? 'Bloqueo activo' : 'Modo alerta'}
          </a>
          {conSaldo.length > 0 && <a className="boton secundario li-boton" href={exportar}>Excel</a>}
          {permisos.registraLotes && <Link className="boton li-boton" href={`/lotes/nuevo${producto ? `?producto=${producto}` : ''}`}>Nuevo lote</Link>}
        </div>
      </header>

      <PestanasLotes activa="inventario" />

      {error && <div className="mensaje-error">No se pudo leer el inventario. Vuelva a intentar en un momento.</div>}

      <nav className="li-tarjetas" aria-label="Resumen del inventario: toque para filtrar">
        {tarjetas.map((t) => {
          const activa = ver === t.vista;
          return (
            <Link key={t.vista} href={enlace({ ver: activa ? undefined : t.vista })} className={`li-tarjeta${activa ? ' activa' : ''}`} aria-current={activa ? 'page' : undefined}>
              <span className="li-tarjeta-titulo">{t.titulo}{activa && <span className="li-activo" aria-hidden="true">✕</span>}</span>
              <strong className={t.tono ? `li-cifra li-${t.tono}` : 'li-cifra'}>{t.cifra}</strong>
              <span className={`li-tarjeta-detalle${t.tonoDetalle ? ` li-${t.tonoDetalle}` : ''}`}>{t.detalle}<span className="solo-lector"> · {activa ? 'toque para ver todos' : 'toque para ver solo estos'}</span></span>
            </Link>
          );
        })}
      </nav>

      <div className="li-barra no-imprimir">
        <form method="get" action="/lotes" className="li-buscador" role="search">
          {ver !== 'disponibles' && <input type="hidden" name="ver" value={ver} />}
          {producto && <input type="hidden" name="producto" value={producto} />}
          <label><span className="solo-lector">Buscar</span>
            <input name="q" defaultValue={q} placeholder="Buscar lote, cliente o placa · Ej. HIS-261213-01" autoComplete="off" />
          </label>
          <button className="boton secundario li-boton">Buscar</button>
          {q && <Link href={enlace({ q: undefined })} className="li-limpiar">Limpiar</Link>}
        </form>
        {(productos ?? []).length > 1 && (
          <nav className="li-productos" aria-label="Producto">
            <Link href={enlace({ producto: undefined })} className={!producto ? 'activo' : undefined} aria-current={!producto ? 'page' : undefined}>Todos</Link>
            {(productos ?? []).map((p) => (
              <Link key={p.id} href={enlace({ producto: p.id })} className={producto === p.id ? 'activo' : undefined} aria-current={producto === p.id ? 'page' : undefined} title={p.nombre}>
                {calibreDe(p.nombre) ? `${p.nombre.replace(/\s*C-\d\b.*/, '').split(' ')[0]} ${calibreDe(p.nombre)}` : p.nombre}
              </Link>
            ))}
          </nav>
        )}
      </div>

      {cobertura.length > 0 && (
        <details className="li-programa no-imprimir">
          <summary>
            <strong>Programa 7 días</strong>
            {cobertura.map((c) => (
              <span key={c.producto_id} className={`li-chip ${c.faltaKg > 0 ? 'rojo' : c.liberadoKg < c.programaKg ? 'ambar' : 'verde'}`}>
                {calibreDe(nombreProducto(c.producto_id)) ?? nombreProducto(c.producto_id)}{' '}
                {c.quiebre ? `faltan ${toneladas(c.faltaKg)} desde el ${fechaCorta(c.quiebre.fecha)}` : c.programaKg === 0 ? 'solo sin fecha' : c.liberadoKg < c.programaKg ? 'alcanza si se libera' : 'alcanza'}
              </span>
            ))}
            <span className="li-ver">Ver detalle</span>
          </summary>
          <ul className="li-cobertura">
            {cobertura.map((c) => (
              <li key={c.producto_id}>
                <strong>{nombreProducto(c.producto_id)}</strong>
                <span>
                  {c.programaKg > 0 ? <>Por cargar {toneladas(c.programaKg)}{c.atrasadoKg > 0 && <> ({toneladas(c.atrasadoKg)} atrasado)</>}</> : 'Nada por cargar con fecha'}
                  {' · '}liberado {toneladas(c.liberadoKg)}{c.enProcesoKg > 0 ? ` · en proceso ${toneladas(c.enProcesoKg)}` : ''}
                  {c.sinFechaKg > 0 && <> · sin fecha de carga {toneladas(c.sinFechaKg)}{c.sinFechaHasta && <> (pedido hasta el {fechaCorta(c.sinFechaHasta)})</>}</>}
                </span>
                <em className={c.faltaKg > 0 ? 'li-rojo' : undefined}>{c.quiebre ? `Faltan ${toneladas(c.faltaKg)} desde el ${fechaCorta(c.quiebre.fecha)}`
                  : c.programaKg === 0 ? 'Solo sin fecha' : c.liberadoKg < c.programaKg ? 'Alcanza si se libera lo que está en proceso' : 'Alcanza'}</em>
              </li>
            ))}
          </ul>
        </details>
      )}

      {todos.length === 0 && !error ? (
        <div className="vacio-almacen">
          <p><strong>Aún no hay lotes registrados.</strong></p>
          <p>El día de arranque, registre los lotes que hay en bodega con su saldo actual marcando «Inventario inicial». Desde ahí, producción registra cada lote nuevo.</p>
          {permisos.registraLotes && <Link className="boton" href="/lotes/nuevo?inicial=1">Registrar inventario inicial</Link>}
        </div>
      ) : visibles.length === 0 ? (
        <p className="vacio-almacen">{q ? `Ningún lote de «${VISTAS[ver]}» coincide con «${q}».` : `No hay lotes en «${VISTAS[ver]}».`}</p>
      ) : (
        <div className="li-tabla-caja">
          <table className="li-tabla">
            <colgroup><col className="li-c-lote" /><col className="li-c-estado" /><col className="li-c-pres" /><col /><col className="li-c-vence" /><col /><col className="li-c-saldo" /></colgroup>
            <thead><tr><th>Lote</th><th>Estado</th><th>Presentación · ubicación</th><th>Origen</th><th>Vence</th><th>Último movimiento</th><th className="num">Saldo</th></tr></thead>
            {grupos.map((g) => (
              <tbody key={g.producto_id}>
                <tr className="li-grupo">
                  <th scope="rowgroup" colSpan={5}>
                    <span className="li-grupo-nombre">{g.nombre}</span>
                    <span className="li-grupo-detalle">{textoGrupo(g.lotes)}</span>
                    <span className="li-grupo-semana">{textoSemana(g.producto_id)}</span>
                  </th>
                  <td colSpan={2} className="num"><strong>{toneladas(g.kg)}</strong></td>
                </tr>
                {anidarSacos(g.lotes, origenDe).map(({ lote: l, nivel }) => {
                  const est = estadoDe(l);
                  const vence = venceMostrado(l, vidaUtil(l.producto_id));
                  const v = situacionVencimiento(vence.fecha, hoy, aviso);
                  const mov = ultimos.get(l.id);
                  const ub = ubicacion(l);
                  const env = origenDe.get(l.id);
                  const textoMov = mov ? (mov.neta ? textoCargaNeta(mov.neta, l.presentacion) : textoMovimiento(mov.ultimo, l.presentacion, TIPOS_MOVIMIENTO, MOTIVOS_AJUSTE)) : null;
                  return (
                    <tr key={l.id} className={nivel ? 'li-hijo' : undefined}>
                      <td className="li-lote" data-etiqueta="Lote">
                        {nivel ? <span className="li-sangria" aria-hidden="true">↳</span> : null}
                        <Link href={`/lotes/${l.id}`} className="li-codigo">{l.codigo}</Link>
                      </td>
                      <td className="li-estado" data-etiqueta="Estado">
                        <span className={`li-etiqueta ${est.tono}`}>{est.texto}</span>
                        {faltaRojoFenol(l) && <small className="li-ambar">Falta rojo fenol</small>}
                      </td>
                      <td className="li-pres" data-etiqueta="Presentación">
                        {nombrePresentacion(l.presentacion)}
                        {ub && <> · <span className={ub.tono === 'rojo' ? 'li-rojo' : ub.tono === 'gris' ? 'li-gris' : undefined}>{ub.texto}</span></>}
                      </td>
                      <td className="li-origen" data-etiqueta="Origen">
                        {env ? <>Envasado de {env.silo}{env.origenes.length ? ' ← ' : ''}{env.origenes.map((o, i) => (
                          <span key={o.codigo}>{i ? ', ' : ''}{o.id ? <Link href={`/lotes/${o.id}`} className="li-codigo">{o.codigo}</Link> : <span className="li-codigo">{o.codigo}</span>}</span>
                        ))}<span className="solo-lector"> ({textoOrigenEnvasado(env)})</span></> : textoOrigen(l.origen, l.turno)}
                      </td>
                      <td className="li-vence" data-etiqueta="Vence">
                        <span className={v?.tipo === 'vencido' ? 'li-rojo' : v?.tipo === 'por_vencer' ? 'li-ambar' : undefined}
                          title={vence.estimado ? 'Granel en silo: el vencimiento que tendrán sus sacos (fecha de producción + vida útil)' : v ? (v.tipo === 'vencido' ? `vencido hace ${-v.dias} días` : `en ${v.dias} días`) : undefined}>
                          {vence.estimado ? '≈ ' : ''}{fecha(vence.fecha)}
                        </span>
                      </td>
                      <td className="li-mov" data-etiqueta="Último movimiento">
                        {mov && textoMov ? <span title={mov.neta ? `Incluye ${mov.neta.devoluciones} ${mov.neta.devoluciones === 1 ? 'bajada' : 'bajadas'} del camión` : undefined}>{lineaMovimiento(textoMov, mov.ultimo.creado_en, ahora)}</span>
                          : <span className="li-gris">Sin movimientos</span>}
                        {mov && mov.ajustesSemana >= 2 && <> · <Link href={`/lotes/movimientos?lote=${encodeURIComponent(l.codigo)}&ajustes=1`} className="li-ajustes">{mov.ajustesSemana} ajustes</Link></>}
                      </td>
                      <td className="num li-saldo" data-etiqueta="Saldo">
                        <strong>{saldoTexto(l.presentacion, l.saldo_unidades, Number(l.saldo_kg))}</strong>
                        {l.presentacion !== 'granel' && <small>{formatoKg(Number(l.saldo_kg))}</small>}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            ))}
          </table>
        </div>
      )}

      <p className="li-pie no-imprimir">
        Mostrando {VISTAS[ver].toLowerCase()}{q && <> que coinciden con «{q}»</>}: {visibles.length} {visibles.length === 1 ? 'lote' : 'lotes'}
        {ver !== 'disponibles' && <> · <Link href={enlace({ ver: undefined })}>Ver todos con saldo ({cuenta('disponibles')})</Link></>}
        {ver !== 'agotados' && cuenta('agotados') > 0 && <> · {cuenta('agotados')} agotados ocultos (<Link href={enlace({ ver: 'agotados' })}>ver</Link>)</>}
        {porUbicar > 0 && <> · <span className="li-gris">{porUbicar} por ubicar</span></>}
        {liberadosSinNave > 0 && <> · <span className="li-rojo">{liberadosSinNave} {liberadosSinNave === 1 ? 'liberado' : 'liberados'} sin nave</span></>}
        {' · '}Fecha con ≈: vencimiento que tendrán los sacos del granel en silo.
      </p>

      <div className="modo-lotes no-imprimir" id="modo-lotes">
        <span className={`etiqueta-estado ${bloqueo ? 'pendiente' : 'alerta'}`}>{bloqueo ? 'Bloqueo activo' : 'Modo alerta'}</span>
        <span className="detalle">{bloqueo ? 'Un lote no liberado o vencido no se puede cargar.' : 'Un lote no liberado o vencido se puede cargar, pero deja una alerta en la misión.'}</span>
        {permisos.esAdmin && (
          <FormularioAccion accion={fijarBloqueoLotes.bind(null, !bloqueo)} boton={bloqueo ? 'Pasar a modo alerta' : 'Activar el bloqueo'} claseBoton="boton boton-chico secundario"
            confirmar={bloqueo ? '¿Pasar a modo alerta? Se podrán cargar lotes no liberados, con alerta.' : '¿Activar el bloqueo? Almacén no podrá cargar lotes no liberados ni vencidos.'}>
            <></>
          </FormularioAccion>
        )}
      </div>

      {q.length >= 2 && <DestinosLote q={q} filas={destinos.filas} error={destinos.error} por={destinos.por} historicos={(historicos ?? []).map((h) => h.lote as string)} />}
    </section>
    </>
  );
}

const nombreEtapa = (f: FilaLote) => (f.entrega ? 'entregada' : (ETIQUETA_ETAPA[f.etapa as Etapa] ?? f.etapa).toLowerCase());
const cantidadCarga = (f: FilaLote) => saldoTexto(f.presentacion, f.unidades, Number(f.kg));

/** L3 · «¿A dónde fue X?»: cargas del lote buscado agrupadas por calibre (producto), más las cargas históricas sin lote. */
function DestinosLote({ q, filas, error, por, historicos }: { q: string; filas: FilaLote[]; error: string | null; por: 'lote' | 'cliente o placa'; historicos: string[] }) {
  const grupos = agruparDestinos(filas);
  const hist = [...new Set(historicos)].sort();
  return (
    <section className="busqueda-destino destinos-l3" id="destino" aria-labelledby="titulo-destino">
      <div className="destinos-cabecera">
        <h2 id="titulo-destino">{q.length >= 2 ? `¿A dónde fue ${normalizarBusqueda(q) || q}?` : '¿A dónde fue un lote?'}</h2>
        {filas.length > 0 && (
          <span className="detalle">
            {por === 'lote' ? 'Agrupado por calibre' : 'Cargas al cliente o placa buscados'} · {filas.length} {filas.length === 1 ? 'carga' : 'cargas'}
            {' · '}<a href={`/lotes/exportar?q=${encodeURIComponent(q)}`}>Excel (CSV)</a>
          </span>
        )}
      </div>
      {error && <div className="mensaje-error">{error}</div>}
      {q.length >= 2 && !error && filas.length === 0 && (
        <p className="detalle" role="status">No hay cargas de lotes que coincidan con «{q}».</p>
      )}
      {grupos.map((g) => (
        <div key={g.producto} className="grupo-destino">
          <strong>{calibreDe(g.producto) ?? g.producto} · {g.cargas.length} {g.cargas.length === 1 ? 'carga' : 'cargas'} · {g.unidades != null ? `${g.unidades.toLocaleString('es-BO')} ${g.unidad}` : formatoKg(g.kg)}</strong>
          <ul>
            {g.cargas.map((f) => (
              <li key={`${f.asignacion_id}-${f.lote}-${f.presentacion}`}>
                <EnlacePantalla href={`/misiones/${f.mision_id}`}>{f.mision}</EnlacePantalla> · {f.cliente} · {nombreEtapa(f)} · {cantidadCarga(f)}
                <span className="detalle"> · lote <Link href={`/lotes/ficha?lote=${encodeURIComponent(f.lote)}`}>{f.lote}</Link>{f.placa ? ` · ${f.placa}` : ''}</span>
              </li>
            ))}
          </ul>
        </div>
      ))}
      {hist.length > 0 && (
        <p className="historico-sin-lote">
          <span className="etiqueta-estado gris">Histórico sin lote</span>
          Cargas anteriores al módulo con código escrito a mano ({hist.join(', ')}): no descuentan saldo.
        </p>
      )}
    </section>
  );
}
