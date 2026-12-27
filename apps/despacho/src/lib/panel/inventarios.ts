/**
 * Panel gerencial · Centro de control de Inventarios y Calidad (01.03). Diez accesos dentro de la vista Inventario y Calidad. Las cuentas de lo libre para vender, los silos y la
 * confiabilidad son las que ya existían: aquí se ordenan y se agrega el detalle por ubicación, material, lote y horizonte. No registra, libera, cuenta ni ajusta.
 */
import { fechaBo, fechaHoraBo } from '../fechas.ts';
import type { Compromiso } from '../existencias.ts';
import { nombrePresentacion } from '../lotes.ts';
import { ESTADO_CALIDAD, celdaCalidad, estadoCalidad, familia, FAMILIA, materiales, saldos, tablaMateriales, tablaSaldos, tablaSinRegistro, tablaTerminados, tablaUbicaciones, ubicaciones, type DatosAlmacen, type EstadoCalidad, type FiltroPT, type LoteStock } from './almacen.ts';
import { alLimite, capacidadHarina, ritmoHarina, tablaCapacidad, tablaRitmos, type Capacidad } from './capacidad.ts';
import { cierresPendientes, contarCierres, type CierrePendiente } from './cierres.ts';
import { cursoDeMarcha, type EnCurso, type SinMarcha } from './enCurso.ts';
import { disponibles, indicadorCobertura, indicadorDisponible, indicadorTerminado, saldosOcultos, tablaCalculo, tablaControles, tablaDesglose, tablaMaterias, type DatosInventario } from './inventario.ts';
import { cifra, kgCelda, kgExacto, sinCifra, suma, type CeldaTabla, type ClaseDecision, type Indicador, type Seccion, type Tabla } from './modelo.ts';
import { PASO, vistaInv, type VistaInv } from './resumenInv.ts';
import { vigente } from './reglasInv.ts';
import type { DatosPanel, Parte } from './vistas.ts';

export const ACCESOS_INV = [
  { id: 'resumen', texto: 'Resumen' }, { id: 'materiales', texto: 'Materiales' }, { id: 'terminados', texto: 'Terminados' }, { id: 'silos', texto: 'Silos' }, { id: 'calidad', texto: 'Calidad' },
  { id: 'compromisos', texto: 'Compromisos' }, { id: 'conteo', texto: 'Conteo' }, { id: 'trazabilidad', texto: 'Trazabilidad' }, { id: 'valoracion', texto: 'Valoración' }, { id: 'confianza', texto: 'Confianza' },
] as const;
export type AccesoInv = (typeof ACCESOS_INV)[number]['id'];
export const leerAccesoInv = (v: string | undefined): AccesoInv => (ACCESOS_INV.some((x) => x.id === v) ? (v as AccesoInv) : 'resumen');
const BASE: Parte[] = ['hoy', 'produccion', 'inventario', 'almacen'];
/** Qué se lee en cada acceso: lo que no se va a mostrar no se consulta. */
export const PARTES_INV: Record<AccesoInv, Parte[]> = {
  resumen: [...BASE, 'calidad', 'conteo'], materiales: [...BASE, 'consumos'], terminados: ['inventario', 'almacen', 'calidad'], silos: [...BASE, 'calidad'], calidad: ['inventario', 'almacen', 'calidad'], compromisos: ['inventario'], conteo: [...BASE, 'conteo'], trazabilidad: ['inventario'], valoracion: ['inventario', 'almacen', 'valor'], confianza: ['inventario', 'almacen', 'calidad', 'conteo'],
};
export const PARTES_INV_TODAS: Parte[] = [...new Set(Object.values(PARTES_INV).flat())];

const lineaHarina = (d: DatosPanel) => d.produccion?.lineas.find((x) => x.estimado);
/** Aquí el turno abierto se estima solo con marcha declarada. */
export const marchaInv = (d: DatosPanel): { curso: EnCurso | null; sinBase: SinMarcha | null } => { const l = lineaHarina(d); return cursoDeMarcha(d.planta, l?.linea_id, ritmoHarina(l)); };
export const cursoInv = (d: DatosPanel): EnCurso | null => marchaInv(d).curso;
export const capacidadInv = (d: DatosPanel): Capacidad | null => (d.inventario ? capacidadHarina(d.inventario, ritmoHarina(lineaHarina(d)), cursoInv(d)) : null);
/** Los cierres de los últimos 30 días, con los mismos plazos que Producción. null: no se pudieron leer, que no es lo mismo que no tener ninguno. */
export const cierresInv = (d: DatosPanel): CierrePendiente[] | null => { const ts = d.planta?.turnos, c = d.almacen?.conteo; return d.produccion && !d.produccion.error && ts && c?.cierres ? cierresPendientes(d.produccion.lineas, ts, ts, c.cierres, d.planta!.ahora, c.cierreDesde) : null; };
/** La instantánea del Resumen: la misma para la pantalla, el Excel y el PDF. */
export const resumenInv = (d: DatosPanel): VistaInv | null => vistaInv(d, cierresInv(d), marchaInv(d));
const lotesCon = (a: DatosAlmacen | null | undefined) => (a?.lotes ?? []).filter((l) => l.kg > 0.05), enEspera = (l: LoteStock) => l.estado === 'en_analisis' || l.estado === 'en_produccion', parado = (l: LoteStock) => ['retenido', 'rechazado', 'en_reproceso'].includes(l.estado);
const DIA = 86_400_000, dias = (desde: string, ahora: string) => Math.max(0, Math.floor((Date.parse(ahora) - Date.parse(desde)) / DIA));
export const CIEGO_INV = 'El conteo es a ciegas: no se leen ni se muestran saldos, movimientos, compromisos, mediciones anteriores ni diferencias. Vuelven cuando se cierre.';

// ───────── Resumen ─────────
/** Las cuatro tarjetas de 01.03-A. Cada una dice su alcance; lo restringido es una parte del inventario, no se le resta. */
export function indicadoresInv(d: DatosPanel, v: VistaInv | null = resumenInv(d)): Indicador[] {
  const inv = d.inventario!, corte = `Saldo al ${fechaHoraBo(inv.silos?.calculado_en ?? inv.leido)}`, ir = (x: string) => `/inicio?vista=inventario&detalle=${x}`, kg = (x: number) => kgExacto(x).t;
  const base = { id: 'existencia', nombre: 'Inventario contable de productos', unidad: 'kg' as const, certeza: 'libros' as const, alcance: 'Materia prima, ingredientes, subproductos y producto terminado, también lo retenido. Sin envases, repuestos, producto en proceso ni lo ya cargado en camiones', fuente: 'Lotes', corte, enlace: ir('composicion') };
  const co = { ...base, id: 'cobertura-fisica', nombre: 'Cobertura física vigente', unidad: '%' as const, certeza: 'medido' as const, alcance: 'Kilos en libros de ubicaciones medidas y sin movimientos después, sobre todos los kilos', fuente: 'Conteos y movimientos', enlace: ir('corte') }, pt = { ...base, id: 'terminado', nombre: 'Producto terminado', alcance: 'A granel y envasado, liberado o no', enlace: ir('disponibilidad') }, ca = { ...base, id: 'restringido', nombre: 'Pendiente o restringido por Calidad', alcance: 'Todas las categorías. Es parte del inventario contable', fuente: 'Calidad', enlace: ir('calidad') };
  if (!v) return [base, co, pt, ca].map((x) => sinCifra(x, 'lectura', 'No se pudieron leer los lotes.'));
  const c = v.cobertura, t = v.terminado;
  return [
    { ...base, valor: v.total, falta: 'validacion', nota: `${kg(v.total)} en ${v.lotes} lotes. Es una suma de los libros, no un conteo.`, tono: 'neutro' },
    c.pctKg === null ? sinCifra(co, 'insuficiente', 'Sin base: no hay saldos en libros.') : { ...co, valor: c.pctKg, nota: `${kg(c.cubierto)} de ${kg(c.kg)}; ${c.verificadas} de ${c.universo} ubicaciones con saldo.`, tono: c.pctKg >= 95 ? 'bien' : c.pctKg >= 60 ? 'atencion' : 'alerta' },
    { ...pt, valor: t.total, falta: 'validacion', nota: `${kg(t.granel)} a granel y ${kg(t.envasado)} envasados; ${kg(t.liberado)} liberados y ${kg(t.pendiente)} pendientes.`, tono: 'neutro' },
    { ...ca, valor: v.calidad.total, nota: `${kg(v.calidad.terminado)} de producto terminado y ${kg(v.calidad.total - v.calidad.terminado)} de otras categorías.`, tono: v.calidad.total ? 'alerta' : 'bien' },
  ];
}
export type DetalleInv = 'resumen' | 'composicion' | 'silos' | 'disponibilidad' | 'calidad' | 'corte';
export const DETALLES_INV: { id: DetalleInv; texto: string }[] = [{ id: 'resumen', texto: 'Resumen' }, { id: 'composicion', texto: 'Composición' }, { id: 'silos', texto: 'Silos' }, { id: 'disponibilidad', texto: 'Disponibilidad' }, { id: 'calidad', texto: 'Calidad' }, { id: 'corte', texto: 'Corte y confianza' }];
export const leerDetalle = (v: string | undefined): DetalleInv => (DETALLES_INV.some((x) => x.id === v) ? (v as DetalleInv) : 'resumen');
export const NIVEL_ASUNTO = { 1: 'Uso, despacho y capacidad', 2: 'Integridad del corte', 3: 'Documentos por revisar', 4: 'Cobertura comercial' } as const;
export interface AsuntoInv { id: string; nivel: keyof typeof NIVEL_ASUNTO; clase: ClaseDecision; titulo: string; dato: string; consecuencia: string; responsable: string; plazo: string; vencido: boolean; enlace: string; /** ¿El ERP lo impide o solo avisa? */ control: string; detalle: DetalleInv }
/** Lo que hay que resolver, un asunto por incidente. Primero lo que se usa o se despacha y dónde descargar; después el corte, los papeles y las ventas. El plazo no se inventa. */
export function asuntosInv(d: DatosPanel, ir: (a: AccesoInv) => string, v: VistaInv | null = resumenInv(d)): AsuntoInv[] {
  const inv = d.inventario, a = d.almacen, r: AsuntoInv[] = [];
  if (!inv || saldosOcultos(inv) || !v) return r;
  const kg = (x: number) => kgExacto(x).t, n = (x: number, uno: string, varios: string) => `${x} ${x === 1 ? uno : varios}`, sin = { plazo: 'Sin plazo fijado', vencido: false }, avisa = 'El ERP solo avisa', corte = v.previsto ? { plazo: `Antes del corte del ${fechaHoraBo(v.previsto)}`, vencido: false } : sin, bloquea = a?.calidad?.bloquea, c = v.cobertura, s = v.silos, p = v.pasos, ve = v.ventas;
  if (v.calidad.lotes.length) r.push({ id: 'restringido', nivel: 1, clase: 'calidad', titulo: 'Separar lo que Calidad no liberó', dato: `${n(v.calidad.lotes.length, 'lote', 'lotes')}, ${kg(v.calidad.total)}: ${v.calidad.lotes.slice(0, 3).map((l) => `${l.codigo} en ${l.donde}`).join(', ')}${v.calidad.lotes.length > 3 ? ` y ${v.calidad.lotes.length - 3} más` : ''}`, consecuencia: 'Se puede usar o cargar producto sin dictamen.', responsable: 'Calidad', enlace: ir('calidad'), control: bloquea ? 'El sistema bloquea la carga' : bloquea === false ? 'Solo avisa: el camión se puede cargar' : 'Control sin verificar', plazo: 'Antes de usarlo o despacharlo', vencido: false, detalle: 'calidad' });
  if (ve && ve.total.enRiesgo > 0) r.push({ id: 'reserva-riesgo', nivel: 1, clase: 'calidad', titulo: 'Revisar reservas sin producto que las respalde', dato: `${kg(ve.total.enRiesgo)} reservados sobre lotes que no se pueden entregar`, consecuencia: 'El pedido cuenta con producto que no puede salir.', responsable: 'Planificación y Calidad', enlace: ir('compromisos'), control: avisa, ...sin, detalle: 'disponibilidad' });
  if (s?.limite.length || (s && s.exceso > 0)) r.push({ id: 'espacio', nivel: 1, clase: 'parada', titulo: 'Medir los silos antes de descargar harina', dato: `${s.limite.join(' y ')} al límite en libros. Espacio en libros: ${kg(s.libre)}, ${s.lista.some((x) => x.fisico !== null) ? 'medido en parte' : 'sin medición vigente'}`, consecuencia: 'Si no hay lugar real, la línea para o la harina se derrama.', responsable: 'Jefe de turno y Almacenes', enlace: ir('silos'), control: avisa, plazo: 'Antes de la próxima descarga', vencido: false, detalle: 'silos' });
  if (a?.consumos) for (const m of materiales(a, inv, d.hoy).filter((x) => x.alcanza !== null && x.alcanza < 7)) r.push({ id: `material-${m.producto_id}`, nivel: 1, clase: 'parada', titulo: `Asegurar ${m.producto.toLowerCase()}`, dato: `Alcanza unos ${cifra(Math.floor(m.alcanza!), 'días')} con lo liberado`, consecuencia: 'Sin este material la línea para o cambia la mezcla.', responsable: 'Compras', enlace: ir('materiales'), control: avisa, ...sin, detalle: 'composicion' });
  if (c.pendientes) r.push({ id: 'contar', nivel: 2, clase: 'seguimiento', titulo: 'Contar lo que no tiene una medición vigente', dato: `${c.pendientes} de ${n(c.universo, 'ubicación', 'ubicaciones')} con saldo${c.vacias ? `, y ${n(c.vacias, 'vacía por comprobar', 'vacías por comprobar')}` : ''}`, consecuencia: 'El saldo es de libros: puede no estar.', responsable: 'Coordinación del inventario, por designar', enlace: ir('conteo'), control: avisa, ...corte, detalle: 'corte' });
  if (!p || p.abiertos || p.acciones || p.vencidos) r.push({ id: 'cierres', nivel: 2, clase: 'seguimiento', titulo: 'Resolver turnos y cierres', dato: !p ? 'No se pudieron leer: no se sabe si hay pendientes' : [p.abiertos && n(p.abiertos, 'turno abierto', 'turnos abiertos'), p.vencidos && n(p.vencidos, 'cierre vencido', 'cierres vencidos'), p.acciones && n(p.acciones, 'documento por aprobar', 'documentos por aprobar')].filter(Boolean).join(', '), consecuencia: 'Sus kilos todavía pueden cambiar: el conteo daría una diferencia que no existe.', responsable: 'Producción y Gerencia', enlace: ir('conteo'), control: avisa, ...(p?.vencidos ? { plazo: 'Vencido', vencido: true } : corte), detalle: 'corte' });
  const sueltos = v.posiciones.filter((x) => x.sinUbicar && x.kg > 0);
  if (sueltos.length) r.push({ id: 'ubicar', nivel: 2, clase: 'seguimiento', titulo: 'Anotar dónde está cada lote', dato: `${n(suma(sueltos.map((x) => x.lotes.length)), 'lote', 'lotes')} sin ubicación, ${kg(suma(sueltos.map((x) => x.kg)))}`, consecuencia: 'Quien cuenta no sabe dónde buscarlo.', responsable: 'Almacenes', enlace: ir('terminados'), control: avisa, ...corte, detalle: 'composicion' });
  const ad = v.calidad.adiciones?.filter((x) => x.vigente > 0) ?? [], casos = inv.confiabilidad?.controles.find((x) => x.clave === 'registro_duplicado')?.casos ?? 0, an = v.respaldo.find((x) => x.que === 'Con algún análisis');
  if (ad.length) r.push({ id: 'adiciones', nivel: 3, clase: 'calidad', titulo: 'Revisar el análisis de lotes que recibieron producto', dato: `${ad.map((x) => x.lote).slice(0, 3).join(', ')}: ${kg(suma(ad.map((x) => x.vigente)))} anotados después de liberar`, consecuencia: 'El dictamen puede no cubrir lo que hay ahora.', responsable: 'Calidad', enlace: ir('calidad'), control: avisa, plazo: 'Antes de usarlo o despacharlo', vencido: false, detalle: 'calidad' });
  if (an?.de && an.conformes! < an.de) r.push({ id: 'sin-analisis', nivel: 3, clase: 'calidad', titulo: 'Respaldar lotes liberados sin análisis propio', dato: `${n(an.de - an.conformes!, 'lote terminado', 'lotes terminados')} de ${an.de}`, consecuencia: 'No hay un resultado con el que defender la liberación.', responsable: 'Calidad', enlace: ir('calidad'), control: avisa, ...sin, detalle: 'calidad' });
  if (casos) r.push({ id: 'duplicados', nivel: 3, clase: 'seguimiento', titulo: 'Revisar posibles registros repetidos', dato: n(casos, 'caso', 'casos'), consecuencia: 'Si es el mismo camión o envasado, el saldo está de más.', responsable: 'Administración', enlace: ir('confianza'), control: avisa, ...corte, detalle: 'corte' });
  const e = ve?.conLiberado, validar = ve?.pedidos.filter((x) => x.porValidar.length) ?? [];
  if (e?.ventas) r.push({ id: 'cobertura', nivel: 4, clase: 'comercial', titulo: 'Cubrir los pedidos que no alcanzan', dato: `${n(e.ventas, 'venta', 'ventas')}. Falta producir o liberar ${kg(ve!.brecha.conLiberado)}; si Calidad libera lo pendiente, falta producir ${kg(ve!.brecha.condicionado)}`, consecuencia: 'Hay entregas sin producto.', responsable: 'Planificación', enlace: ir('compromisos'), control: avisa, plazo: e.vencidas ? `${n(e.vencidas, 'entrega vencida', 'entregas vencidas')} desde el ${fechaBo(e.primera!)}` : `Primera entrega afectada, ${fechaBo(e.primera!)}`, vencido: e.vencidas > 0, detalle: 'disponibilidad' });
  if (validar.length) r.push({ id: 'especificar', nivel: 4, clase: 'comercial', titulo: 'Definir clase y presentación de los pedidos', dato: `${n(validar.length, 'pedido', 'pedidos')} sin especificar, con ${kg(suma(validar.map((x) => x.asignado)))} asignados bajo condición`, consecuencia: 'No se sabe qué sacos quedan libres para vender.', responsable: 'Comercial', enlace: ir('compromisos'), control: avisa, plazo: 'Antes de ofrecer ese producto', vencido: false, detalle: 'disponibilidad' });
  return r.sort((x, y) => x.nivel - y.nivel || Number(y.vencido) - Number(x.vencido));
}
const tablaAsuntos = (xs: AsuntoInv[]): Tabla => ({ id: 'asuntos-inventario', titulo: 'Qué resolver primero', nota: 'Uso, despacho y capacidad; después el corte, los documentos y las ventas. Los kilos de dos asuntos pueden ser los mismos: no se suman.', columnas: [{ t: 'Asunto' }, { t: 'Dato' }, { t: 'Si no se resuelve' }, { t: 'A quién le toca' }, { t: 'Plazo' }, { t: '¿El ERP lo impide?' }], vacio: 'Ningún asunto abierto en las cifras.', filas: xs.map((x) => [{ t: x.titulo, enlace: x.enlace }, { t: x.dato }, { t: x.consecuencia }, { t: x.responsable }, { t: x.plazo, tono: x.vencido ? 'alerta' : undefined }, { t: x.control }]) });
/** El Resumen en tablas, para el Excel y el PDF. Mismas cifras que la pantalla. */
function tablasResumen(v: VistaInv): Tabla[] {
  const kg = (x: number | null, t = 'Sin base'): CeldaTabla => (x === null ? { t, v: null, tono: 'atencion' } : kgExacto(x)), dif = (x: { kg: number; pct: number | null } | null): CeldaTabla => (x ? { t: `${kgExacto(x.kg).t}${x.pct === null ? '' : `, ${cifra(x.pct, '%')}`}`, v: kgExacto(x.kg).v } : { t: 'Sin base', v: null, tono: 'atencion' }), ve = v.ventas, l = ve?.total;
  return [
    { id: 'composicion', titulo: 'Composición del inventario en libros', nota: `Suma ${kgExacto(v.total).t}, con lo retenido. La diferencia compara solo lo que se contó. Fuera del total: ${v.aparte.map((x) => `${x.que.toLowerCase()}, ${x.hoy.toLowerCase()}`).join('; ')}.`, columnas: [{ t: 'Grupo' }, { t: 'En libros', der: true }, { t: 'Contado y vigente', der: true }, { t: 'Diferencia', der: true }, { t: 'Calidad pendiente', der: true }, { t: 'Método' }, { t: 'Fecha' }], vacio: 'Sin saldos.', filas: v.grupos.map((g) => [{ t: g.nombre }, kg(g.kg), kg(g.fisico, 'Sin medición'), dif(g.diferencia), { ...kg(g.calidad), tono: g.calidad > 0 ? 'atencion' : undefined }, { t: g.metodo }, { t: g.fecha ? fechaHoraBo(g.fecha) : '—' }]) },
    ...(ve && l ? [
      { id: 'recorrido-sacos', titulo: 'Del terminado en sacos a lo libre', nota: 'Libre es un rango mientras haya pedidos sin clase o presentación: si esos sacos no les sirven, quedan libres.', columnas: [{ t: 'Paso' }, { t: 'Kilos', der: true }], vacio: '', filas: ([['En sacos, según libros', l.sacos], ['Pendiente o restringido por Calidad', l.restringido], ['Con reserva formal', l.reserva], ['Asignado a pedidos definidos', l.asignado], ['Asignado a pedidos por validar', l.condicionado], ['Libre confirmado', l.libre.min], ['Libre como máximo', l.libre.max]] as [string, number][]).map(([t, x]) => [{ t }, kg(x)]) },
      { id: 'cobertura-pedidos', titulo: 'De los pedidos a su cobertura', nota: `Pide ${kgExacto(ve.demanda).t}. Falta producir o liberar ${kgExacto(ve.brecha.conLiberado).t} en ${ve.conLiberado.ventas} ventas; si se libera lo pendiente, falta producir ${kgExacto(ve.brecha.condicionado).t} en ${ve.condicionado.ventas}. La fecha es la carga planificada o, si no hay, la entrega acordada.`, columnas: [{ t: 'Entrega' }, { t: 'Venta' }, { t: 'Producto' }, { t: 'Por entregar', der: true }, { t: 'Reserva formal', der: true }, { t: 'Asignado', der: true }, { t: 'Falta envasar', der: true }, { t: 'Espera dictamen', der: true }, { t: 'Falta producir', der: true }, { t: 'Por validar' }], vacio: 'Sin ventas abiertas.', filas: ve.pedidos.map((p): CeldaTabla[] => [{ t: fechaBo(p.fecha), tono: p.vencida ? 'alerta' : undefined }, { t: p.venta, enlace: p.enlace ?? undefined }, { t: `${p.producto}${p.presentacion ? `, ${p.presentacion.toLowerCase()}` : ''}` }, kg(p.demanda), kg(p.reserva), kg(p.asignado), kg(p.envasar), kg(p.espera), kg(p.producir), { t: p.porValidar.length ? `Falta ${p.porValidar.join(' y ')}` : '—', tono: p.porValidar.length ? 'atencion' : undefined }]) },
    ] : []),
  ];
}
const TONO_PASO = { listo: 'bien', pendiente: 'atencion', 'sin-comprobar': 'atencion', 'no-aplica': undefined } as const;
const tablaPreparacion = (v: VistaInv): Tabla => ({ id: 'preparacion', titulo: 'Qué dejar listo', nota: 'Lo que el ERP no puede ver queda «Pendiente de confirmar»: que no haya un aviso no prueba que esté hecho.', columnas: [{ t: 'A quién le toca' }, { t: 'Comprobación' }, { t: 'Hoy' }, { t: 'Estado' }], vacio: '', filas: v.checklist.map((x) => [{ t: x.quien }, { t: x.que, enlace: x.enlace }, { t: x.hoy }, { t: PASO[x.estado], tono: TONO_PASO[x.estado] }]) });

// ───────── Calidad ─────────
export interface EnCola { l: LoteStock; estado: EstadoCalidad; espera: number; analisis: number; fuera: number; certificado: string | null; /** Kilos de pedidos que esperan ese producto. */ pedidos: number }
export function colaCalidad(d: DatosPanel): EnCola[] {
  const a = d.almacen, cal = a?.calidad, inv = d.inventario!, base = (id: string) => inv.bases.get(id) ?? id, exp = new Map<string, number>();
  for (const c of inv.compromisos ?? []) if (c.producto_id) exp.set(base(c.producto_id), (exp.get(base(c.producto_id)) ?? 0) + Number(c.por_liberar_kg));
  return lotesCon(a).filter((l) => l.estado !== 'liberado').map((l) => ({ l, estado: estadoCalidad(l, cal?.analisis), espera: dias(l.creado, inv.leido), analisis: cal?.analisis.get(l.id)?.n ?? 0, fuera: cal?.analisis.get(l.id)?.fuera ?? 0, certificado: cal?.certificados.get(l.id)?.numero ?? null, pedidos: exp.get(base(l.producto_id)) ?? 0 }))
    .sort((x, y) => Number(parado(y.l)) - Number(parado(x.l)) || Number(y.pedidos > 0) - Number(x.pedidos > 0) || y.espera - x.espera);
}
/** Horas desde que el lote pasó a análisis hasta que se liberó: la del medio, no el promedio. */
export function respuestaCalidad(cambios: { lote_id: string; de: string; a: string; en: string }[]): { horas: number; lotes: number } | null {
  const inicio = new Map<string, number>(), hs: number[] = [];
  for (const c of [...cambios].sort((x, y) => x.en.localeCompare(y.en))) { if (c.a === 'en_analisis' && !inicio.has(c.lote_id)) inicio.set(c.lote_id, Date.parse(c.en)); if (c.a === 'liberado' && inicio.has(c.lote_id)) { hs.push((Date.parse(c.en) - inicio.get(c.lote_id)!) / 3_600_000); inicio.delete(c.lote_id); } }
  if (!hs.length) return null;
  hs.sort((x, y) => x - y); const m = hs.length >> 1;
  return { horas: hs.length % 2 ? hs[m]! : (hs[m - 1]! + hs[m]!) / 2, lotes: hs.length };
}
function calidad(d: DatosPanel): Seccion[] {
  const inv = d.inventario!, a = d.almacen, cal = a?.calidad, ls = lotesCon(a), cola = colaCalidad(d), corte = `Al ${fechaHoraBo(inv.leido)}`, resp = cal ? respuestaCalidad(cal.cambios) : null;
  if (!a?.lotes) return [{ titulo: 'Calidad', nota: 'No se pudieron leer los lotes.' }];
  const uno = (e: EstadoCalidad, tono?: Indicador['tono']): Indicador => { const xs = ls.filter((l) => estadoCalidad(l, cal?.analisis) === e); return { id: `calidad-${e}`, nombre: ESTADO_CALIDAD[e], valor: suma(xs.map((l) => l.kg)), unidad: 'kg', certeza: 'libros', alcance: `${xs.length} ${xs.length === 1 ? 'lote' : 'lotes'}, de todos los productos`, fuente: 'Calidad', corte, tono: xs.length ? tono ?? 'neutro' : 'neutro' }; };
  const nombre = new Map((a.lotes ?? []).map((l) => [l.id, l])), si = (v: boolean | null | undefined, s: string, n: string): CeldaTabla => (v == null ? { t: 'No se pudo leer', tono: 'atencion' } : v ? { t: s, tono: 'bien' } : { t: n, tono: 'alerta' });
  return [
    { titulo: 'Estado de los lotes', nota: 'El ERP no tiene una liberación condicionada: lo que Calidad acepta con condiciones hoy queda como liberado o retenido.', indicadores: [uno('liberado', 'bien'), uno('en-analisis', 'atencion'), uno('sin-analisis', 'atencion'), uno('retenido', 'alerta'), uno('rechazado', 'alerta'), uno('reproceso', 'alerta')] },
    { titulo: 'Cola de revisión', tablas: [{ id: 'cola-calidad', titulo: 'Qué dictaminar primero', nota: 'Primero lo detenido, después lo que esperan los pedidos y lo más antiguo. Que pase el tiempo no libera un lote. Los kilos de pedidos son del producto, no de ese lote.', columnas: [{ t: 'Lote' }, { t: 'Producto' }, { t: 'Presentación' }, { t: 'Kilos', der: true }, { t: 'Estado' }, { t: 'Espera', der: true }, { t: 'Análisis', der: true }, { t: 'Fuera de límite', der: true }, { t: 'Certificado' }, { t: 'Pedidos que esperan', der: true }], vacio: 'Todo lo que hay en planta está liberado.', enlace: { t: 'Abrir lotes', href: '/lotes' },
      filas: cola.map((x) => [{ t: x.l.codigo, enlace: `/lotes/${x.l.id}` }, { t: x.l.producto }, { t: nombrePresentacion(x.l.presentacion) }, kgCelda(x.l.kg), celdaCalidad(x.estado), { t: cifra(x.espera, 'días'), v: x.espera, tono: x.espera > 3 ? 'atencion' : undefined }, x.analisis ? { t: String(x.analisis), v: x.analisis } : { t: 'Ninguno', v: null }, x.fuera ? { t: String(x.fuera), v: x.fuera, tono: 'alerta' } : { t: 'Ninguno', v: 0 }, { t: x.certificado ?? 'Sin emitir' }, x.pedidos ? kgCelda(x.pedidos) : { t: 'Ninguno', v: null }]) }] },
    { titulo: 'Qué impide el ERP y qué solo avisa', nota: 'El estado del lote y el bloqueo son cosas distintas. Prender un control lo decide Gerencia en Configuración: desde aquí no se activa nada.', tablas: [{ id: 'bloqueos', titulo: 'Bloqueo efectivo', columnas: [{ t: 'Situación' }, { t: 'Hoy' }, { t: 'Qué pasa' }], vacio: '', filas: [
      [{ t: 'Cargar o usar un lote rechazado o en reproceso' }, { t: 'Bloqueado', tono: 'bien' }, { t: 'El ERP no lo permite' }],
      [{ t: 'Cargar a un camión un lote retenido, en análisis o vencido' }, si(cal?.bloquea, 'Bloqueado', 'Solo avisa'), { t: cal?.bloquea ? 'Hace falta que Calidad lo libere' : 'El camión se puede cargar: queda un aviso para revisar después' }],
      [{ t: 'Materia prima recién llegada' }, si(cal?.cuarentena, 'Espera al laboratorio', 'Entra liberada'), { t: cal?.cuarentena ? 'No se usa hasta tener su análisis' : 'Se puede usar antes de que llegue el resultado' }],
      [{ t: 'Envasar harina de un silo sin liberar' }, { t: 'Permitido', tono: 'atencion' }, { t: 'Los sacos nacen en análisis y Calidad los dictamina aparte' }],
    ] }] },
    { titulo: 'Respuesta y tendencia', indicadores: [resp ? { id: 'respuesta', nombre: 'Tiempo hasta liberar', valor: resp.horas, unidad: 'h', certeza: 'calculado', alcance: `La mitad de ${resp.lotes} lotes tardó menos`, fuente: 'Historial de Calidad', corte: 'Últimos 30 días', tono: 'neutro' } : sinCifra({ id: 'respuesta', nombre: 'Tiempo hasta liberar', unidad: 'h', certeza: 'calculado', alcance: 'De análisis a liberado', fuente: 'Historial de Calidad', corte: 'Últimos 30 días' }, 'insuficiente', 'Ningún lote completó ese recorrido en 30 días.')],
      tablas: cal ? [{ id: 'tendencia', titulo: 'Análisis por semana', nota: 'Un límite que nunca se pasa también puede ser un límite sin cargar: revise la especificación de cada producto.', columnas: [{ t: 'Semana del' }, { t: 'Análisis', der: true }, { t: 'Con algún valor fuera de límite', der: true }], vacio: 'Sin análisis en 30 días.', filas: cal.semanas.map((s) => [{ t: fechaBo(s.desde) }, { t: String(s.n), v: s.n }, { t: String(s.fuera), v: s.fuera, tono: s.fuera ? 'atencion' : undefined }]) },
        { id: 'tardias', titulo: 'Producto anotado en un lote ya liberado', nota: 'Una entrada que se anuló con su mismo registro no cuenta: se muestra para que se vea la corrección. La que sigue vigente puede ser producto nuevo o el mismo, anotado otra vez: eso lo dice Calidad.', columnas: [{ t: 'Lote' }, { t: 'Producto' }, { t: 'Se anotó' }, { t: 'Kilos', der: true }, { t: 'Se anuló' }, { t: 'Vigente', der: true }, { t: 'Estado ahora' }], vacio: 'Ninguno, entre los lotes con saldo.', filas: cal.tardias.map((t) => { const l = nombre.get(t.lote_id), v = vigente(t); return [{ t: l?.codigo ?? 'Lote sin saldo' }, { t: l?.producto ?? '—' }, { t: fechaHoraBo(t.en) }, kgCelda(t.kg), { t: t.anulada ? fechaHoraBo(t.anulada.en) : 'No' }, { ...kgCelda(v), tono: v > 0 ? 'atencion' as const : undefined }, l ? celdaCalidad(estadoCalidad(l, cal.analisis)) : { t: '—' }]; }) },
        { id: 'retenciones', titulo: 'Retenciones parciales', columnas: [{ t: 'Lote' }, { t: 'Producto' }, { t: 'Kilos', der: true }, { t: 'Motivo' }, { t: 'Desde' }], vacio: cal.retenciones ? 'Ninguna parte de un lote está retenida.' : 'No se pudieron leer.', filas: (cal.retenciones ?? []).map((x) => [{ t: x.lote }, { t: x.producto }, kgCelda(x.pendiente_kg), { t: x.motivo }, { t: fechaBo(x.registrado_en) }]) }] : [] },
  ];
}

// ───────── Compromisos ─────────
export const HORIZONTES_INV = [7, 15, 30] as const;
export interface Horizonte { producto: string; clase: string; hasta: number; pide: number; sacos: number; envasar: number; liberar: number; producir: number }
/** Lo que piden los pedidos hasta cada fecha y de dónde saldría. Es acumulado: el de 30 días incluye al de 7. Una clase no cubre a otra. Lo vencido entra en todos. */
export function horizontes(cs: Compromiso[], hoy: string, inv: Pick<DatosInventario, 'bases' | 'nombres'>): Horizonte[] {
  const m = new Map<string, Horizonte>();
  for (const n of HORIZONTES_INV) { const lim = new Date(Date.parse(hoy) + n * DIA).toISOString().slice(0, 10);
    for (const c of cs.filter((x) => x.fecha <= lim)) {
      const base = c.producto_id ? inv.bases.get(c.producto_id) ?? c.producto_id : c.producto, k = `${n}|${c.producto}`, x = m.get(k) ?? { producto: inv.nombres.get(base) ?? c.producto, clase: c.producto, hasta: n, pide: 0, sacos: 0, envasar: 0, liberar: 0, producir: 0 };
      const pide = Number(c.por_reservar_kg) + Number(c.reservado_kg), falta = Number(c.faltante_kg) || 0, listo = c.presentacion === 'granel' ? 0 : Number(c.disponible_kg) || 0;
      x.pide += pide; x.sacos += Number(c.reservado_kg) + listo; x.liberar += Number(c.por_liberar_kg) || 0; x.producir += Number(c.por_producir_kg) || 0; x.envasar += Math.max(0, (Number(c.por_reservar_kg) || 0) - listo - falta); m.set(k, x);
    } }
  return [...m.values()].sort((x, y) => x.producto.localeCompare(y.producto, 'es') || x.clase.localeCompare(y.clase, 'es', { numeric: true }) || x.hasta - y.hasta);
}
function compromisos(d: DatosPanel): Seccion[] {
  const inv = d.inventario!, cs = inv.compromisos, ex = inv.existencias;
  if (!cs || !ex) return [{ titulo: 'Compromisos', nota: 'No se pudieron leer las existencias o los compromisos.' }];
  const ds = disponibles(ex, cs, inv.bases, inv.nombres), deficit = suma(ds.map((q) => Math.max(0, q.comprometido - q.liberado))), hs = horizontes(cs, d.hoy, inv), kgo = (v: number, tono?: CeldaTabla['tono']): CeldaTabla => (v > 0.5 ? { ...kgCelda(v), tono } : { t: 'Nada', v: 0 });
  return [
    { titulo: 'Libre para ventas nuevas', nota: 'Liberado sin reserva no es lo mismo que libre: puede tener un pedido asignado por fecha, aunque nadie le haya apartado un lote.', indicadores: [{ ...indicadorDisponible(inv), nombre: 'Libre para ventas nuevas' }], tablas: [tablaCalculo(inv)] },
    { titulo: 'Por producto y clase', nota: deficit > 0 ? `Hay ${cifra(deficit, 'kg')} asignados por encima de lo que está liberado en sacos: es un faltante, no un cero.` : undefined, tablas: [tablaDesglose(inv)] },
    { titulo: 'Demanda a 7, 15 y 30 días', tablas: [{ id: 'horizontes', titulo: 'De dónde saldría cada pedido', nota: 'Acumulado: el de 30 días incluye al de 7, y lo vencido entra en todos. El reparto por fecha es el del módulo de existencias; cada kilo va a una sola venta.', columnas: [{ t: 'Clase' }, { t: 'Hasta' }, { t: 'Piden', der: true }, { t: 'En sacos', der: true }, { t: 'Falta envasar', der: true }, { t: 'Espera a Calidad', der: true }, { t: 'Falta producir', der: true }], vacio: 'Ningún pedido en 30 días.', enlace: { t: 'Abrir compromisos', href: '/existencias/compromisos' }, filas: hs.map((h) => [{ t: h.clase }, { t: `${h.hasta} días` }, kgCelda(h.pide), kgo(h.sacos), kgo(h.envasar), kgo(h.liberar, 'atencion'), kgo(h.producir, 'alerta')]) },
      { id: 'pedidos-inventario', titulo: 'Pedido por pedido', plegada: true, nota: 'Por fecha de entrega.', columnas: [{ t: 'Venta' }, { t: 'Cliente' }, { t: 'Producto' }, { t: 'Entrega' }, { t: 'Reservado con lote', der: true }, { t: 'Falta reservar', der: true }, { t: 'Falta producto', der: true }], vacio: 'Sin ventas abiertas.', filas: [...cs].sort((p, q) => p.fecha.localeCompare(q.fecha)).map((c) => [{ t: c.venta, enlace: c.tipo === 'pedido' ? `/pedidos/${c.id}` : undefined }, { t: c.cliente ?? 'Sin dato' }, { t: `${c.producto}${c.presentacion ? `, ${nombrePresentacion(c.presentacion).toLowerCase()}` : ', sin presentación definida'}` }, { t: fechaBo(c.fecha), tono: c.fecha < d.hoy ? 'alerta' as const : undefined }, kgo(Number(c.reservado_kg)), kgo(Number(c.por_reservar_kg)), kgo(Number(c.faltante_kg), 'alerta')]) }] },
  ];
}

// ───────── Conteo ─────────
const ESTADO_CORTE: Record<string, string> = { abierto: 'Abierto', cerrado: 'Cerrado', anulado: 'Anulado' }, ESTADO_SEMANAL: Record<string, string> = { ok: 'Dentro de la tolerancia', por_aprobar: 'Espera aprobación', recontar: 'Hay que recontar', aprobado: 'Aprobado' };
export function conteo(d: DatosPanel, v: VistaInv | null): Seccion[] {
  const c = d.almacen?.conteo, inv = d.inventario!, codigo = new Map(d.almacen?.sitios.map((s) => [s.id, s.codigo]) ?? []), oculto = saldosOcultos(inv);
  const reglas: Tabla = { id: 'tipos-conteo', titulo: 'Los cuatro conteos', nota: 'Las tolerancias son las que el ERP tiene cargadas hoy. Ninguna ajusta sola. Donde no hay una regla, la diferencia la revisa una persona.', columnas: [{ t: 'Conteo' }, { t: 'Hoy en el ERP' }, { t: 'Tolerancia cargada' }, { t: 'Segunda persona' }], vacio: '', filas: [
    [{ t: 'General, con hora de corte' }, { t: 'Existe', tono: 'bien' }, { t: '2 % para pedir un reconteo' }, { t: 'El reconteo lo hace otra persona. Falta una aprobación final propia', tono: 'atencion' }], [{ t: 'Semanal de silos' }, { t: 'Existe', tono: 'bien' }, { t: '5 % en harina y 0,5 % en grano' }, { t: 'Lo que pasa la tolerancia espera aprobación' }],
    [{ t: 'Cíclico por riesgo' }, { t: 'No existe', tono: 'atencion' }, { t: 'Sin regla: revisión manual' }, { t: 'Propuesto para después del primer inventario' }], [{ t: 'Extraordinario por incidente' }, { t: 'No existe', tono: 'atencion' }, { t: 'Sin regla: revisión manual' }, { t: 'Propuesto para después del primer inventario' }],
  ] };
  return [
    oculto ? { titulo: 'Conteo abierto', nota: oculto.falta === 'conteo' ? CIEGO_INV : oculto.nota, enlace: { t: 'Abrir el conteo oficial', href: '/produccion/confiabilidad/conteo' } } : { titulo: 'Antes del corte', nota: 'Esta pantalla no abre ni cambia el conteo. El oficial se hace en su módulo, a la hora que fije el coordinador.', enlace: { t: 'Abrir el conteo oficial', href: '/produccion/confiabilidad/conteo' }, tablas: v ? [tablaPreparacion(v)] : [] },
    { titulo: 'Conteo a ciegas', nota: 'Quien cuenta no debe ver saldos, diferencias ni conteos anteriores. Con el conteo abierto, este panel no le muestra ninguno. Fuera del panel la protección es parcial: use las hojas oficiales sin saldos y que otra persona cargue lo contado.', tablas: [reglas] },
    ...(oculto ? [] : [{ titulo: 'Historial', tablas: [
      { id: 'conteos-generales', titulo: 'Conteos generales', columnas: [{ t: 'Corte' }, { t: 'Estado' }], vacio: c?.general ? 'Todavía no se hizo ninguno.' : 'No se pudieron leer.', enlace: { t: 'Abrir conteos', href: '/produccion/confiabilidad/conteo' }, filas: (c?.general ?? []).map((x) => [{ t: fechaHoraBo(x.corte) }, { t: ESTADO_CORTE[x.estado] ?? x.estado }]) },
      { id: 'conteos-semanales', titulo: 'Conteos semanales de silos', columnas: [{ t: 'Silo' }, { t: 'Semana del' }, { t: 'Contado' }, { t: 'Diferencia', der: true }, { t: 'Estado' }], vacio: c?.semanal ? 'Ninguno registrado.' : 'No se pudieron leer.', enlace: { t: 'Abrir silos', href: '/produccion/silos' }, filas: (c?.semanal ?? []).map((x) => [{ t: codigo.get(x.silo_id) ?? 'Silo' }, { t: fechaBo(x.semana) }, { t: x.en ? fechaHoraBo(x.en) : 'Sin hora' }, x.dif_pct === null ? { t: 'Sin base', v: null } : { t: `${x.dif_pct > 0 ? '+' : ''}${cifra(x.dif_pct, '%')}`, v: x.dif_pct }, { t: ESTADO_SEMANAL[x.estado] ?? x.estado, tono: x.estado === 'recontar' || x.estado === 'por_aprobar' ? 'atencion' as const : undefined }]) },
    ] }]),
    { titulo: 'Ajustes', nota: oculto ? 'Durante el conteo no se ajusta nada.' : c?.respaldo == null ? 'No se pudo leer si el respaldo de ajustes está prendido.' : c.respaldo ? 'Un ajuste necesita un documento y lo aprueba otra persona.' : 'El control que exige documento y otra persona para aprobar un ajuste existe, pero está apagado. Prenderlo lo decide Gerencia.' },
  ];
}

// ───────── Trazabilidad ─────────
export interface EslabonLote { nivel: number; lote_id: string; codigo: string; producto: string | null; origen: string | null; fecha: string | null; kg: number; para?: string[]; desde?: string[] }
export interface Cadena { lote: { id: string; codigo: string; producto: string | null; origen: string | null; estado: string; fecha: string | null; turno_id: string | null }; atras: EslabonLote[]; recepciones: { lote: string; fecha: string; proveedor: string | null; guia: string | null; placa: string | null; neto_kg: number | null }[]; sin_origen: { codigo: string; origen: string | null }[]; adelante: EslabonLote[]; despachos: { lote: string; fecha: string; mision: string | null; cliente: string | null; placa: string | null; kg: number; por_texto: boolean }[]; ventas: { lote: string; nota: string; cliente: string | null; fecha: string; kg: number; devuelta: boolean }[] | null }
export interface Busqueda { texto: string; opciones: { id: string; codigo: string; producto: string }[]; cadena: Cadena | null; error: boolean; /** No se pudo buscar por proveedor o cliente. */ parcial?: boolean; /** Lotes que llegaron de un proveedor o salieron a un cliente con ese nombre. */ personas: { nombre: string; que: 'proveedor' | 'cliente'; lotes: { id: string; codigo: string; fecha: string }[] }[] }
const ORIGEN: Record<string, string> = { recepcion: 'Llegó de un proveedor', produccion: 'Se produjo en planta', inventario_inicial: 'Ya estaba al empezar el ERP' };
/** Cómo se sabe cada vínculo: un documento, un turno compartido o nada. */
export const prueba = (origen: string | null, nivel: number): string => (origen === 'recepcion' ? 'Documento de recepción' : origen === 'inventario_inicial' ? 'Origen desconocido: es anterior al ERP' : nivel ? 'Estimado: entraron y salieron en el mismo turno' : 'Registro de planta');
export function seccionesCadena(c: Cadena): Seccion[] {
  const lote = (x: { lote_id: string; codigo: string }): CeldaTabla => ({ t: x.codigo, enlace: `/inicio?vista=inventario&acceso=trazabilidad&lote=${encodeURIComponent(x.codigo)}` }), eslabones = (id: string, titulo: string, xs: EslabonLote[], vacio: string, con: 'para' | 'desde'): Tabla => ({ id, titulo, columnas: [{ t: 'Paso', der: true }, { t: 'Lote' }, { t: 'Producto' }, { t: 'Origen' }, { t: 'Fecha' }, { t: 'Kilos', der: true }, { t: con === 'para' ? 'Fue a' : 'Vino de' }, { t: 'Cómo se sabe' }], vacio, filas: xs.map((x) => [{ t: String(x.nivel), v: x.nivel }, lote(x), { t: x.producto ?? '—' }, { t: ORIGEN[x.origen ?? ''] ?? 'Sin origen' }, { t: x.fecha ? fechaBo(x.fecha) : 'Sin fecha' }, kgCelda(x.kg), { t: x[con]?.join(', ') ?? '—' }, { t: prueba(x.origen, x.nivel) }]) });
  return [
    { titulo: `${c.lote.codigo}, ${c.lote.producto ?? 'sin producto'}`, nota: `${ORIGEN[c.lote.origen ?? ''] ?? 'Sin origen anotado'}${c.lote.fecha ? `, ${fechaBo(c.lote.fecha)}` : ''}.${c.lote.origen === 'produccion' && !c.lote.turno_id ? ' Ningún turno lo respalda.' : ''} Una mezcla une varios lotes con varios: el vínculo dice que se usaron en el mismo turno, no en qué saco terminó cada uno.`, enlace: { t: 'Abrir la ficha del lote', href: `/lotes/${c.lote.id}` } },
    { titulo: 'De dónde viene', tablas: [eslabones('atras', 'Lotes que entraron', c.atras, 'No hay lotes anotados detrás de este.', 'para'), { id: 'recepciones', titulo: 'Recepciones y proveedores', columnas: [{ t: 'Lote' }, { t: 'Fecha' }, { t: 'Proveedor' }, { t: 'Guía' }, { t: 'Neto', der: true }], vacio: 'La cadena no llega a ninguna recepción registrada.', filas: c.recepciones.map((r) => [{ t: r.lote }, { t: fechaBo(r.fecha) }, { t: r.proveedor ?? 'Sin dato', tono: r.proveedor ? undefined : 'atencion' }, { t: r.guia ?? '—' }, kgCelda(r.neto_kg)]) },
      ...(c.sin_origen.length ? [{ id: 'sin-origen', titulo: 'Donde se corta la cadena', columnas: [{ t: 'Lote' }, { t: 'Por qué' }], vacio: '', filas: c.sin_origen.map((x) => [{ t: x.codigo, tono: 'atencion' as const }, { t: x.origen === 'inventario_inicial' ? 'Ya estaba cuando empezó el ERP' : 'Nadie anotó con qué se hizo' }]) }] : [])] },
    { titulo: 'A dónde fue', tablas: [eslabones('adelante', 'Lotes que se hicieron con él', c.adelante, 'Ningún lote posterior.', 'desde'), { id: 'despachos-cadena', titulo: 'Camiones y clientes', columnas: [{ t: 'Lote' }, { t: 'Fecha' }, { t: 'Viaje' }, { t: 'Cliente' }, { t: 'Kilos', der: true }, { t: 'Cómo se sabe' }], vacio: 'No salió en ningún camión registrado.', filas: c.despachos.map((x) => [{ t: x.lote }, { t: fechaBo(x.fecha) }, { t: x.mision ?? '—' }, { t: x.cliente ?? 'Sin dato' }, kgCelda(x.kg), x.por_texto ? { t: 'Código escrito a mano', tono: 'atencion' as const } : { t: 'Lote cargado en el ERP' }]) },
      { id: 'ventas-cadena', titulo: 'Ventas locales', columnas: [{ t: 'Lote' }, { t: 'Fecha' }, { t: 'Nota' }, { t: 'Cliente' }, { t: 'Kilos', der: true }], vacio: c.ventas ? 'Ninguna.' : 'No se pudieron leer.', filas: (c.ventas ?? []).map((x) => [{ t: x.lote }, { t: fechaBo(x.fecha) }, { t: `${x.nota}${x.devuelta ? ', devuelta' : ''}` }, { t: x.cliente ?? 'Sin dato' }, kgCelda(x.kg)]) }] },
  ];
}
const trazabilidad = (d: DatosPanel): Seccion[] => (d.busqueda?.cadena ? seccionesCadena(d.busqueda.cadena) : [{ titulo: 'Trazabilidad', nota: 'Escriba un lote, un proveedor o un cliente para recorrer su cadena en los dos sentidos.' }]);

// ───────── Valoración ─────────
export interface Valorado { familia: string; kg: number; conCosto: number; valor: Map<string, number> }
/** Solo costos aprobados. Lo que no tiene costo queda sin valorizar: no vale cero y no se reemplaza por su precio de venta. Las monedas no se suman. */
export function valorizar(a: DatosAlmacen): Valorado[] {
  const deLote = new Map((a.valor?.lotes ?? []).map((x) => [x.lote_id, x])), deProducto = new Map((a.valor?.productos ?? []).map((x) => [x.producto_id, x])), m = new Map<string, Valorado>();
  for (const l of lotesCon(a)) {
    const k = FAMILIA[familia(l)], x = m.get(k) ?? { familia: k, kg: 0, conCosto: 0, valor: new Map() }, c = deLote.get(l.id), p = deProducto.get(l.producto_id); x.kg += l.kg;
    const [moneda, t] = c ? [c.moneda, c.precio_t] : p && l.clase === 'terminado' ? ['USD', p.usd_t] : [null, 0];
    if (moneda && t > 0) { x.conCosto += l.kg; x.valor.set(moneda, (x.valor.get(moneda) ?? 0) + (l.kg / 1000) * t); }
    m.set(k, x);
  }
  return [...m.values()].sort((p, q) => q.kg - p.kg);
}
const EDADES: [string, number, number][] = [['Hasta 7 días', 0, 7], ['8 a 15 días', 8, 15], ['16 a 30 días', 16, 30], ['Más de 30 días', 31, Infinity]];
function valoracion(d: DatosPanel): Seccion[] {
  const a = d.almacen, inv = d.inventario!, v = a?.valor;
  if (!a?.lotes) return [{ titulo: 'Valoración', nota: 'No se pudieron leer los lotes.' }];
  const xs = valorizar(a), kg = suma(xs.map((x) => x.kg)), con = suma(xs.map((x) => x.conCosto)), base = { id: 'valorizado', nombre: 'Existencia con costo aprobado', unidad: '%' as const, certeza: 'calculado' as const, alcance: 'Kilos con un costo aprobado, sobre todos los kilos en planta', fuente: 'Compras y costos aprobados', corte: `Al ${fechaHoraBo(inv.leido)}` }, monedas = [...new Set(xs.flatMap((x) => [...x.valor.keys()]))].sort();
  const pend = (t: string, que: string): CeldaTabla[] => [{ t }, { t: 'Sin base', v: null, tono: 'atencion' }, { t: que }], kgs = lotesCon(a);
  return [
    { titulo: 'Valor en libros', nota: !v ? 'Su cargo no ve costos o no se pudieron leer.' : 'Parcial: es el valor de lo que tiene costo aprobado, no el del inventario.', indicadores: [v?.lotes && v.productos ? { ...base, valor: kg ? (con / kg) * 100 : 0, nota: `${cifra(con, 'kg')} de ${cifra(kg, 'kg')}.`, tono: con < kg * 0.5 ? 'alerta' : con < kg ? 'atencion' : 'bien' } : sinCifra(base, v ? 'lectura' : 'acceso', 'Sin costos no se valoriza.')],
      tablas: v ? [{ id: 'valor', titulo: 'Por categoría', nota: 'La soya usa el precio aprobado de su compra. El terminado, el último costo industrial aprobado. Bolivianos y dólares van aparte.', columnas: [{ t: 'Categoría' }, { t: 'Kilos', der: true }, { t: 'Con costo', der: true }, { t: 'Sin valorizar', der: true }, ...monedas.map((m) => ({ t: m === 'BOB' ? 'Valor en Bs' : `Valor en ${m}`, der: true }))], vacio: 'Sin existencias.', enlace: { t: 'Abrir costos por mes', href: '/precios/costo-cierre' }, filas: xs.map((x) => [{ t: x.familia }, kgCelda(x.kg), x.conCosto ? kgCelda(x.conCosto) : { t: 'Ninguno', v: null }, { ...kgCelda(x.kg - x.conCosto), tono: x.kg - x.conCosto > 0 ? 'atencion' as const : undefined }, ...monedas.map((m): CeldaTabla => { const y = x.valor.get(m); return y ? { t: cifra(y, m === 'BOB' ? 'BOB' : 'USD'), v: Math.round(y * 100) / 100 } : { t: '—', v: null }; })]) }] : [] },
    { titulo: 'Tiempo en planta', tablas: [{ id: 'antiguedad', titulo: 'Kilos por antigüedad', nota: 'Desde la fecha del lote. Para la materia prima es la de recepción.', columnas: [{ t: 'Edad' }, ...Object.values(FAMILIA).slice(0, 4).map((t) => ({ t, der: true }))], vacio: 'Sin existencias.', filas: EDADES.map(([t, de, a2]) => [{ t }, ...(['materia_prima', 'aditivo', 'terminado', 'subproducto'] as const).map((f): CeldaTabla => { const y = suma(kgs.filter((l) => familia(l) === f && dias(l.fecha, d.hoy) >= de && dias(l.fecha, d.hoy) <= a2).map((l) => l.kg)); return y ? { ...kgCelda(y), tono: de > 30 ? 'atencion' : undefined } : { t: '—', v: null }; })]) }] },
    { titulo: 'Indicadores que todavía no tienen base', nota: 'El módulo de costos y rentabilidad de Finanzas (F8) no está hecho. Cuando publique el costo por lote, esta vista lo lee: no lo vuelve a calcular.', tablas: [{ id: 'valor-pendiente', titulo: 'Qué falta', columnas: [{ t: 'Indicador' }, { t: 'Hoy', der: true }, { t: 'Qué lo resuelve' }], vacio: '', filas: [pend('Rotación y días de inventario', 'Costo de lo vendido y saldo valorizado de cada mes'), pend('Capital inmovilizado', 'Costo aprobado de todos los lotes'), pend('Costo de almacenamiento', 'Un costo por tonelada y día aprobado por Gerencia'), pend('Diferencias valorizadas', 'Un conteo cerrado y el costo del lote'), pend('Margen', 'Costo de lo vendido, no de lo producido')] }] },
  ];
}

// ───────── Confianza ─────────
export interface Dimension { nombre: string; peso: number; conformes: number | null; exigibles: number | null; que: string; responsable: string }
/** Los pesos son una propuesta de Gerencia por calibrar. Cada dimensión muestra casos conformes sobre exigibles; no se calcula una nota general. */
export function dimensiones(d: DatosPanel): Dimension[] {
  const a = d.almacen, inv = d.inventario!, us = a?.lotes ? ubicaciones(a, inv).filter((u) => u.kg > 0) : null, pt = a?.lotes ? lotesCon(a).filter((l) => l.clase === 'terminado') : null, lib = pt?.filter((l) => l.estado === 'liberado') ?? null, cal = a?.calidad, sem = a?.conteo?.semanal ?? null, cz = a?.conteo?.cierres ?? null;
  return [
    { nombre: 'Cobertura física', peso: 25, conformes: us && us.filter((u) => u.evidencia.valida).length, exigibles: us && us.length, que: 'Ubicaciones con saldo medidas en los últimos 7 días y sin movimientos después', responsable: 'Inventarios' }, { nombre: 'Exactitud', peso: 25, conformes: sem && sem.filter((x) => x.estado === 'ok').length, exigibles: sem && sem.length, que: 'Conteos semanales dentro de la tolerancia cargada', responsable: 'Inventarios' },
    { nombre: 'Trazabilidad', peso: 15, conformes: pt && pt.filter((l) => l.turno || l.deLote).length, exigibles: pt && pt.length, que: 'Lotes terminados con saldo y con su turno o su lote de origen', responsable: 'Producción' }, { nombre: 'Calidad', peso: 15, conformes: lib && cal ? lib.filter((l) => cal.analisis.get(l.id)?.n).length : null, exigibles: lib && cal ? lib.length : null, que: 'Lotes liberados con saldo que tienen algún análisis cargado', responsable: 'Calidad' },
    { nombre: 'Disciplina', peso: 10, conformes: cz && cz.filter((c) => c.registrado_en && Date.parse(c.registrado_en) <= Date.parse(`${c.fecha}T16:00:00Z`) + DIA).length, exigibles: cz && cz.length, que: 'Cierres del día hechos antes de las 12:00 del día siguiente', responsable: 'Producción' }, { nombre: 'Conciliación', peso: 10, conformes: null, exigibles: null, que: 'Diferencias explicadas con su documento. Empieza con el primer inventario', responsable: 'Administración' },
  ];
}
function confianza(d: DatosPanel): Seccion[] {
  const inv = d.inventario!, ds = dimensiones(d), c = inv.confiabilidad, crit = c?.controles.filter((x) => x.nivel === 'bloqueo' && x.casos > 0) ?? [];
  return [
    { titulo: crit.length ? `Hay ${crit.length} ${crit.length === 1 ? 'control que bloquea' : 'controles que bloquean'}` : 'Controles', nota: crit.length ? 'Se resuelven antes que cualquier promedio: una buena cifra general no los tapa.' : undefined, indicadores: [indicadorCobertura(inv)], tablas: c ? [tablaControles(c, false)] : [] },
    { titulo: 'Índice propuesto, sin calificación', nota: 'Los pesos y la escala 98, 95, 90 y 80 son la propuesta del diseño. Se validan después del primer inventario: hasta entonces no hay una nota general, y nunca es una evaluación del personal.', tablas: [{ id: 'indice', titulo: 'Casos conformes sobre casos exigibles', columnas: [{ t: 'Dimensión' }, { t: 'Peso propuesto', der: true }, { t: 'Conformes', der: true }, { t: 'Qué se cuenta' }, { t: 'A quién le toca' }], vacio: '', filas: ds.map((x) => [{ t: x.nombre }, { t: `${x.peso} %`, v: x.peso }, x.conformes === null || !x.exigibles ? { t: 'Sin base', v: null, tono: 'atencion' } : { t: `${x.conformes} de ${x.exigibles}`, v: null }, { t: x.que }, { t: x.responsable }]) }] },
  ];
}

// ───────── Todo junto ─────────
export interface OpcionesInv { filtro?: FiltroPT; lugar?: string; ir?: (a: AccesoInv) => string }
const irBase = (a: AccesoInv) => `/inicio?vista=inventario${a === 'resumen' ? '' : `&acceso=${a}`}`;
export function seccionesInv(acceso: AccesoInv, d: DatosPanel, o: OpcionesInv = {}): Seccion[] {
  const inv = d.inventario;
  if (!inv) return [{ titulo: 'Inventario y Calidad', nota: 'No se pudo leer esta información. Vuelva a cargar la página.' }];
  const oc = saldosOcultos(inv);
  // A ciegas solo queda lo que no permite deducir un saldo: la preparación del conteo y los controles sin kilos.
  if (oc) return acceso === 'conteo' ? conteo(d, null) : [{ titulo: oc.falta === 'conteo' ? 'Saldos ocultos por el conteo físico' : 'Saldos sin mostrar', nota: `${oc.nota} ${oc.falta === 'conteo' ? CIEGO_INV : ''}`.trim() }];
  const a = d.almacen, curso = cursoInv(d), cap = capacidadInv(d), l = lineaHarina(d), r = ritmoHarina(l);
  switch (acceso) {
    case 'materiales': return [{ titulo: 'Autonomía', tablas: [tablaMateriales(a ? materiales(a, inv, d.hoy) : [], !!a?.lotes), ...(inv.materias ? [tablaMaterias(inv.materias)] : [])] }, { titulo: 'Dónde está', tablas: a?.lotes ? [tablaUbicaciones(ubicaciones(a, inv).filter((u) => u.sector === 'materia' || u.sector === 'ingredientes' || u.sector === 'otros')), tablaLotesMaterial(a)] : [] }, { titulo: 'Lo que falta registrar', tablas: [tablaSinRegistro()] }];
    case 'terminados': return [{ titulo: 'Producto terminado', indicadores: [indicadorTerminado(inv)], tablas: a ? [tablaTerminados(a, inv, d.hoy, o.filtro, o.lugar)] : [] }];
    case 'silos': return [{ titulo: 'Capacidad y llenado', nota: 'El espacio en libros es geométrico: no dice a qué silo se puede descargar. El exceso de un silo no se descuenta de otro.', tablas: [...(cap ? [tablaCapacidad(cap)] : []), tablaRitmos(r.ritmo, r.nominal)] }, { titulo: 'Todas las ubicaciones', tablas: a?.lotes ? [tablaUbicaciones(ubicaciones(a, inv))] : [], nota: a?.lotes ? undefined : 'No se pudieron leer los lotes.' }];
    case 'calidad': return calidad(d); case 'compromisos': return compromisos(d); case 'conteo': return conteo(d, resumenInv(d)); case 'trazabilidad': return trazabilidad(d); case 'valoracion': return valoracion(d); case 'confianza': return confianza(d);
    default: { const v = resumenInv(d); return [{ titulo: 'Inventario de la planta', indicadores: indicadoresInv(d, v), tablas: [tablaAsuntos(asuntosInv(d, o.ir ?? irBase, v)), ...(v ? tablasResumen(v) : []), ...(a?.lotes ? [tablaSaldos(saldos(a, inv, curso), curso)] : [])] }]; }
  }
}
function tablaLotesMaterial(a: DatosAlmacen): Tabla {
  const sitio = new Map(a.sitios.map((s) => [s.id, s.codigo])), ls = lotesCon(a).filter((l) => l.clase !== 'terminado');
  return { id: 'lotes-material', titulo: 'Materiales y subproductos, lote por lote', plegada: true, columnas: [{ t: 'Lote' }, { t: 'Producto' }, { t: 'Ubicación' }, { t: 'Kilos', der: true }, { t: 'Calidad' }, { t: 'Desde' }], vacio: 'Sin saldo.', enlace: { t: 'Abrir materia prima', href: '/produccion/materia-prima' }, filas: ls.sort((p, q) => p.producto.localeCompare(q.producto, 'es') || p.fecha.localeCompare(q.fecha)).map((l) => [{ t: l.codigo, enlace: `/lotes/${l.id}` }, { t: l.producto }, { t: (l.silo_id && sitio.get(l.silo_id)) || l.nave || 'Sin ubicación' }, kgCelda(l.kg), celdaCalidad(estadoCalidad(l)), { t: fechaBo(l.fecha) }]) };
}
/** Para el Excel y el PDF: los accesos, uno detrás de otro. La trazabilidad es una búsqueda: no va. A ciegas queda una sola explicación. */
export function seccionesInvTodas(d: DatosPanel): Seccion[] {
  if (!d.inventario || saldosOcultos(d.inventario)) return [...seccionesInv('resumen', d), ...(d.inventario ? seccionesInv('conteo', d) : [])];
  return ACCESOS_INV.filter((a) => a.id !== 'trazabilidad').flatMap((a) => seccionesInv(a.id, d).map((s) => ({ ...s, titulo: a.id === 'resumen' || s.titulo.toLowerCase().includes(a.texto.toLowerCase()) ? s.titulo : `${a.texto}: ${s.titulo.charAt(0).toLowerCase()}${s.titulo.slice(1)}` })));
}
