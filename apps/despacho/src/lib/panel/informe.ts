/**
 * Informe del Panel gerencial. El Excel y el PDF recorren las mismas secciones que la pantalla: no vuelven a calcular nada, y por
 * eso sus totales son iguales. Lo que no tiene cifra sale con su motivo y la celda del número queda vacía, nunca en cero.
 */
import type { Hoja } from '../xlsx.ts';
import { FALTA, etiqueta, textoPartes, textoValor, type Decision, type Grafico, type Indicador, type Seccion, type Tabla } from './modelo.ts';
import { textoComparacion, textoTramo, type Periodo } from './periodo.ts';
import { PARTES, VISTAS, secciones, tablaDecisiones, type DatosPanel, type Parte, type Vista } from './vistas.ts';

export interface Capitulo { id: Vista; titulo: string; secciones: Seccion[] }
export const capitulosDe = (v: string): Vista[] => { const una = VISTAS.find((x) => x.id === v); return una ? [una.id] : VISTAS.map((x) => x.id); };
export const partesDe = (vs: Vista[]): Parte[] => [...new Set(vs.flatMap((v) => PARTES[v]))];
/** En el resumen, las decisiones van después de los ocho indicadores: el mismo orden de la pantalla. */
const conDecisiones = (v: Vista, ss: Seccion[], ds: Decision[]) => (v === 'resumen' ? [...ss.slice(0, 1), tablaDecisiones(ds), ...ss.slice(1)] : ss);
export function capitulos(vs: Vista[], d: DatosPanel, ds: Decision[]): Capitulo[] {
  return vs.map((v) => ({ id: v, titulo: VISTAS.find((x) => x.id === v)!.texto, secciones: conDecisiones(v, secciones(v, d), ds) }));
}

const filaIndicador = (cap: string, s: Seccion, i: Indicador) => [cap, s.titulo, i.nombre, i.valor === null ? null : Math.round(i.valor * 100) / 100, i.unidad === 'casos' ? '' : i.unidad, i.valor === null ? textoValor(i) : etiqueta(i), textoPartes(i), i.ademas, i.meta, i.comparacion, i.alcance, i.nota, i.fuente, i.corte];
function hojaTabla(t: Tabla, titulo: string[]): Hoja {
  return { nombre: t.titulo, titulo: [...titulo.slice(0, 1), t.titulo, ...(t.nota ? [t.nota] : []), ...titulo.slice(1)], encabezado: t.columnas.map((c) => c.t),
    filas: t.filas.length ? t.filas.map((f) => f.map((c, k) => (t.columnas[k]?.der && typeof c.v === 'number' ? c.v : c.t))) : [[t.vacio]] };
}
/** Un gráfico, como tabla: para el Excel y el PDF. */
export const tablaDeGrafico = (g: Grafico): Tabla => ({ id: g.id, titulo: g.titulo, nota: g.nota, columnas: [{ t: 'Día' }, { t: `${g.real} (${g.unidad === 'BOB' ? 'Bs' : g.unidad})`, der: true }, ...(g.meta ? [{ t: `${g.meta} (${g.unidad})`, der: true }] : [])], vacio: 'Sin días con registro.',
      filas: g.puntos.map((p) => [{ t: p.etiqueta }, p.real ? { t: String(p.real), v: p.real } : { t: FALTA.registro, v: null }, ...(g.meta ? [p.meta ? { t: String(p.meta), v: p.meta } : { t: 'Sin plan', v: null }] : [])])  });
/** Una hoja con todos los indicadores y una por cada tabla. Los nombres repetidos se numeran. */
export function hojas(cs: Capitulo[], cabecera: string[]): Hoja[] {
  const lista: Hoja[] = [{ nombre: 'Indicadores', titulo: cabecera, encabezado: ['Vista', 'Sección', 'Indicador', 'Valor', 'Unidad', 'Tipo de dato o motivo', 'Cuánto de cada tipo', 'Además', 'Meta o referencia', 'Comparación', 'Alcance', 'Nota', 'Fuente', 'Fecha del dato'],
    filas: cs.flatMap((c) => c.secciones.flatMap((s) => (s.indicadores ?? []).map((i) => filaIndicador(c.titulo, s, i)))) }];
  const vistas = new Set<string>(), nombres = new Set(['indicadores']);
  for (const c of cs) for (const s of c.secciones) {
    const deGraficos = (s.graficos ?? []).map(tablaDeGrafico);
    for (const t of [...deGraficos, ...(s.tablas ?? [])]) {
      if (vistas.has(t.id)) continue;
      vistas.add(t.id);
      const h = hojaTabla(t, cabecera), corto = h.nombre.replace(/:.*$/, '').replace(/[\\/?*[\]]/g, ' ').slice(0, 28).replace(h.nombre.length > 28 ? /\s+\S*$/ : /$^/, '').trim();
      let nombre = corto, k = 2;
      while (nombres.has(nombre.toLowerCase())) nombre = `${corto} ${k++}`;
      nombres.add(nombre.toLowerCase());
      lista.push({ ...h, nombre });
    }
  }
  return lista;
}
export const encabezado = (planta: string, p: Periodo, emitido: string, autor: string) => [`Centro de control gerencial · Planta ${planta}`, `Período: ${textoTramo(p)}. ${textoComparacion(p)}`, `Emitido ${emitido} por ${autor}. Los saldos son los de esa hora.`, 'Lo que falta dice por qué: no se reemplaza por cero.'];
