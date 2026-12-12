import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import { ajustesNetoKg, ingresosKg, salidaNetaKg, type CifrasResumen, type ResultadoResumen } from '@/lib/resumenProductoLotes';
import { marcaPdf } from './marca';

/** Lotes → Resumen por producto en PDF carta apaisado: totales y tabla por producto y calibre. */

Font.registerHyphenationCallback((palabra) => [palabra]);

const C = { dorado: '#e2a900', verde: '#00963f', verdeOscuro: '#007a33', gris: '#5f6b66', borde: '#dfe5e2', texto: '#1a2420', claro: '#f4f6f5', verdeClaro: '#e3f4e9', grupo: '#f3efe6', cafe: '#5a371b', rojo: '#a3261b', oro: '#8a5a00' };

const s = StyleSheet.create({
  pagina: { paddingTop: 28, paddingBottom: 44, paddingHorizontal: 30, fontFamily: 'Helvetica', fontSize: 8, color: C.texto, lineHeight: 1.3 },
  cabeza: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', paddingBottom: 8, borderBottomWidth: 2, borderBottomColor: C.dorado, marginBottom: 8 },
  logo: { width: 110, height: 35, objectFit: 'contain' },
  titulo: { alignItems: 'flex-end' },
  h1: { fontFamily: 'Helvetica-Bold', fontSize: 14 },
  sub: { fontSize: 7.5, color: C.gris, marginTop: 2 },
  filtros: { backgroundColor: C.claro, borderRadius: 3, paddingVertical: 5, paddingHorizontal: 8, marginBottom: 8, fontSize: 7.5, color: C.gris },
  cifras: { flexDirection: 'row', gap: 6, marginBottom: 10 },
  cifra: { flex: 1, borderWidth: 1, borderColor: C.borde, borderTopWidth: 3, borderTopColor: C.verde, borderRadius: 3, padding: 6 },
  rotulo: { fontSize: 7, color: C.gris, fontFamily: 'Helvetica-Bold' },
  valor: { fontSize: 12, fontFamily: 'Helvetica-Bold', marginTop: 3, marginBottom: 2 },
  pieCifra: { fontSize: 6.8, color: C.gris },
  tabla: { borderWidth: 1, borderColor: C.borde, marginBottom: 8 },
  filaCabeza: { flexDirection: 'row', backgroundColor: C.verdeClaro },
  th: { fontFamily: 'Helvetica-Bold', color: C.verdeOscuro, fontSize: 7, paddingVertical: 4, paddingHorizontal: 4 },
  fila: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde },
  filaGrupo: { backgroundColor: C.grupo },
  filaTotal: { backgroundColor: C.verde },
  td: { paddingVertical: 3, paddingHorizontal: 4, fontSize: 7.6 },
  negrita: { fontFamily: 'Helvetica-Bold' },
  cafe: { color: C.cafe, fontFamily: 'Helvetica-Bold' },
  blanco: { color: '#ffffff', fontFamily: 'Helvetica-Bold' },
  chico: { fontSize: 6.3, color: C.gris },
  rojo: { color: C.rojo, fontFamily: 'Helvetica-Bold' },
  der: { textAlign: 'right' },
  nota: { fontSize: 7, color: C.gris, marginTop: 2 },
  pie: { position: 'absolute', left: 30, right: 30, bottom: 20, flexDirection: 'row', justifyContent: 'space-between', paddingTop: 4, borderTopWidth: 1, borderTopColor: C.borde, fontSize: 7, color: C.gris },
});

/** Helvetica no trae «−» (U+2212): se usa el guion. */
const kg = (n: number) => Math.round(n).toLocaleString('es-BO');
const conSigno = (n: number) => (Math.round(n) === 0 ? '0' : `${n > 0 ? '+' : '-'} ${kg(Math.abs(n))}`);
const t = (n: number) => `${(n / 1000).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} t`;

export interface EncabezadoResumen { filtros: string; autor: string; emitido: string }

export async function pdfResumenProducto(e: EncabezadoResumen, r: ResultadoResumen, porCalibre: boolean, comparado: boolean, clase: string): Promise<Buffer> {
  const m = await marcaPdf();
  const cols: { t: string; w?: number }[] = [
    { t: 'Producto · calibre' }, { t: 'Saldo inicial', w: 62 }, { t: '+ Producción', w: 62 }, { t: '+ Inv. inicial', w: 62 },
    ...(r.hayOtrosIngresos ? [{ t: '+ Otros ingresos', w: 62 }] : []),
    { t: '+/- Ajustes', w: 62 }, { t: '- Salidas a clientes', w: 120 },
    ...(r.hayOtrasSalidas ? [{ t: '- Otras salidas', w: 58 }] : []),
    { t: '= Saldo final', w: 92 },
  ];
  const ancho = (i: number) => (cols[i]!.w ? { width: cols[i]!.w } : { flex: 1 });
  const fila = (nombre: string, sub: string, c: CifrasResumen, estilo: 'grupo' | 'calibre' | 'total') => {
    const txt = estilo === 'total' ? s.blanco : estilo === 'grupo' ? s.cafe : {};
    const chico = estilo === 'total' ? { fontSize: 6.3, color: '#e3f4e9' } : s.chico;
    let i = 0;
    const celda = (principal: string, detalle?: string) => {
      const idx = i++;
      return (
        <View key={idx} style={[ancho(idx), s.td, idx > 0 ? { alignItems: 'flex-end' } : estilo === 'calibre' ? { paddingLeft: 16 } : {}]}>
          <Text style={[txt, idx > 0 ? s.der : {}]}>{principal}</Text>
          {detalle ? <Text style={[chico, idx > 0 ? s.der : {}]}>{detalle}</Text> : null}
        </View>
      );
    };
    const neto = ajustesNetoKg(c);
    return (
      <View style={[s.fila, estilo === 'grupo' ? s.filaGrupo : estilo === 'total' ? s.filaTotal : {}]} wrap={false}>
        {celda(nombre, sub)}
        {celda(kg(c.inicialKg))}
        {celda(c.produccionKg ? kg(c.produccionKg) : '-')}
        {celda(c.inventarioInicialKg ? kg(c.inventarioInicialKg) : '-')}
        {r.hayOtrosIngresos ? celda(c.otrosIngresosKg ? kg(c.otrosIngresosKg) : '-') : null}
        {celda(c.ajustes ? conSigno(neto) : '-', c.ajustesMasKg && c.ajustesMenosKg ? `+${kg(c.ajustesMasKg)} / -${kg(c.ajustesMenosKg)}` : undefined)}
        {celda(c.cargadoKg || c.corregidoKg ? conSigno(-salidaNetaKg(c)) : '-', c.cargadoKg || c.corregidoKg ? `cargado ${kg(c.cargadoKg)}${c.corregidoKg ? ` · corregido ${kg(c.corregidoKg)}` : ''}` : undefined)}
        {r.hayOtrasSalidas ? celda(c.otrasSalidasKg ? conSigno(-c.otrasSalidasKg) : '-') : null}
        {celda(`${kg(c.finalKg)} kg`, [c.finalUnidades ? `${kg(c.finalUnidades)} sacos` : '', c.diferenciaKg ? `no cuadra: ${conSigno(c.diferenciaKg)} kg` : ''].filter(Boolean).join(' · ') || undefined)}
      </View>
    );
  };
  const tot = r.total;
  return renderToBuffer(
    <Document title="Resumen por producto" author={e.autor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" orientation="landscape" style={s.pagina}>
        <View style={s.cabeza} fixed>
          {/* eslint-disable-next-line jsx-a11y/alt-text */}
          {m.logo ? <Image style={s.logo} src={m.logo} /> : null}
          <View style={s.titulo}>
            <Text style={s.h1}>Lotes · resumen por producto</Text>
            <Text style={s.sub}>{m.nombre} · ingresos, salidas y saldo · cifras en kg</Text>
          </View>
        </View>
        <Text style={s.filtros}>{e.filtros} · Emitido {e.emitido} por {e.autor}</Text>
        <View style={s.cifras}>
          <View style={s.cifra}><Text style={s.rotulo}>Saldo al inicio</Text><Text style={s.valor}>{t(tot.inicialKg)}</Text><Text style={s.pieCifra}>{kg(tot.inicialKg)} kg</Text></View>
          <View style={s.cifra}><Text style={s.rotulo}>Ingresó</Text><Text style={s.valor}>+ {t(ingresosKg(tot))}</Text><Text style={s.pieCifra}>producción {t(tot.produccionKg)} · inventario inicial {t(tot.inventarioInicialKg)}</Text></View>
          <View style={[s.cifra, { borderTopColor: C.dorado }]}><Text style={s.rotulo}>Salió a clientes</Text><Text style={s.valor}>- {t(salidaNetaKg(tot))}</Text><Text style={s.pieCifra}>cargado {t(tot.cargadoKg)} - corregido {t(tot.corregidoKg)}</Text></View>
          <View style={s.cifra}><Text style={s.rotulo}>Saldo final</Text><Text style={s.valor}>{t(tot.finalKg)}</Text><Text style={s.pieCifra}>{tot.finalUnidades ? `${kg(tot.finalUnidades)} sacos · ` : ''}{tot.lotesConSaldo} lotes · ajustes netos {conSigno(ajustesNetoKg(tot))} kg</Text></View>
        </View>
        <View style={s.tabla}>
          <View style={s.filaCabeza} fixed>{cols.map((c, i) => <Text key={i} style={[s.th, ancho(i), i > 0 ? s.der : {}]}>{c.t}</Text>)}</View>
          {r.grupos.map((g) => (
            <View key={g.id}>
              {fila(g.nombre, g.finalKg === 0 ? 'agotado' : porCalibre && g.filas.length ? `${g.filas.length} calibres` : '', g, 'grupo')}
              {porCalibre && g.filas.map((x) => <View key={x.producto_id}>{fila(x.etiqueta, x.ajustesAltos ? 'ajustes altos' : '', x, 'calibre')}</View>)}
            </View>
          ))}
          {fila(`TOTAL ${clase.toUpperCase()}`, '', tot, 'total')}
        </View>
        <Text style={s.nota}>Saldo inicial + ingresos +/- ajustes - salidas = saldo final. «Corregido» son sacos que se cargaron y luego se bajaron del camión (devoluciones): se restan para que la salida sea lo que de verdad se fue.
          {comparado ? ' El saldo final se comparó con el saldo actual de los lotes.' : ''}</Text>
        <View style={s.pie} fixed>
          <Text>Resumen por producto · {e.emitido}</Text>
          <Text render={({ pageNumber, totalPages }) => `Hoja ${pageNumber} de ${totalPages}`} />
        </View>
      </Page>
    </Document>,
  );
}
