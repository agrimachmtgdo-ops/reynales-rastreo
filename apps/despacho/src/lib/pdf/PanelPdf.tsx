import 'server-only';
import type { ReactElement } from 'react';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import { tablaDeGrafico, type Capitulo } from '@/lib/panel/informe';
import { etiqueta, textoPartes, textoValor, type Indicador, type Tabla } from '@/lib/panel/modelo';
import { marcaPdf } from './marca';

/** PDF carta horizontal del panel gerencial: las secciones de la pantalla, sin volver a calcular. */
Font.registerHyphenationCallback((palabra) => [palabra]);

const C = { verde: '#086648', oscuro: '#075640', dorado: '#cf9a1f', gris: '#526b65', borde: '#dde6e3', texto: '#1e3532', claro: '#f2f6f5', rojo: '#a3261b' };
const s = StyleSheet.create({
  pagina: { paddingTop: 26, paddingBottom: 40, paddingHorizontal: 28, fontFamily: 'Helvetica', fontSize: 8, color: C.texto, lineHeight: 1.3 },
  cabeza: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', paddingBottom: 6, borderBottomWidth: 2, borderBottomColor: C.dorado, marginBottom: 6 },
  logo: { width: 105, height: 33, objectFit: 'contain' },
  h1: { fontFamily: 'Helvetica-Bold', fontSize: 14, textAlign: 'right', lineHeight: 1.2 },
  linea: { fontSize: 7.5, color: C.gris },
  capitulo: { fontFamily: 'Helvetica-Bold', fontSize: 12, color: C.oscuro, marginTop: 8, marginBottom: 4 },
  h2: { fontFamily: 'Helvetica-Bold', fontSize: 9.5, color: C.oscuro, marginTop: 6, marginBottom: 3 },
  tarjetas: { flexDirection: 'row', flexWrap: 'wrap', gap: 5, marginBottom: 4 },
  tarjeta: { width: 180, borderWidth: 1, borderColor: C.borde, borderRadius: 3, padding: 6 },
  rotulo: { fontSize: 7.5, color: C.gris, fontFamily: 'Helvetica-Bold' },
  valor: { fontSize: 12, fontFamily: 'Helvetica-Bold', marginVertical: 2, lineHeight: 1.15 },
  // Medido desde arriba, como en el contrato: con `bottom` y el número de hoja, algunos largos de página hacían fallar el PDF entero.
  pie: { position: 'absolute', left: 28, right: 28, top: 578, flexDirection: 'row', justifyContent: 'space-between', paddingTop: 4, borderTopWidth: 1, borderTopColor: C.borde, fontSize: 7, color: C.gris },
  tabla: { borderWidth: 1, borderColor: C.borde, marginBottom: 4 },
  cab: { flexDirection: 'row', backgroundColor: C.claro },
  fila: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde },
  th: { flex: 1, fontFamily: 'Helvetica-Bold', fontSize: 7, padding: 3, color: C.oscuro },
  td: { flex: 1, fontSize: 7.2, padding: 3 },
  der: { textAlign: 'right' }, alerta: { color: C.rojo },
});
const MAX_FILAS = 40;
/** Helvetica no tiene el signo menos ni las flechas: sin esto una resta sale sin signo. */
const pdf = (t: string) => t.replace(/−/g, '-').replace(/[▲▼] /g, '');

const Cifra = ({ i }: { i: Indicador }) => (
  <View style={s.tarjeta} wrap={false}>
    <Text style={s.rotulo}>{i.nombre}</Text><Text style={i.valor === null ? [s.valor, { fontSize: 9.5 }] : s.valor}>{pdf(textoValor(i))}</Text>
    {[i.ademas, etiqueta(i), textoPartes(i), i.meta, i.comparacion, i.nota, [i.alcance, i.fuente, i.corte].filter(Boolean).join(' · ')].filter(Boolean).map((t, k) => <Text key={k} style={s.linea}>{pdf(t!)}</Text>)}
  </View>
);
const Cuadro = ({ t }: { t: Tabla }) => (
  <View>
    <Text style={s.h2}>{t.titulo}</Text>{t.nota ? <Text style={[s.linea, { marginBottom: 3 }]}>{t.nota}</Text> : null}
    {t.filas.length === 0 ? <Text style={s.linea}>{t.vacio}</Text> : (
      <View style={s.tabla}>
        <View style={s.cab} fixed>{t.columnas.map((c) => <Text key={c.t} style={c.der ? [s.th, s.der] : s.th}>{c.t}</Text>)}</View>
        {t.filas.slice(0, MAX_FILAS).map((f, i) => <View key={i} style={s.fila} wrap={false}>{f.map((c, k) => <Text key={k} style={[s.td, ...(t.columnas[k]?.der ? [s.der] : []), ...(c.tono === 'alerta' ? [s.alerta] : [])]}>{pdf(c.t)}</Text>)}</View>)}
      </View>
    )}
    {t.filas.length > MAX_FILAS ? <Text style={s.linea}>Se muestran {MAX_FILAS} de {t.filas.length}. El Excel lleva todas.</Text> : null}
  </View>
);

/**
 * Un capítulo largo se arma por tandas. El motor del PDF vuelve a medir todo lo que falta en cada hoja: de una sola vez, el informe completo
 * pasaba el límite del servidor y no salía. Cada tanda empieza en hoja nueva; nunca se corta un cuadro para hacerla.
 */
const TANDA = 60;
function tandas(c: Capitulo): ReactElement[][] {
  const r: ReactElement[][] = [[]];
  let peso = 0;
  const poner = (e: ReactElement, filas: number) => { if (peso > 0 && peso + filas > TANDA) { r.push([]); peso = 0; } r.at(-1)!.push(e); peso += filas; };
  for (const x of c.secciones) {
    const cuadros = [...(x.graficos ?? []).map(tablaDeGrafico), ...(x.tablas ?? [])], [primero, ...otros] = cuadros, filas = (t: Tabla | undefined) => (t ? Math.min(t.filas.length, MAX_FILAS) + 3 : 0);
    poner(
      <View key={x.titulo}>
        {x.indicadores?.length ? <Text style={s.h2}>{x.titulo}</Text> : null}{x.nota ? <Text style={[s.linea, { marginBottom: 3 }]}>{x.nota}</Text> : null}
        {x.indicadores?.length ? <View style={s.tarjetas}>{x.indicadores.map((i) => <Cifra key={i.id} i={i} />)}</View> : null}
        {primero ? <Cuadro t={primero} /> : null}
      </View>, Math.ceil((x.indicadores?.length ?? 0) / 4) * 5 + filas(primero));
    for (const t of otros) poner(<Cuadro key={`${x.titulo}-${t.id}`} t={t} />, filas(t));
  }
  return r;
}

export async function pdfPanel(d: { capitulos: Capitulo[]; cabecera: string[]; autor: string; emitido: string }): Promise<Buffer> {
  const m = await marcaPdf();
  return renderToBuffer(
    <Document title={d.cabecera[0]} author={d.autor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      {d.capitulos.flatMap((c, n) => tandas(c).map((ps, k) => (
      <Page key={`${c.id}-${k}`} size="LETTER" orientation="landscape" style={s.pagina}>
        <View style={s.cabeza} fixed>
          {/* eslint-disable-next-line jsx-a11y/alt-text */}
          {m.logo ? <Image style={s.logo} src={m.logo} /> : <Text>{m.nombre}</Text>}
          <Text style={s.h1}>{d.cabecera[0]}</Text>
        </View>
        {n + k === 0 ? d.cabecera.slice(1).map((l) => <Text key={l} style={s.linea}>{l}</Text>) : null}
        {k === 0 ? <Text style={s.capitulo}>{c.titulo}</Text> : null}
        {ps}
        <View style={s.pie} fixed><Text>Centro de control gerencial · {d.emitido} · {d.autor}</Text><Text render={({ pageNumber, totalPages }) => `Hoja ${pageNumber} de ${totalPages}`} /></View>
      </Page>
      )))}
    </Document>,
  );
}
