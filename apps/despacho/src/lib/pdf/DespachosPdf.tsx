import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import { agrupar, camiones, camionesFaltantes, diaMes, entero, horaMin, nombreEstado, nombrePais, t1, t2, textoPresentacion, type FilaDespacho, type FiltrosDespacho, type Totales } from '@/lib/despachos';
import { marcaPdf } from './marca';

/** PDF carta (horizontal) de Despachos de planta: logo, filtros, fecha y hora de emisión, autor, cifras, resumen y detalle. Sin costos. */

Font.registerHyphenationCallback((palabra) => [palabra]);

const C = { verde: '#00963f', verdeOscuro: '#007a33', dorado: '#e2a900', gris: '#5f6b66', borde: '#dfe5e2', texto: '#1a2420', claro: '#f4f6f5', verdeClaro: '#e3f4e9', rojo: '#a3261b', rojoClaro: '#fdecea' };
const s = StyleSheet.create({
  pagina: { paddingTop: 26, paddingBottom: 40, paddingHorizontal: 28, fontFamily: 'Helvetica', fontSize: 8, color: C.texto, lineHeight: 1.3 },
  cabeza: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', paddingBottom: 6, borderBottomWidth: 2, borderBottomColor: C.dorado, marginBottom: 8 },
  logo: { width: 105, height: 33, objectFit: 'contain' },
  h1: { fontFamily: 'Helvetica-Bold', fontSize: 14, textAlign: 'right', lineHeight: 1.2, marginBottom: 2 },
  sub: { fontSize: 7.5, color: C.gris, textAlign: 'right', marginTop: 2 },
  filtros: { backgroundColor: C.claro, borderRadius: 3, paddingVertical: 4, paddingHorizontal: 8, marginBottom: 8, fontSize: 7.5, color: C.gris },
  revisar: { backgroundColor: C.rojoClaro, borderRadius: 3, paddingVertical: 4, paddingHorizontal: 8, marginBottom: 8, fontSize: 7.5, color: C.rojo },
  cifras: { flexDirection: 'row', gap: 6, marginBottom: 8 },
  cifra: { flex: 1, borderWidth: 1, borderColor: C.borde, borderTopWidth: 3, borderTopColor: C.verde, borderRadius: 3, padding: 6 },
  rotulo: { fontSize: 7, color: C.gris, fontFamily: 'Helvetica-Bold' },
  valor: { fontSize: 13, fontFamily: 'Helvetica-Bold', marginTop: 3, marginBottom: 3, lineHeight: 1.15 },
  pieCifra: { fontSize: 6.8, color: C.gris },
  h2: { fontFamily: 'Helvetica-Bold', fontSize: 9.5, color: C.verdeOscuro, marginTop: 4, marginBottom: 4 },
  tabla: { borderWidth: 1, borderColor: C.borde, marginBottom: 6 },
  filaCabeza: { flexDirection: 'row', backgroundColor: C.verdeClaro },
  th: { fontFamily: 'Helvetica-Bold', color: C.verdeOscuro, fontSize: 7, paddingVertical: 3, paddingHorizontal: 3 },
  fila: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde },
  td: { paddingVertical: 2.5, paddingHorizontal: 3, fontSize: 7.2 },
  gris: { color: '#6b6b6b' },
  rojo: { color: C.rojo },
  filaPie: { flexDirection: 'row', borderTopWidth: 1.5, borderTopColor: C.verde, backgroundColor: C.verdeClaro },
  tf: { fontFamily: 'Helvetica-Bold', paddingVertical: 3, paddingHorizontal: 3, fontSize: 7.4, color: C.verdeOscuro },
  der: { textAlign: 'right' },
  nota: { fontSize: 7, color: C.gris, marginBottom: 6 },
  pie: { position: 'absolute', left: 28, right: 28, bottom: 18, flexDirection: 'row', justifyContent: 'space-between', paddingTop: 4, borderTopWidth: 1, borderTopColor: C.borde, fontSize: 7, color: C.gris },
});

type Col = { t: string; w?: number; der?: boolean };
const est = (c: Col) => [c.w ? { width: c.w } : { flex: 1 }, c.der ? s.der : {}];

const COLS: Col[] = [
  { t: 'Salida', w: 50 }, { t: 'Misión · pedido', w: 78 }, { t: 'Cliente · destino', w: 150 }, { t: 'Producto · lote' }, { t: 'Sacos', w: 40, der: true },
  { t: 'Neto (t)', w: 62, der: true }, { t: 'Placa · transportista', w: 110 }, { t: 'Estado', w: 70 },
];

function filasDe(x: FilaDespacho): { celdas: string[]; gris: boolean }[] {
  const lineas = [...x.lineas.filter((l) => l.suma), ...x.lineas.filter((l) => !l.suma)];
  return lineas.map((l, i) => {
    const sacos = textoPresentacion(l.presentacion) === 'sacos' && l.unidades != null ? entero(l.unidades) : '-';
    const prod = `${l.producto}${textoPresentacion(l.presentacion) ? ` · ${textoPresentacion(l.presentacion)}` : ''}${l.lote ? ` · lote ${l.lote}` : ''}${l.suma ? '' : ' · no suma al total'}`;
    const neto = l.suma ? `${t2(l.toneladas)}${x.pesado ? '' : ' (previsto, sin ticket)'}` : `(${t2(l.toneladas)})`;
    const estado = x.diasFrontera != null && x.diasFrontera > 2 ? `En frontera · ${Math.floor(x.diasFrontera)} días` : nombreEstado(x.estado);
    if (i > 0) return { celdas: ['', '', 'Mismo camión', prod, l.suma ? sacos : sacos === '-' ? '-' : `(${sacos})`, neto, '', ''], gris: !l.suma };
    return {
      celdas: [
        `${diaMes(x.salida)} ${horaMin(x.salida)}`,
        `${x.mision}${x.pedido ? `\n${x.pedido}${x.orden_compra ? ` · OC ${x.orden_compra}` : ''}` : ''}`,
        `${x.cliente}\n${x.destino}${x.pais ? ` (${nombrePais(x.pais)})` : ''}${x.incoterm ? ` · ${x.incoterm}` : ''}${x.transbordo ? ' · transbordo' : ''}`,
        prod, sacos, neto, `${x.placa ?? '-'}\n${x.transportista ?? '-'}`, estado,
      ],
      gris: !l.suma,
    };
  });
}

export async function pdfDespachos(d: { f: FiltrosDespacho; filas: FilaDespacho[]; t: Totales; programado: number; filtros: string; autor: string; emitido: string }): Promise<Buffer> {
  const m = await marcaPdf();
  const { t } = d;
  const faltan = camionesFaltantes(t.toneladas, d.programado);
  const revisar = d.filas.filter((x) => x.revisar.length);
  return renderToBuffer(
    <Document title="Despachos de planta" author={d.autor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" orientation="landscape" style={s.pagina}>
        <View style={s.cabeza} fixed>
          {/* eslint-disable-next-line jsx-a11y/alt-text */}
          {m.logo ? <Image style={s.logo} src={m.logo} /> : null}
          <View>
            <Text style={s.h1}>Despachos de planta</Text>
            <Text style={s.sub}>{m.nombre} · camiones que salieron de planta · toneladas de balanza</Text>
          </View>
        </View>
        <Text style={s.filtros}>{d.filtros} · Emitido {d.emitido} por {d.autor}</Text>
        {revisar.length > 0 && (
          <Text style={s.revisar}>Para revisar: {revisar.map((x) => `${x.mision} ${x.revisar.join(' y ')}`).join(' · ')}</Text>
        )}
        <View style={s.cifras}>
          <View style={s.cifra}><Text style={s.rotulo}>DESPACHADO</Text><Text style={s.valor}>{t1(t.toneladas)} t</Text>
            <Text style={s.pieCifra}>{t1(t.pesadas)} t pesadas + {t1(t.previstas)} t previstas ({t.sinTicket} sin ticket)</Text></View>
          <View style={s.cifra}><Text style={s.rotulo}>CONTRA LO PROGRAMADO</Text><Text style={s.valor}>{d.programado > 0 ? `${Math.round((100 * t.toneladas) / d.programado)} %` : '-'}</Text>
            <Text style={s.pieCifra}>{d.programado > 0 ? `${t1(t.toneladas)} de ${t1(d.programado)} t programadas${faltan ? ` · ${faltan === 1 ? 'faltó' : 'faltaron'} ${camiones(faltan)}` : ''}` : 'Sin envíos programados en estas fechas'}</Text></View>
          <View style={s.cifra}><Text style={s.rotulo}>CAMIONES DESPACHADOS</Text><Text style={s.valor}>{t.camiones}</Text>
            <Text style={s.pieCifra}>{t.porDestino.slice(0, 3).map((x) => `${x.camiones} a ${x.destino}`).join(' · ')}</Text></View>
          <View style={s.cifra}><Text style={s.rotulo}>CLIENTES Y DESTINOS</Text><Text style={s.valor}>{t.clientes} cliente{t.clientes === 1 ? '' : 's'}</Text>
            <Text style={s.pieCifra}>{t.destinos} destino{t.destinos === 1 ? '' : 's'}{t.porPais.map((x) => ` · ${x.pais} ${t1(x.toneladas)} t`).join('')}</Text></View>
        </View>
        {t.fuera.length > 0 && (
          <Text style={s.nota}>Fuera del filtro y sin sumar: {t.fuera.map((x) => `${t1(x.toneladas)} t de ${x.producto.toLowerCase()} (${x.misiones.length > 4 ? `${x.misiones.slice(0, 4).join(', ')} y ${x.misiones.length - 4} más` : x.misiones.join(', ')})`).join('; ')}.</Text>
        )}
        <Text style={s.h2}>Resumen por producto</Text>
        <View style={s.tabla}>
          <View style={s.filaCabeza}>{[{ t: 'Producto' }, { t: 'Camiones', w: 60, der: true }, { t: 'Sacos', w: 60, der: true }, { t: 'Granel (t)', w: 60, der: true }, { t: 'Toneladas', w: 70, der: true }].map((c, i) => <Text key={i} style={[s.th, ...est(c)]}>{c.t}</Text>)}</View>
          {agrupar(d.filas, 'producto').map((g) => (
            <View key={g.clave} style={s.fila} wrap={false}>
              {[{ t: g.nombre }, { t: String(g.camiones), w: 60, der: true }, { t: entero(g.sacos), w: 60, der: true }, { t: t1(g.granelT), w: 60, der: true }, { t: t1(g.toneladas), w: 70, der: true }]
                .map((c, i) => <Text key={i} style={[s.td, ...est(c)]}>{c.t}</Text>)}
            </View>
          ))}
        </View>
        <Text style={s.h2}>Detalle por camión ({d.filas.length})</Text>
        <View style={s.tabla}>
          <View style={s.filaCabeza} fixed>{COLS.map((c, i) => <Text key={i} style={[s.th, ...est(c)]}>{c.t}</Text>)}</View>
          {d.filas.flatMap((x) => filasDe(x).map((f, k) => (
            <View key={`${x.id}-${k}`} style={s.fila} wrap={false}>
              {COLS.map((c, i) => <Text key={i} style={[s.td, ...est(c), f.gris ? s.gris : {}, i === 5 && !x.pesado && !f.gris ? s.rojo : {}]}>{f.celdas[i]}</Text>)}
            </View>
          )))}
          <View style={s.filaPie} wrap={false}>
            {COLS.map((c, i) => <Text key={i} style={[s.tf, ...est(c)]}>{i === 0 ? `Total · ${t.camiones} camiones` : i === 4 ? entero(t.sacos) : i === 5 ? t2(t.toneladas) : ''}</Text>)}
          </View>
        </View>
        <View style={s.pie} fixed>
          <Text>Despachos de planta · {d.emitido} · {d.autor}</Text>
          <Text render={({ pageNumber, totalPages }) => `Hoja ${pageNumber} de ${totalPages}`} />
        </View>
      </Page>
    </Document>,
  );
}
