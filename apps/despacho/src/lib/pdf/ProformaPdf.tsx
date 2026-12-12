import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import { nandina } from '@/componentes/HojaFicha';
import { especificacion, porGrupo, type FichaEspecificacion } from '@/lib/fichas';
import { fichasDeLineas } from '@/lib/cotizacionesImpresion';
import { contenidoProforma, type Dato, type DatosProforma } from '@/lib/proformaContenido';
import { LOGO_PNG } from './logo';

/**
 * W4a · PDF de la proforma (formato Reynales) con la ficha técnica de cada producto como anexo.
 * Mismo contenido que la página imprimible /pedidos/cotizaciones/[id]/proforma; se genera en el servidor al emitir
 * y se guarda una copia fija en los documentos de la cotización.
 */

export type { DatosProforma };

// Sin cortes de palabra con guion: en español los corta mal.
Font.registerHyphenationCallback((palabra) => [palabra]);

const C = { cafe: '#5a371b', dorado: '#e2a900', verde: '#00963f', verdeOscuro: '#007a33', gris: '#6b6b6b', borde: '#e6dccb', texto: '#2b1d0f', crema: '#f7f2e9', par: '#faf6ef', pie: '#f3ede2', descuento: '#8a6400' };

const s = StyleSheet.create({
  pagina: { paddingTop: 26, paddingBottom: 46, paddingHorizontal: 40, fontFamily: 'Helvetica', fontSize: 9, color: C.texto, lineHeight: 1.3 },
  cabeza: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'flex-start', paddingBottom: 10, borderBottomWidth: 2, borderBottomColor: C.dorado, marginBottom: 12 },
  logo: { width: 120, height: 38, objectFit: 'contain' },
  titulo: { flexGrow: 1, alignItems: 'center', paddingHorizontal: 8 },
  h1: { fontFamily: 'Helvetica-Bold', fontSize: 14, letterSpacing: 0.3, textAlign: 'center' },
  subGris: { fontFamily: 'Helvetica-Bold', fontSize: 7.5, color: C.gris, letterSpacing: 0.4, marginTop: 2 },
  subVerde: { fontFamily: 'Helvetica-Bold', fontSize: 9, color: C.verdeOscuro, marginTop: 2, textAlign: 'center' },
  numero: { alignItems: 'flex-end', width: 150 },
  numeroGris: { fontSize: 8, color: C.gris, textAlign: 'right' },
  numeroFuerte: { fontFamily: 'Helvetica-Bold', fontSize: 12, color: C.verdeOscuro, marginVertical: 1 },
  dosColumnas: { flexDirection: 'row', gap: 18, marginBottom: 12 },
  columna: { flex: 1, gap: 1 },
  rotulo: { fontFamily: 'Helvetica-Bold', fontSize: 7.5, letterSpacing: 0.5, color: C.verdeOscuro, marginBottom: 1 },
  fuerte: { fontFamily: 'Helvetica-Bold' },
  tabla: { borderWidth: 1, borderColor: C.borde, marginBottom: 6 },
  filaCabeza: { flexDirection: 'row', backgroundColor: C.verde },
  th: { fontFamily: 'Helvetica-Bold', color: '#fff', fontSize: 8, paddingVertical: 4, paddingHorizontal: 5 },
  fila: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde },
  td: { paddingVertical: 3, paddingHorizontal: 5, fontSize: 8.5 },
  envase: { fontSize: 7.8 },
  filaPie: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde, backgroundColor: C.pie },
  tf: { fontFamily: 'Helvetica-Bold', color: C.cafe, paddingVertical: 4, paddingHorizontal: 5, fontSize: 8.5 },
  derecha: { textAlign: 'right' },
  detalle: { fontSize: 7.5, color: C.gris },
  detalleDescuento: { fontSize: 7.5, color: C.descuento },
  son: { fontSize: 8.5, marginBottom: 8 },
  condiciones: { backgroundColor: C.crema, borderRadius: 4, paddingVertical: 8, paddingHorizontal: 12, gap: 4, marginBottom: 8 },
  condicion: { flexDirection: 'row', gap: 8 },
  dt: { width: 130, fontFamily: 'Helvetica-Bold', fontSize: 7.5, color: C.cafe, paddingTop: 1 },
  dd: { flex: 1, fontSize: 8.5 },
  firmaCargo: { fontSize: 7.5, color: C.gris },
  firmas: { flexDirection: 'row', gap: 36, marginTop: 36 },
  firma: { flex: 1, alignItems: 'center', paddingTop: 5, borderTopWidth: 1, borderTopColor: C.cafe },
  pie: { position: 'absolute', left: 40, right: 40, top: 752, flexDirection: 'row', justifyContent: 'space-between', paddingTop: 5, borderTopWidth: 1, borderTopColor: C.borde, fontSize: 7.5, color: C.gris },
  // I8 · proforma en una hoja: banda de datos clave, partes con borde dorado, condiciones en dos columnas, banco y firma.
  banda: { flexDirection: 'row', backgroundColor: C.crema, borderTopWidth: 2, borderTopColor: C.dorado, borderRadius: 3, marginBottom: 8 },
  bandaCelda: { flex: 1, paddingVertical: 5, paddingHorizontal: 8 },
  bandaSeparada: { borderLeftWidth: 1, borderLeftColor: C.borde },
  bandaTotal: { flex: 0.9 },
  bandaTitulo: { fontFamily: 'Helvetica-Bold', fontSize: 6.5, letterSpacing: 0.5, color: C.cafe, marginBottom: 1 },
  bandaValor: { fontFamily: 'Helvetica-Bold', fontSize: 8.5 },
  bandaValorTotal: { fontFamily: 'Helvetica-Bold', fontSize: 11, color: C.verdeOscuro },
  bandaDetalle: { fontSize: 7, color: C.gris },
  partes: { flexDirection: 'row', gap: 10, marginBottom: 8 },
  parte: { flex: 1, gap: 0.5, fontSize: 8.3, borderWidth: 1, borderColor: C.dorado, borderRadius: 4, paddingVertical: 5, paddingHorizontal: 9 },
  rejilla: { flexDirection: 'row', gap: 10 },
  columnaCondiciones: { flex: 1, backgroundColor: C.crema, borderRadius: 4, paddingVertical: 6, paddingHorizontal: 9, gap: 3.5 },
  columnaDerecha: { flex: 1, gap: 8 },
  sinEstirar: { flexGrow: 0, flexShrink: 0, flexBasis: 'auto' },
  rotuloColumna: { fontFamily: 'Helvetica-Bold', fontSize: 7.5, letterSpacing: 0.5, color: C.verdeOscuro, paddingBottom: 2, marginBottom: 1, borderBottomWidth: 1, borderBottomColor: C.borde },
  dato: { gap: 0.5 },
  datoTitulo: { fontFamily: 'Helvetica-Bold', fontSize: 6.8, letterSpacing: 0.3, color: C.cafe },
  datoTexto: { fontSize: 7.8, lineHeight: 1.25 },
  banco: { flexShrink: 0, backgroundColor: '#eef6f0', borderRadius: 4, paddingVertical: 6, paddingHorizontal: 9, gap: 2 },
  filaBanco: { flexDirection: 'row', gap: 8 },
  tituloBanco: { width: 62, fontFamily: 'Helvetica-Bold', fontSize: 6.5, letterSpacing: 0.3, color: C.cafe, paddingTop: 1 },
  textoBanco: { flex: 1, fontSize: 7.8 },
  firmaProforma: { alignSelf: 'center', minWidth: 190, alignItems: 'center', marginTop: 'auto', paddingTop: 4, borderTopWidth: 1, borderTopColor: C.cafe },
  dosTablas: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  mediaTabla: { width: '48.8%' },
});

const fechaCorta = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { timeZone: 'UTC', day: '2-digit', month: '2-digit', year: 'numeric' });

function Condicion({ titulo, children }: { titulo: string; children: string }) {
  return (
    <View style={s.condicion} wrap={false}>
      <Text style={s.dt}>{titulo}</Text>
      <Text style={s.dd}>{children}</Text>
    </View>
  );
}

/** Columnas de la tabla de productos (anchos en puntos; la descripción toma el resto). */
const COL = { id: 18, nandina: 60, envase: 100, peso: 60, unitario: 64, subtotal: 66 };

/** Un dato de las condiciones: rótulo arriba y texto abajo (columnas angostas). */
function DatoPdf({ titulo, texto }: Dato) {
  return (
    <View style={s.dato} wrap={false}>
      <Text style={s.datoTitulo}>{titulo.toUpperCase()}</Text>
      <Text style={s.datoTexto}>{texto}</Text>
    </View>
  );
}

/** I8 · Proforma en una sola hoja carta (mismo contenido que la página imprimible: lib/proformaContenido.ts). */
function HojaProforma({ datos }: { datos: DatosProforma }) {
  const k = contenidoProforma(datos);
  return (
    <Page size="LETTER" style={s.pagina}>
      <View style={s.cabeza}>
        {/* eslint-disable-next-line jsx-a11y/alt-text */}
        <Image src={LOGO_PNG} style={s.logo} />
        <View style={s.titulo}>
          <Text style={s.h1}>{k.titulo}</Text>
          <Text style={s.subGris}>SIN DERECHO A CRÉDITO FISCAL</Text>
        </View>
        <View style={s.numero}>
          {k.nit ? <Text style={s.numeroGris}>NIT {k.nit}</Text> : null}
          <Text style={s.numeroFuerte}>{k.numero}</Text>
        </View>
      </View>

      <View style={s.banda}>
        {k.clave.map((d, i) => (
          <View key={d.titulo} style={[s.bandaCelda, i > 0 ? s.bandaSeparada : {}, d.destacado ? s.bandaTotal : {}]}>
            <Text style={s.bandaTitulo}>{d.titulo.toUpperCase()}</Text>
            <Text style={d.destacado ? s.bandaValorTotal : s.bandaValor}>{d.valor}</Text>
            {d.detalle ? <Text style={s.bandaDetalle}>{d.detalle}</Text> : null}
          </View>
        ))}
      </View>

      <View style={s.partes}>
        {k.partes.map((p) => (
          <View key={p.titulo} style={s.parte}>
            <Text style={s.rotulo}>{p.titulo.toUpperCase()}</Text>
            <Text style={s.fuerte}>{p.nombre}</Text>
            {p.lineas.map((l, i) => <Text key={i}>{l}</Text>)}
          </View>
        ))}
      </View>

      <View style={s.tabla}>
        <View style={s.filaCabeza}>
          <Text style={[s.th, { width: COL.id }]}>Id</Text>
          <Text style={[s.th, { width: COL.nandina }]}>NANDINA</Text>
          <Text style={[s.th, { flex: 1 }]}>Descripción</Text>
          <Text style={[s.th, { width: COL.envase }]}>Envase</Text>
          <Text style={[s.th, s.derecha, { width: COL.peso }]}>Peso TM</Text>
          <Text style={[s.th, s.derecha, { width: COL.unitario }]}>{k.moneda} unitario</Text>
          <Text style={[s.th, s.derecha, { width: COL.subtotal }]}>Subtotal</Text>
        </View>
        {k.filas.map((l, i) => (
          <View key={l.id} style={[s.fila, i % 2 === 1 ? { backgroundColor: C.par } : {}]} wrap={false}>
            <Text style={[s.td, { width: COL.id }]}>{l.orden}</Text>
            <Text style={[s.td, { width: COL.nandina }]}>{l.nandina}</Text>
            <View style={[s.td, { flex: 1 }]}>
              <Text style={s.fuerte}>{l.nombre}</Text>
              <Text style={s.detalle}>Origen: Bolivia</Text>
              {l.descuento ? <Text style={s.detalleDescuento}>{l.descuento}</Text> : null}
            </View>
            <Text style={[s.td, s.envase, { width: COL.envase }]}>{l.envase}</Text>
            <View style={[s.td, { width: COL.peso }]}>
              <Text style={s.derecha}>{l.toneladas}</Text>
              {l.sacos ? <Text style={[s.detalle, s.derecha]}>{l.sacos}</Text> : null}
            </View>
            <Text style={[s.td, s.derecha, { width: COL.unitario }]}>{l.unitario}</Text>
            <Text style={[s.td, s.derecha, { width: COL.subtotal }]}>{l.subtotal}</Text>
          </View>
        ))}
        <View style={s.filaPie} wrap={false}>
          <Text style={[s.tf, { flex: 1 }]}>{k.totalProductos}</Text>
          <Text style={[s.tf, s.derecha, { width: COL.peso + 40 }]}>{k.totalToneladas}</Text>
          <Text style={[s.tf, s.derecha, { width: COL.unitario + COL.subtotal + 30 }]}>{k.total}</Text>
        </View>
      </View>
      <Text style={s.son}>{k.son}</Text>

      <View style={s.rejilla}>
        <View style={s.columnaCondiciones}>
          <Text style={s.rotuloColumna}>CONDICIONES DE ENTREGA</Text>
          {k.entrega.map((d) => <DatoPdf key={d.titulo} {...d} />)}
        </View>
        <View style={s.columnaDerecha}>
          <View style={[s.columnaCondiciones, s.sinEstirar]}>
            <Text style={s.rotuloColumna}>CONDICIONES DE PAGO</Text>
            {k.pago.map((d) => <DatoPdf key={d.titulo} {...d} />)}
          </View>
          {k.banco ? (
            <View style={s.banco} wrap={false}>
              <Text style={s.rotuloColumna}>DATOS BANCARIOS PARA EL PAGO</Text>
              {k.banco.map((d) => (
                <View key={d.titulo} style={s.filaBanco}>
                  <Text style={s.tituloBanco}>{d.titulo.toUpperCase()}</Text>
                  <Text style={s.textoBanco}>{d.texto}</Text>
                </View>
              ))}
            </View>
          ) : null}
          <View style={s.firmaProforma} wrap={false}>
            <Text style={s.fuerte}>{k.firma.nombre}</Text>
            <Text style={s.firmaCargo}>{k.firma.cargo}</Text>
          </View>
        </View>
      </View>

      <View style={s.pie} fixed>
        <Text>{k.pie.emision}</Text>
        <Text>{k.pie.adjunto}</Text>
        <Text render={({ pageNumber, totalPages }) => `Hoja ${pageNumber} de ${totalPages}`} />
      </View>
    </Page>
  );
}

function HojaFichaPdf({ ficha, producto, exportador: e, anexoDe }: {
  ficha: FichaEspecificacion; producto: { nombre: string; partida_arancelaria: string | null }; exportador: Record<string, string>; anexoDe: string | null;
}) {
  const [primero, ...resto] = porGrupo(ficha.parametros);
  const calidad = producto.nombre.match(/C-?\d$/i)?.[0];
  return (
    <Page size="LETTER" style={s.pagina}>
      <View style={s.cabeza} fixed>
        {/* eslint-disable-next-line jsx-a11y/alt-text */}
        <Image src={LOGO_PNG} style={s.logo} />
        <View style={s.titulo}>
          <Text style={s.h1}>FICHA TÉCNICA DE PRODUCTO</Text>
          <Text style={s.subVerde}>{calidad ? `${producto.nombre.replace(/\s*C-?\d$/i, '')} · Calidad ${calidad.toUpperCase()}` : producto.nombre}</Text>
        </View>
        <View style={s.numero}>
          <Text style={s.numeroGris}>Código {ficha.codigo}</Text>
          <Text style={s.numeroFuerte}>Versión {ficha.version}</Text>
          <Text style={s.numeroGris}>Vigente desde {fechaCorta(ficha.vigente_desde)}</Text>
        </View>
      </View>

      <View style={s.dosColumnas}>
        <View style={s.columna}>
          <Text style={s.rotulo}>PRODUCTO</Text>
          {ficha.descripcion ? <Text>{ficha.descripcion}</Text> : null}
          {producto.partida_arancelaria ? <Text>NANDINA {nandina(producto.partida_arancelaria)}</Text> : null}
        </View>
        <View style={s.columna}>
          <Text style={s.rotulo}>ORIGEN Y FABRICANTE</Text>
          <Text>{e.razon_social ?? 'Industrias Reynales'}{e.nit ? ` · NIT ${e.nit}` : ''}</Text>
          <Text>Planta de {e.lugar_emision ?? 'Yacuiba'}{e.ciudad ? `, ${e.ciudad.split(',').slice(1).join(',').trim() || e.ciudad}` : ''}, {e.pais ?? 'Bolivia'}</Text>
          {ficha.norma ? <Text>Referencia normativa: {ficha.norma}</Text> : null}
        </View>
      </View>

      {primero ? (
        <View style={s.tabla}>
          <View style={s.filaCabeza}>
            <Text style={[s.th, { flex: 1 }]}>{primero[0]}</Text>
            <Text style={[s.th, { width: 60 }]}>Unidad</Text>
            <Text style={[s.th, s.derecha, { width: 90 }]}>Especificación</Text>
            <Text style={[s.th, { width: 130 }]}>Método</Text>
          </View>
          {primero[1].map((p, i) => (
            <View key={i} style={[s.fila, i % 2 === 1 ? { backgroundColor: C.par } : {}]} wrap={false}>
              <Text style={[s.td, { flex: 1 }]}>{p.parametro}</Text>
              <Text style={[s.td, { width: 60 }]}>{p.unidad ?? '—'}</Text>
              <Text style={[s.td, s.derecha, s.fuerte, { width: 90 }]}>{especificacion(p)}</Text>
              <Text style={[s.td, { width: 130, color: C.gris }]}>{p.metodo ?? ''}</Text>
            </View>
          ))}
        </View>
      ) : null}
      {resto.length > 0 ? (
        <View style={s.dosTablas}>
          {resto.map(([grupo, ps]) => (
            <View key={grupo} style={[s.tabla, s.mediaTabla]} wrap={false}>
              <View style={s.filaCabeza}>
                <Text style={[s.th, { flex: 1 }]}>{grupo}</Text>
                <Text style={[s.th, s.derecha, { width: 90 }]}>Especificación</Text>
              </View>
              {ps.map((p, i) => (
                <View key={i} style={[s.fila, i % 2 === 1 ? { backgroundColor: C.par } : {}]}>
                  <Text style={[s.td, { flex: 1 }]}>{p.parametro}</Text>
                  <Text style={[s.td, s.derecha, s.fuerte, { width: 90 }]}>{especificacion(p)}{p.unidad && p.tipo !== 'texto' ? ` ${p.unidad}` : ''}</Text>
                </View>
              ))}
            </View>
          ))}
        </View>
      ) : null}

      {ficha.textos.length > 0 ? (
        <View style={s.condiciones}>
          {ficha.textos.map((t, i) => <Condicion key={i} titulo={t.titulo.toUpperCase()}>{t.texto}</Condicion>)}
        </View>
      ) : null}

      <View style={s.firmas} wrap={false}>
        <View style={s.firma}><Text style={s.fuerte}>Elaborado: Control de calidad</Text><Text style={s.firmaCargo}>{e.razon_social ?? 'Industrias Reynales'}</Text></View>
        <View style={s.firma}><Text style={s.fuerte}>Aprobado: {e.firmante ?? ''}</Text><Text style={s.firmaCargo}>{e.cargo ?? ''}</Text></View>
      </View>

      <View style={s.pie} fixed>
        <Text>{ficha.codigo} · versión {ficha.version}</Text>
        <Text>{anexoDe ? `Anexo de la proforma N.º ${anexoDe}` : (e.razon_social ?? 'Industrias Reynales')}</Text>
        <Text render={({ pageNumber, totalPages }) => `Hoja ${pageNumber} de ${totalPages}`} />
      </View>
    </Page>
  );
}

/** Bytes del PDF: proforma + una hoja por ficha técnica. Solo para cotizaciones emitidas (con número y fecha). */
export async function pdfProforma(datos: DatosProforma): Promise<Buffer> {
  const { c, lineas, exportador } = datos;
  if (!c.emitida_en) throw new Error('La cotización todavía no se emitió.');
  const { anexoDe } = contenidoProforma(datos);
  return renderToBuffer(
    <Document title={`Proforma ${anexoDe ?? ''} · ${c.cliente?.razon_social ?? ''}`} author={exportador.razon_social || 'Industrias Reynales'} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <HojaProforma datos={datos} />
      {fichasDeLineas(lineas).map((a) => <HojaFichaPdf key={a.ficha.id} ficha={a.ficha} producto={a.producto} exportador={exportador} anexoDe={anexoDe} />)}
    </Document>,
  );
}
