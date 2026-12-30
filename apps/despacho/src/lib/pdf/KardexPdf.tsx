import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import { nombreMotivo, TIPOS_MOVIMIENTO } from '@/lib/lotesProducidos';
import { cantidadSinSigno, ingresosEgresos, detalleMovimiento, constanciaMovimiento, recorridoMovimiento, esAjuste, esCorreccion, kgTexto, type FilaKardex, type ResumenLoteKardex, type TotalesKardex } from '@/lib/kardexLotes';
import { marcaPdf } from './marca';

/** L2 · Kardex de lotes en PDF carta apaisado: filtros, totales, resumen por lote y movimientos. */

Font.registerHyphenationCallback((palabra) => [palabra]);

const C = { dorado: '#e2a900', verde: '#00963f', verdeOscuro: '#007a33', gris: '#5f6b66', borde: '#dfe5e2', texto: '#1a2420', claro: '#f4f6f5', verdeClaro: '#e3f4e9', oro: '#8a5a00', ambar: '#fffaf0', rojo: '#a3261b' };

const s = StyleSheet.create({
  pagina: { paddingTop: 28, paddingBottom: 44, paddingHorizontal: 30, fontFamily: 'Helvetica', fontSize: 8, color: C.texto, lineHeight: 1.3 },
  cabeza: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', paddingBottom: 8, borderBottomWidth: 2, borderBottomColor: C.dorado, marginBottom: 8 },
  logo: { width: 110, height: 35, objectFit: 'contain' },
  titulo: { alignItems: 'flex-end' },
  h1: { fontFamily: 'Helvetica-Bold', fontSize: 14 },
  sub: { fontSize: 7.5, color: C.gris, marginTop: 2 },
  filtros: { backgroundColor: C.claro, borderRadius: 3, paddingVertical: 5, paddingHorizontal: 8, marginBottom: 8, fontSize: 7.5, color: C.gris },
  cifras: { flexDirection: 'row', gap: 6, marginBottom: 8 },
  cifra: { flex: 1, borderWidth: 1, borderColor: C.borde, borderTopWidth: 3, borderTopColor: C.verde, borderRadius: 3, padding: 6 },
  cifraAjuste: { borderTopColor: C.dorado, backgroundColor: C.ambar },
  rotulo: { fontSize: 7, color: C.gris, fontFamily: 'Helvetica-Bold' },
  valor: { fontSize: 12, fontFamily: 'Helvetica-Bold', marginTop: 3, marginBottom: 2 },
  pieCifra: { fontSize: 6.8, color: C.gris },
  h2: { fontFamily: 'Helvetica-Bold', fontSize: 9.5, color: C.verdeOscuro, marginTop: 4, marginBottom: 4 },
  tabla: { borderWidth: 1, borderColor: C.borde, marginBottom: 8 },
  filaCabeza: { flexDirection: 'row', backgroundColor: C.verdeClaro },
  th: { fontFamily: 'Helvetica-Bold', color: C.verdeOscuro, fontSize: 7, paddingVertical: 3, paddingHorizontal: 4 },
  fila: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde },
  filaAjuste: { backgroundColor: C.ambar },
  td: { paddingVertical: 3, paddingHorizontal: 4, fontSize: 7.4 },
  der: { textAlign: 'right' },
  rojo: { color: C.rojo, fontFamily: 'Helvetica-Bold' },
  oro: { color: C.oro, fontFamily: 'Helvetica-Bold' },
  nota: { fontSize: 7, color: C.gris, marginTop: 4 },
  pie: { position: 'absolute', left: 30, right: 30, bottom: 20, flexDirection: 'row', justifyContent: 'space-between', paddingTop: 4, borderTopWidth: 1, borderTopColor: C.borde, fontSize: 7, color: C.gris },
});

/** Helvetica no trae «−» (U+2212): se usa el guion. */
const t = (x: string) => x.replace(/−/g, '-');
const fechaHora = (iso: string) => new Intl.DateTimeFormat('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' }).format(new Date(iso)).replace(',', '');

export interface EncabezadoKardex { parcial?: boolean; filtros: string; autor: string; emitido: string }

type Col = { t: string; w?: number; der?: boolean };
const est = (c: Col) => [c.w ? { width: c.w } : { flex: 1 }, c.der ? s.der : {}];

export async function pdfKardex(e: EncabezadoKardex, filas: FilaKardex[], tot: TotalesKardex, resumen: ResumenLoteKardex[]): Promise<Buffer> {
  const m = await marcaPdf();
  const colsMov: Col[] = [{ t: 'Registrado', w: 58 }, { t: 'Lote', w: 66 }, { t: 'Producto / calibre', w: 88 }, { t: 'Movimiento', w: 76 }, { t: 'Origen y destino', w: 92 },
    { t: 'Ingreso', w: 56, der: true }, { t: 'Egreso', w: 56, der: true }, { t: 'Saldo del lote', w: 62, der: true }, { t: 'Detalle / motivo' }, { t: 'Registró', w: 64 }];
  const ie = ingresosEgresos(filas.map((x) => x.m));
  const colsRes: Col[] = [{ t: 'Lote', w: 80 }, { t: 'Producto / calibre' }, { t: 'Saldo inicial', w: 70, der: true }, { t: 'Entradas', w: 70, der: true },
    { t: 'Salidas', w: 70, der: true }, { t: 'Ajustes', w: 70, der: true }, { t: 'Saldo final', w: 70, der: true }];
  const b = tot.base;
  return renderToBuffer(
    <Document title="Kardex de lotes" author={e.autor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" orientation="landscape" style={s.pagina}>
        <View style={s.cabeza} fixed>
          {/* eslint-disable-next-line jsx-a11y/alt-text */}
          {m.logo ? <Image style={s.logo} src={m.logo} /> : null}
          <View style={s.titulo}>
            <Text style={s.h1}>Kardex de lotes</Text>
            <Text style={s.sub}>{m.nombre} · movimientos de lotes · cifras en kg</Text>
          </View>
        </View>
        <Text style={s.filtros}>{e.filtros} · Emitido {e.emitido} por {e.autor}</Text>
        <View style={s.cifras}>
          <View style={s.cifra}><Text style={s.rotulo}>Saldo inicial</Text><Text style={s.valor}>{kgTexto(b.inicialKg)}</Text><Text style={s.pieCifra}>Antes del período</Text></View>
          <View style={s.cifra}><Text style={s.rotulo}>Entradas</Text><Text style={s.valor}>+ {kgTexto(b.entradasKg)}</Text><Text style={s.pieCifra}>Todo el período</Text></View>
          <View style={s.cifra}><Text style={s.rotulo}>Salidas</Text><Text style={s.valor}>- {kgTexto(b.salidasKg)}</Text><Text style={s.pieCifra}>Todo el período</Text></View>
          <View style={[s.cifra, s.cifraAjuste]}><Text style={s.rotulo}>Ajustes</Text><Text style={s.valor}>{b.ajustesKg >= 0 ? '+' : '-'} {kgTexto(Math.abs(b.ajustesKg))}</Text><Text style={s.pieCifra}>Neto del período</Text></View>
          <View style={s.cifra}><Text style={s.rotulo}>Saldo final</Text><Text style={s.valor}>{kgTexto(b.finalKg)}</Text><Text style={s.pieCifra}>{tot.lotesConSaldo} lotes con saldo</Text></View>
        </View>
        {e.parcial && <Text style={s.nota}>Solo lo filtrado: entradas {kgTexto(tot.entradasKg)}, salidas {kgTexto(tot.salidasKg)}, {tot.ajustes} ajustes. No es el saldo: el saldo cuenta todos los movimientos del período.</Text>}

        <Text style={s.h2}>Resumen por lote</Text>
        <View style={s.tabla}>
          <View style={s.filaCabeza}>{colsRes.map((c, i) => <Text key={i} style={[s.th, ...est(c)]}>{c.t}</Text>)}</View>
          {resumen.map((x) => (
            <View key={x.lote_id} style={s.fila} wrap={false}>
              {[x.codigo, x.producto, kgTexto(x.inicialKg), kgTexto(x.entradasKg), kgTexto(x.salidasKg),
                `${x.ajustesKg >= 0 ? '+' : '-'}${kgTexto(Math.abs(x.ajustesKg))}${x.ajustes ? ` (${x.ajustes})` : ''}`, kgTexto(x.finalKg)]
                .map((v, i) => <Text key={i} style={[s.td, ...est(colsRes[i]!), i === 5 && x.ajustes ? s.oro : {}]}>{v}</Text>)}
            </View>
          ))}
        </View>

        <Text style={s.h2}>Movimientos ({filas.length})</Text>
        <View style={s.tabla}>
          <View style={s.filaCabeza} fixed>{colsMov.map((c, i) => <Text key={i} style={[s.th, ...est(c)]}>{c.t}</Text>)}</View>
          {filas.map(({ m, saldoKg, saldoUnidades, dobleDescuento }) => {
            const ajuste = esAjuste(m.tipo), via = recorridoMovimiento(m), c = constanciaMovimiento(m);
            const mov = ajuste ? `Ajuste${m.motivo_tipo ? ` · ${nombreMotivo(m.motivo_tipo)}` : ''}` : m.tipo === 'produccion' && m.evento ? 'Envasado en turno' : TIPOS_MOVIMIENTO[m.tipo] ?? m.tipo;
            const detalle = [m.motivo ? `«${m.motivo}»` : '', ajuste && esCorreccion(m) ? '(corrige un error)' : '', detalleMovimiento(m), c.metodo, c.ocurrido ? `Ocurrió ${fechaHora(c.ocurrido)}${c.tardio ? ' (tardío)' : ''}` : '', c.autorizacion, c.estado].filter(Boolean).join(' · ');
            return (
              <View key={m.id} style={[s.fila, ajuste ? s.filaAjuste : {}]} wrap={false}>
                <Text style={[s.td, ...est(colsMov[0]!)]}>{fechaHora(m.creado_en)}</Text>
                <Text style={[s.td, ...est(colsMov[1]!)]}>{m.lote?.codigo ?? ''}</Text>
                <Text style={[s.td, ...est(colsMov[2]!)]}>{m.lote?.producto?.nombre ?? ''}</Text>
                <Text style={[s.td, ...est(colsMov[3]!), ajuste ? s.oro : {}]}>{mov}{m.salidaDe ? ` ${cantidadSinSigno(m)}` : ''}</Text>
                <Text style={[s.td, ...est(colsMov[4]!)]}>{t(via.origen)} a {t(via.destino)}</Text>
                <Text style={[s.td, ...est(colsMov[5]!)]}>{Number(m.kg) > 0 && !m.salidaDe ? cantidadSinSigno(m) : ''}</Text>
                <Text style={[s.td, ...est(colsMov[6]!)]}>{Number(m.kg) < 0 ? cantidadSinSigno(m) : ''}</Text>
                <Text style={[s.td, ...est(colsMov[7]!)]}>{kgTexto(saldoKg)}</Text>
                <View style={[...est(colsMov[8]!)]}>
                  <Text style={s.td}>{t(detalle) || '-'}</Text>
                  {dobleDescuento && <Text style={[s.td, s.rojo]}>Igual a una carga de este lote: posible doble descuento</Text>}
                </View>
                <Text style={[s.td, ...est(colsMov[9]!)]}>{m.usuario?.nombre ?? '-'}</Text>
              </View>
            );
          })}
          <View style={[s.fila, s.filaCabeza]} wrap={false}>
            <Text style={[s.th, { width: 58 + 66 + 88 + 76 + 92 }]}>{e.parcial ? 'Total de lo filtrado' : 'Total del período'} ({filas.length} movimientos)</Text>
            <Text style={[s.th, ...est(colsMov[5]!)]}>{kgTexto(ie.ingresoKg)}</Text>
            <Text style={[s.th, ...est(colsMov[6]!)]}>{kgTexto(ie.egresoKg)}</Text>
            <Text style={[s.th, { flex: 1 }]}> </Text>
          </View>
        </View>
        <Text style={s.nota}>Incluye lotes agotados. El saldo del lote es el que quedó justo después de cada movimiento. Los traslados entre sectores no cambian el saldo. Saldo inicial + entradas - salidas +/- ajustes = saldo final.</Text>
        <View style={s.pie} fixed>
          <Text>Kardex de lotes · {e.emitido}</Text>
          <Text render={({ pageNumber, totalPages }) => `Hoja ${pageNumber} de ${totalPages}`} />
        </View>
      </Page>
    </Document>,
  );
}

export const respuestaPdfKardex = (pdf: Buffer, nombre: string, descargar: boolean) => new Response(new Uint8Array(pdf), {
  headers: { 'Content-Type': 'application/pdf', 'Content-Disposition': `${descargar ? 'attachment' : 'inline'}; filename="${nombre}"`, 'Cache-Control': 'no-store' },
});
