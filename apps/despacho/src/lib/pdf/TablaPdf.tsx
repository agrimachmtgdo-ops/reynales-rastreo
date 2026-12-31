import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import { marcaPdf } from './marca';

/** Documento de Almacenes en carta apaisada: encabezado de la empresa, una o más tablas y numeración. Mismo aspecto que el Kardex de lotes. */
Font.registerHyphenationCallback((palabra) => [palabra]);
const C = { dorado: '#e2a900', verdeOscuro: '#007a33', gris: '#5f6b66', borde: '#dfe5e2', texto: '#1a2420', claro: '#f4f6f5', verdeClaro: '#e3f4e9' };
const s = StyleSheet.create({
  pagina: { paddingTop: 28, paddingBottom: 44, paddingHorizontal: 30, fontFamily: 'Helvetica', fontSize: 8, color: C.texto, lineHeight: 1.3 },
  cabeza: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', paddingBottom: 8, borderBottomWidth: 2, borderBottomColor: C.dorado, marginBottom: 8 },
  logo: { width: 110, height: 35, objectFit: 'contain' }, titulo: { alignItems: 'flex-end' }, h1: { fontFamily: 'Helvetica-Bold', fontSize: 14 }, sub: { fontSize: 7.5, color: C.gris, marginTop: 2 },
  filtros: { backgroundColor: C.claro, borderRadius: 3, paddingVertical: 5, paddingHorizontal: 8, marginBottom: 8, fontSize: 7.5, color: C.gris }, h2: { fontFamily: 'Helvetica-Bold', fontSize: 9.5, color: C.verdeOscuro, marginTop: 4, marginBottom: 4 },
  tabla: { borderWidth: 1, borderColor: C.borde, marginBottom: 8 }, filaCabeza: { flexDirection: 'row', backgroundColor: C.verdeClaro }, th: { fontFamily: 'Helvetica-Bold', color: C.verdeOscuro, fontSize: 7, paddingVertical: 3, paddingHorizontal: 4 },
  fila: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde }, td: { paddingVertical: 3, paddingHorizontal: 4, fontSize: 7.4 }, der: { textAlign: 'right' }, fuerte: { fontFamily: 'Helvetica-Bold', backgroundColor: C.claro },
  firmas: { flexDirection: 'row', gap: 40, marginTop: 34 }, firma: { flex: 1, borderTopWidth: 1, borderTopColor: C.gris, paddingTop: 4, textAlign: 'center', color: C.gris },
  pie: { position: 'absolute', left: 30, right: 30, bottom: 20, flexDirection: 'row', justifyContent: 'space-between', paddingTop: 4, borderTopWidth: 1, borderTopColor: C.borde, fontSize: 7, color: C.gris },
});
/** Helvetica no trae «−» ni flechas. */
const t = (x: string | number | null) => (x == null ? '' : typeof x === 'number' ? x.toLocaleString('es-BO', { maximumFractionDigits: 3 }) : x.replace(/−/g, '-').replace(/→/g, 'a'));
export interface TablaPdf { titulo?: string; columnas: { t: string; w?: number; der?: boolean }[]; filas: { celdas: (string | number | null)[]; fuerte?: boolean }[] }

export async function pdfTablas(d: { titulo: string; subtitulo: string; lineas: string[]; autor: string; emitido: string; tablas: TablaPdf[]; firmas?: string[] }): Promise<Buffer> {
  const m = await marcaPdf();
  return renderToBuffer(<Document title={d.titulo} author={d.autor} creator="Panel Reynales" producer="Panel Reynales" language="es"><Page size="LETTER" orientation="landscape" style={s.pagina}>
    <View style={s.cabeza} fixed>
      {/* eslint-disable-next-line jsx-a11y/alt-text */}
      {m.logo ? <Image style={s.logo} src={m.logo} /> : null}
      <View style={s.titulo}><Text style={s.h1}>{t(d.titulo)}</Text><Text style={s.sub}>{t(`${m.nombre} · ${d.subtitulo}`)}</Text></View></View>
    <View style={s.filtros}>{[...d.lineas, `Emitido ${d.emitido} por ${d.autor}`].map((x, i) => <Text key={i}>{t(x)}</Text>)}</View>
    {d.tablas.map((q, k) => { const est = (i: number) => { const c = q.columnas[i]!; return [c.w ? { width: c.w } : { flex: 1 }, c.der ? s.der : {}]; }; return (<View key={k}>
      {q.titulo && <Text style={s.h2}>{t(q.titulo)}</Text>}
      <View style={s.tabla}><View style={s.filaCabeza} fixed>{q.columnas.map((c, i) => <Text key={i} style={[s.th, ...est(i)]}>{c.t}</Text>)}</View>
        {q.filas.map((f, j) => <View key={j} style={[s.fila, f.fuerte ? s.fuerte : {}]} wrap={false}>{f.celdas.map((c, i) => <Text key={i} style={[s.td, ...est(i)]}>{t(c)}</Text>)}</View>)}</View></View>); })}
    {d.firmas && <View style={s.firmas} wrap={false}>{d.firmas.map((f) => <Text key={f} style={s.firma}>{f}</Text>)}</View>}
    <View style={s.pie} fixed><Text>{t(`${d.titulo} · ${d.emitido}`)}</Text><Text render={({ pageNumber, totalPages }) => `Hoja ${pageNumber} de ${totalPages}`} /></View>
  </Page></Document>);
}
