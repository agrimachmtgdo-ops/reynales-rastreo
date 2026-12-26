/**
 * Panel gerencial · Inventario y Calidad (PG-02). Un saldo en libros no es producto comprobado. Con un conteo físico abierto,
 * quien puede contar no ve ningún saldo en ninguna parte del panel; si no se sabe si hay conteo, tampoco (falla cerrado).
 */
import { fechaBo, fechaHoraBo } from '../fechas.ts';
import type { Confiabilidad } from '../confiabilidad.ts';
import { textoCobertura } from '../confiabilidad.ts';
import type { Compromiso, Existencia } from '../existencias.ts';
import { estadoSilo, resumenSilos, type ExistenciasSilos, type SiloExistencia } from '../existenciasSilos.ts';
import type { CoberturaMP } from '../planMateriaPrima.ts';
import { cifra, kgCelda, num, sinCifra, suma, type CeldaTabla, type Falta, type Indicador, type Seccion, type Tabla } from './modelo.ts';

export interface DatosInventario {
  silos: ExistenciasSilos | null; confiabilidad: Confiabilidad | null; existencias: Existencia[] | null; compromisos: Compromiso[] | null; materias: CoberturaMP[] | null;
  /** Producto base de cada producto, para no contar dos veces una variante. */
  bases: Map<string, string>; nombres: Map<string, string>;
  /** Puede contar: con un conteo abierto no ve saldos. */
  cuenta: boolean;
  leido: string;
}

/** ¿Hay que ocultar los saldos? null: se pueden mostrar. */
export function saldosOcultos(d: Pick<DatosInventario, 'silos' | 'cuenta'>): { falta: Falta; nota: string } | null {
  if (!d.silos) return { falta: 'lectura', nota: 'No se pudo comprobar si hay un conteo físico abierto. Los saldos no se muestran por seguridad.' };
  if (d.silos.silos === null || (d.silos.conteo_abierto && d.cuenta)) return { falta: 'conteo', nota: 'Hay un conteo físico abierto: el conteo es a ciegas y los saldos vuelven al cerrarlo.' };
  return null;
}

const corte = (d: DatosInventario) => `Saldo al ${fechaHoraBo(d.silos?.calculado_en ?? d.leido)}`;
const esGranel = (e: Pick<Existencia, 'presentacion'>) => e.presentacion === 'granel';

export interface Disponible { base: string; producto: string; liberado: number; comprometido: number; libre: number; granel: number }
/**
 * Disponible para vender por producto: lo liberado y en sacos, sin reservas ni cargas en curso, menos lo que ya tiene asignado cada
 * compromiso. La base reparte cada lote una sola vez entre las ventas, así que nada se descuenta dos veces. El granel va aparte: hay que envasarlo.
 */
export function disponibles(ex: Existencia[], co: Compromiso[], bases: Map<string, string>, nombres: Map<string, string>): Disponible[] {
  const m = new Map<string, Disponible>();
  const de = (id: string, nombre: string) => {
    const base = bases.get(id) ?? id;
    let x = m.get(base);
    if (!x) m.set(base, x = { base, producto: nombres.get(base) ?? nombre, liberado: 0, comprometido: 0, libre: 0, granel: 0 });
    return x;
  };
  for (const e of ex) { const x = de(e.producto_id, e.producto); if (esGranel(e)) x.granel += Number(e.disponible_kg) || 0; else x.liberado += Number(e.disponible_kg) || 0; }
  for (const c of co) if (c.producto_id && c.presentacion !== 'granel') de(c.producto_id, c.producto).comprometido += Number(c.disponible_kg) || 0;
  return [...m.values()].map((x) => ({ ...x, libre: Math.max(0, x.liberado - x.comprometido) })).sort((a, b) => b.libre - a.libre || a.producto.localeCompare(b.producto, 'es'));
}

export function indicadorDisponible(d: DatosInventario): Indicador {
  const base = { id: 'disponible', nombre: 'Disponible para la venta', unidad: 'kg' as const, certeza: 'libros' as const, alcance: 'Liberado y en sacos, menos lo comprometido', fuente: 'Existencias y compromisos', corte: corte(d), enlace: '/existencias' };
  const o = saldosOcultos(d);
  if (o) return sinCifra(base, o.falta, o.nota);
  if (!d.existencias || !d.compromisos) return sinCifra(base, 'lectura', 'No se pudieron leer las existencias o los compromisos.');
  if (!d.existencias.length) return sinCifra(base, 'registro', 'No hay lotes con saldo en libros.');
  const x = disponibles(d.existencias, d.compromisos, d.bases, d.nombres);
  return { ...base, valor: suma(x.map((y) => y.libre)), falta: verificado(d) ? undefined : 'validacion', nota: `${suma(x.map((y) => y.libre)) === 0 && suma(x.map((y) => y.liberado)) > 0 ? 'Lo liberado en sacos ya está asignado a ventas. ' : ''}Aparte hay ${cifra(suma(x.map((y) => y.granel)), 'kg')} liberados a granel, por envasar.`, tono: 'neutro' };
}
const verificado = (d: DatosInventario) => !!d.confiabilidad && Number(d.confiabilidad.cobertura.pendientes) === 0 && Number(d.confiabilidad.cobertura.verificado_kg) >= Number(d.confiabilidad.cobertura.teorico_kg);

/** Qué parte de las existencias comprobó alguien contando. Es un porcentaje: no revela saldos. */
export function indicadorCobertura(d: DatosInventario): Indicador {
  const base = { id: 'cobertura', nombre: 'Existencias comprobadas', unidad: '%' as const, certeza: 'medido' as const, alcance: 'Contado en planta en los últimos 7 días', fuente: 'Confiabilidad de inventarios', corte: d.confiabilidad ? `Al ${fechaHoraBo(d.confiabilidad.corte)}` : corte(d), enlace: '/produccion/confiabilidad' };
  const o = saldosOcultos(d);
  if (o) return sinCifra(base, o.falta, o.nota);
  if (!d.confiabilidad) return sinCifra(base, 'lectura', 'No se pudo leer la confiabilidad.');
  const c = d.confiabilidad.cobertura;
  if (c.pct == null) return sinCifra(base, 'insuficiente', 'No hay existencias en libros.');
  const v = Number(textoCobertura(c).replace(/[^\d]/g, ''));
  return { ...base, valor: v, nota: `${c.pendientes} ${c.pendientes === 1 ? 'caso' : 'casos'} por revisar.`, tono: v >= 95 ? 'bien' : v >= 60 ? 'atencion' : 'alerta' };
}

const FISICO: Record<string, string> = { conteo: 'Conteo', cierre: 'Declarado vacío' };
export function tablaSilos(s: SiloExistencia[], ahora: string): Tabla {
  const filas = s.map((x): CeldaTabla[] => {
    const e = estadoSilo(x, s, ahora), dias = x.control ? Math.floor((Date.parse(ahora) - Date.parse(x.control.en)) / 86_400_000) : null;
    return [
      { t: x.codigo }, kgCelda(num(x.saldo_kg)),
      x.control ? { t: `${FISICO[x.control.tipo] ?? x.control.tipo}: ${cifra(Number(x.control.fisico_kg), 'kg')}, ${fechaBo(x.control.en)}`, v: Number(x.control.fisico_kg) } : { t: 'Nunca se contó', v: null, tono: 'alerta' },
      dias === null ? { t: 'Sin respaldo', v: null, tono: 'neutro' } : { t: cifra(dias, 'días'), v: dias, tono: dias > 7 ? 'atencion' : undefined },
      x.capacidad_kg ? { t: `${cifra(Number(x.capacidad_kg), 'kg')}, ${x.capacidad_tipo}`, v: Number(x.capacidad_kg) } : { t: 'Pendiente de registro', v: null },
      e.ocupacion_pct === null ? { t: 'Información insuficiente', v: null } : { t: cifra(e.ocupacion_pct, '%'), v: Math.round(e.ocupacion_pct * 10) / 10, tono: e.exceso_kg > 0 ? 'alerta' : e.ocupacion_pct >= 90 ? 'atencion' : undefined },
      e.exceso_kg > 0 ? { t: `${cifra(e.exceso_kg, 'kg')} sin ubicación conocida`, v: Math.round(e.exceso_kg), tono: 'alerta' } : { t: 'No', v: 0 },
      { t: `${e.confianza.nivel}. ${e.confianza.motivo}` },
    ];
  });
  return {
    id: 'silos', titulo: 'Silos de harina', nota: 'El saldo en libros no es harina comprobada. Lo que pasa la capacidad está en alguna parte de la planta: no se descuenta de otro silo.',
    columnas: [{ t: 'Silo' }, { t: 'Saldo en libros', der: true }, { t: 'Último control físico', der: true }, { t: 'Antigüedad', der: true }, { t: 'Capacidad', der: true }, { t: 'Ocupación', der: true }, { t: 'Exceso', der: true }, { t: 'Confianza' }],
    filas, vacio: 'No hay silos de harina registrados.', enlace: { t: 'Abrir silos', href: '/produccion/silos/existencias' },
  };
}

export function tablaDisponible(d: DatosInventario): Tabla {
  const x = disponibles(d.existencias ?? [], d.compromisos ?? [], d.bases, d.nombres);
  return {
    id: 'disponible', titulo: 'Disponible por producto', nota: 'Liberado, en sacos y sin reserva, menos lo que los pedidos y notas ya tienen asignado.',
    columnas: [{ t: 'Producto' }, { t: 'Liberado sin reserva', der: true }, { t: 'Comprometido', der: true }, { t: 'Disponible', der: true }, { t: 'A granel, por envasar', der: true }],
    filas: x.map((y) => [{ t: y.producto }, kgCelda(y.liberado), kgCelda(y.comprometido), kgCelda(y.libre), kgCelda(y.granel)]), vacio: 'No hay existencias en libros.', enlace: { t: 'Abrir existencias', href: '/existencias' },
  };
}

export function tablaMaterias(ms: CoberturaMP[]): Tabla {
  return {
    id: 'materias', titulo: 'Cobertura de materia prima e insumos', nota: 'Con el plan de los próximos 14 días. El saldo depende de que cada consumo esté registrado.',
    columnas: [{ t: 'Materia prima' }, { t: 'Líneas' }, { t: 'Liberado', der: true }, { t: 'En análisis', der: true }, { t: 'Consumo previsto', der: true }, { t: 'Alcanza', der: true }, { t: 'Falta desde' }],
    filas: ms.map((m) => [
      { t: m.nombre }, { t: m.lineas.join(', ') || 'Ninguna' }, kgCelda(m.liberadoKg), kgCelda(m.enAnalisisKg),
      m.consumo14Kg > 0 ? kgCelda(m.consumo14Kg) : { t: 'Sin plan que la consuma', v: null },
      m.consumo14Kg <= 0 ? { t: 'Información insuficiente', v: null } : m.diasCobertura === null ? { t: 'Todo el horizonte', v: null, tono: 'bien' } : { t: cifra(m.diasCobertura, 'días'), v: m.diasCobertura, tono: m.diasCobertura < 7 ? 'alerta' : 'atencion' },
      { t: m.faltaDesde ? fechaBo(m.faltaDesde) : 'Sin faltante previsto', tono: m.faltaDesde ? 'alerta' : undefined },
    ]), vacio: 'No hay materias primas con línea asignada.', enlace: { t: 'Abrir plan', href: '/produccion' },
  };
}

const NIVEL = { bloqueo: 'Bloqueo', advertencia: 'Advertencia', informativo: 'Informativo' } as const;
/** Controles con casos. Con los saldos ocultos se quitan los kilos y queda solo el número de casos. */
export function tablaControles(c: Confiabilidad, ocultar: boolean): Tabla {
  return {
    id: 'controles', titulo: 'Controles de Calidad y registros con casos', nota: 'Cada caso se corrige en su pantalla, con motivo. Desde aquí no se ajusta nada.',
    columnas: [{ t: 'Control' }, { t: 'Nivel' }, { t: 'Casos', der: true }, { t: 'Kilos', der: true }, { t: 'Efecto' }],
    filas: c.controles.filter((x) => x.casos > 0).sort((a, b) => ['bloqueo', 'advertencia', 'informativo'].indexOf(a.nivel) - ['bloqueo', 'advertencia', 'informativo'].indexOf(b.nivel) || b.casos - a.casos).map((x) => [
      { t: x.nombre }, { t: NIVEL[x.nivel], tono: x.nivel === 'bloqueo' ? 'alerta' : x.nivel === 'advertencia' ? 'atencion' : undefined }, { t: String(x.casos), v: x.casos },
      ocultar ? { t: 'Oculto por el conteo físico', v: null } : x.kg == null ? { t: '—', v: null } : kgCelda(x.kg), { t: x.efecto },
    ]), vacio: 'Ningún control tiene casos.', enlace: { t: 'Abrir confiabilidad', href: '/produccion/confiabilidad' },
  };
}

export function seccionesInventario(d: DatosInventario): Seccion[] {
  const o = saldosOcultos(d);
  const controles: Seccion = { titulo: 'Calidad y confiabilidad de los registros', indicadores: [indicadorCobertura(d)], tablas: d.confiabilidad ? [tablaControles(d.confiabilidad, !!o)] : [] };
  if (o) return [{ titulo: o.falta === 'conteo' ? 'Saldos ocultos por el conteo físico' : 'Saldos sin mostrar', nota: o.nota, indicadores: [indicadorDisponible(d)] }, controles];
  const s = d.silos!.silos!, ahora = d.silos!.calculado_en, r = resumenSilos(s, ahora), ex = d.existencias;
  const uno = (id: string, nombre: string, valor: number, alcance: string, x: Partial<Indicador> = {}): Indicador => ({ id, nombre, valor, unidad: 'kg', certeza: 'libros', alcance, fuente: 'Silos de harina', corte: corte(d), enlace: '/produccion/silos/existencias', tono: 'neutro', ...x });
  const de = (f: (e: Existencia) => number) => (ex ? suma(ex.map(f)) : null);
  const lotes = (id: string, nombre: string, valor: number | null, alcance: string): Indicador => (valor === null
    ? sinCifra({ id, nombre, unidad: 'kg', certeza: 'libros', alcance, fuente: 'Existencias', corte: corte(d), enlace: '/existencias' }, 'lectura', 'No se pudieron leer las existencias.')
    : uno(id, nombre, valor, alcance, { fuente: 'Existencias', enlace: '/existencias' }));
  const provisional = s.some((x) => x.capacidad_kg && x.capacidad_tipo === 'provisional');
  return [
    { titulo: 'Silos de harina', indicadores: [
      uno('silos', 'Harina en silos', r.registrada_kg, `${s.length} silos`, { falta: r.por_comprobar_kg > 0 ? 'validacion' : undefined, nota: r.por_comprobar_kg > 0 ? `${cifra(r.por_comprobar_kg, 'kg')} sin comprobar con un conteo.` : undefined }),
      uno('exceso', 'Harina con ubicación incierta', r.por_ubicar_kg, 'Lo que en libros no cabe en su silo', { tono: r.por_ubicar_kg > 0 ? 'alerta' : 'neutro' }),
      r.capacidad_kg > 0 ? uno('libre', 'Espacio libre neto, teórico', Math.max(0, r.capacidad_kg - r.registrada_kg), `Capacidad ${cifra(r.capacidad_kg, 'kg')} menos libros`, { certeza: 'calculado', falta: provisional ? 'validacion' : undefined, nota: provisional ? 'La capacidad de los silos es provisional.' : undefined })
        : sinCifra({ id: 'libre', nombre: 'Espacio libre neto, teórico', unidad: 'kg', certeza: 'calculado', alcance: 'Capacidad menos libros', fuente: 'Silos de harina', corte: corte(d) }, 'registro', 'Los silos no tienen capacidad cargada.'),
      r.libre_confiable.silos.length ? uno('verificado', 'Espacio verificado', r.libre_confiable.kg, `En ${r.libre_confiable.silos.join(', ')}`, { certeza: 'medido' })
        : sinCifra({ id: 'verificado', nombre: 'Espacio verificado', unidad: 'kg', certeza: 'medido', alcance: 'Silos con control físico vigente', fuente: 'Silos de harina', corte: corte(d), enlace: '/produccion/silos/existencias' }, 'respaldo', 'Ningún silo tiene un control físico que lo confirme.'),
    ], tablas: [tablaSilos(s, ahora)] },
    { titulo: 'Producto terminado', indicadores: [
      indicadorDisponible(d), lotes('sacos', 'Producto en sacos y big bags', de((e) => (esGranel(e) ? 0 : Number(e.fisico_kg))), 'Saldo físico en libros'), lotes('granel', 'Producto a granel', de((e) => (esGranel(e) ? Number(e.fisico_kg) : 0)), 'Saldo físico en libros'),
      lotes('retenido', 'Sin liberar por Calidad', de((e) => Number(e.retenido_kg)), 'Retenido o en análisis: no se vende'), lotes('reservado', 'Reservado para ventas', de((e) => Number(e.reservado_kg)), 'Con lote asignado a un pedido o nota'), lotes('carga', 'En carga', de((e) => Number(e.en_carga_kg)), 'Ya cargado en camiones que no salieron'),
    ], tablas: ex && d.compromisos ? [tablaDisponible(d)] : [] },
    ...(d.materias ? [{ titulo: 'Materia prima e insumos', tablas: [tablaMaterias(d.materias)] }] : []),
    controles,
  ];
}
