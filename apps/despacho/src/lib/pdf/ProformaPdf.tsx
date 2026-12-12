import { documentoConNumero } from '@/lib/paises';
import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import { nandina } from '@/componentes/HojaFicha';
import { formatoFecha } from '@/lib/pedidos';
import { nombreMedio, nombreSeguro, textoPago } from '@/lib/comercial';
import { codigoCotizacion } from '@/lib/cotizaciones';
import { especificacion, porGrupo, type FichaEspecificacion } from '@/lib/fichas';
import { cargarCotizacionImpresa, fechaLarga, fichasDeLineas, montoEnLetras, nombreLinea, nombrePais, toleranciaLineas } from '@/lib/cotizacionesImpresion';
import { cantidadSacos, cargaCorta, DOCUMENTOS_ENTREGA_DEFECTO, esReglaMaritima, lugarCompleto, textoEmbarquesParciales, textoSeguro, textoLugarCarga, recogeElComprador, textoRiesgo, textoTolerancia } from '@/lib/incoterms';
import { LOGO_PNG } from './logo';

/**
 * W4a · PDF de la proforma (formato Reynales) con la ficha técnica de cada producto como anexo.
 * Mismo contenido que la página imprimible /pedidos/cotizaciones/[id]/proforma; se genera en el servidor al emitir
 * y se guarda una copia fija en los documentos de la cotización.
 */

export type DatosProforma = NonNullable<Awaited<ReturnType<typeof cargarCotizacionImpresa>>>;

// Sin cortes de palabra con guion: en español los corta mal.
Font.registerHyphenationCallback((palabra) => [palabra]);

const C = { cafe: '#5a371b', dorado: '#e2a900', verde: '#00963f', verdeOscuro: '#007a33', gris: '#6b6b6b', borde: '#e6dccb', texto: '#2b1d0f', crema: '#f7f2e9', par: '#faf6ef', pie: '#f3ede2', descuento: '#8a6400' };

const s = StyleSheet.create({
  pagina: { paddingTop: 34, paddingBottom: 46, paddingHorizontal: 40, fontFamily: 'Helvetica', fontSize: 9, color: C.texto, lineHeight: 1.3 },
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
  td: { paddingVertical: 4, paddingHorizontal: 5, fontSize: 8.5 },
  filaPie: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde, backgroundColor: C.pie },
  tf: { fontFamily: 'Helvetica-Bold', color: C.cafe, paddingVertical: 4, paddingHorizontal: 5, fontSize: 8.5 },
  derecha: { textAlign: 'right' },
  detalle: { fontSize: 7.5, color: C.gris },
  detalleDescuento: { fontSize: 7.5, color: C.descuento },
  son: { fontSize: 8.5, marginBottom: 10 },
  condiciones: { backgroundColor: C.crema, borderRadius: 4, paddingVertical: 8, paddingHorizontal: 12, gap: 4, marginBottom: 8 },
  condicion: { flexDirection: 'row', gap: 8 },
  dt: { width: 130, fontFamily: 'Helvetica-Bold', fontSize: 7.5, color: C.cafe, paddingTop: 1 },
  dd: { flex: 1, fontSize: 8.5 },
  firmaUnica: { alignSelf: 'center', alignItems: 'center', marginTop: 34, paddingTop: 5, minWidth: 200, borderTopWidth: 1, borderTopColor: C.cafe },
  firmaCargo: { fontSize: 7.5, color: C.gris },
  firmas: { flexDirection: 'row', gap: 36, marginTop: 36 },
  firma: { flex: 1, alignItems: 'center', paddingTop: 5, borderTopWidth: 1, borderTopColor: C.cafe },
  pie: { position: 'absolute', left: 40, right: 40, top: 752, flexDirection: 'row', justifyContent: 'space-between', paddingTop: 5, borderTopWidth: 1, borderTopColor: C.borde, fontSize: 7.5, color: C.gris },
  dosTablas: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  mediaTabla: { width: '48.8%' },
});

const cifra = (n: number, dec = 2) => n.toLocaleString('es-BO', { minimumFractionDigits: dec, maximumFractionDigits: dec });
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
const COL = { id: 20, nandina: 62, envase: 70, unidad: 30, peso: 52, unitario: 58, subtotal: 66 };

function HojaProforma({ datos }: { datos: DatosProforma }) {
  const { c, lineas, exportador: e } = datos;
  const codigo = codigoCotizacion(c, false);
  const total = Math.round(datos.total * 100) / 100;
  const moneda = c.moneda === 'USD' ? 'USD' : 'Bs';
  const pago = textoPago(c);
  const lugar = lugarCompleto(c.lugar);
  const maritima = esReglaMaritima(c.incoterm);
  const puerto = maritima ? lugarCompleto(c.puerto) : '';
  const filas = lineas.map((l) => {
    const envase = l.presentacion ?? l.producto?.presentacion ?? null;
    return { ...l, envase, sacos: cantidadSacos(envase, l.toneladas) };
  });
  const sacos = filas.every((f) => f.sacos != null) ? filas.reduce((t, f) => t + f.sacos!, 0) : null;
  const anexos = fichasDeLineas(lineas);
  const sinFicha = lineas.filter((l) => !l.ficha);
  const calidad = anexos.length === 0 ? 'Según especificación acordada entre las partes.'
    : `Según ${anexos.length === 1 ? 'ficha técnica adjunta' : 'fichas técnicas adjuntas'} ${anexos.map((a) => `${a.ficha.codigo}, versión ${a.ficha.version}`).join('; ')}.`
      + (sinFicha.length > 0 ? ` ${sinFicha.map(nombreLinea).join(', ')}: según especificación acordada entre las partes.` : '');

  return (
    <Page size="LETTER" style={s.pagina}>
      <View style={s.cabeza} fixed>
        {/* eslint-disable-next-line jsx-a11y/alt-text */}
        <Image src={LOGO_PNG} style={s.logo} />
        <View style={s.titulo}>
          <Text style={s.h1}>FACTURA PROFORMA</Text>
          <Text style={s.subGris}>SIN DERECHO A CRÉDITO FISCAL</Text>
        </View>
        <View style={s.numero}>
          {e.nit ? <Text style={s.numeroGris}>NIT {e.nit}</Text> : null}
          <Text style={s.numeroFuerte}>N.º {codigo ?? '—'}{c.version > 1 ? ` v${c.version}` : ''}</Text>
          <Text style={s.numeroGris}>{e.lugar_emision ? `${e.lugar_emision}, ` : ''}{fechaLarga(c.emitida_en!)}</Text>
        </View>
      </View>

      <View style={s.dosColumnas}>
        <View style={s.columna}>
          <Text style={s.rotulo}>EXPORTADOR</Text>
          <Text style={s.fuerte}>{[e.titular, e.razon_social].filter(Boolean).join(' · ')}</Text>
          {e.nit ? <Text>NIT {e.nit}{e.matricula && e.matricula !== e.nit ? ` · Matrícula ${e.matricula}` : ''}</Text> : null}
          <Text>{[e.direccion, e.ciudad, e.pais].filter(Boolean).join(', ')}</Text>
          <Text>{[e.telefono && `Tel. ${e.telefono}`, e.correo].filter(Boolean).join(' · ')}</Text>
        </View>
        <View style={s.columna}>
          <Text style={s.rotulo}>IMPORTADOR</Text>
          <Text style={s.fuerte}>{c.cliente?.razon_social ?? ''}</Text>
          {c.cliente?.nit_ruc ? <Text>{documentoConNumero(c.cliente.pais, c.cliente.nit_ruc)}</Text> : null}
          <Text>{[c.cliente?.direccion, nombrePais(c.cliente?.pais)].filter(Boolean).join(', ')}</Text>
          {c.contacto ? <Text>Atención: {c.contacto}</Text> : null}
        </View>
      </View>

      <View style={s.tabla}>
        <View style={s.filaCabeza} fixed>
          <Text style={[s.th, { width: COL.id }]}>Id</Text>
          <Text style={[s.th, { width: COL.nandina }]}>NANDINA</Text>
          <Text style={[s.th, { flex: 1 }]}>Descripción</Text>
          <Text style={[s.th, { width: COL.envase }]}>Envase</Text>
          <Text style={[s.th, { width: COL.unidad }]}>Unidad</Text>
          <Text style={[s.th, s.derecha, { width: COL.peso }]}>Peso total</Text>
          <Text style={[s.th, s.derecha, { width: COL.unitario }]}>{moneda} unitario</Text>
          <Text style={[s.th, s.derecha, { width: COL.subtotal }]}>Subtotal</Text>
        </View>
        {filas.map((l, i) => (
          <View key={l.id} style={[s.fila, i % 2 === 1 ? { backgroundColor: C.par } : {}]} wrap={false}>
            <Text style={[s.td, { width: COL.id }]}>{l.orden}</Text>
            <Text style={[s.td, { width: COL.nandina }]}>{nandina(l.producto?.partida_arancelaria) || '—'}</Text>
            <View style={[s.td, { flex: 1 }]}>
              <Text style={s.fuerte}>{nombreLinea(l)}</Text>
              <Text style={s.detalle}>Origen: Bolivia</Text>
              {l.descuentos.length > 0 ? (
                <Text style={s.detalleDescuento}>Precio base {moneda} {cifra(l.precio_base)} · {l.descuentos.map((d) => `${d.concepto} ${d.tipo === 'pct' ? `${cifra(d.valor, 1)} %` : `${moneda} ${cifra(d.valor)}/TM`}`).join(' · ')}</Text>
              ) : null}
            </View>
            <View style={[s.td, { width: COL.envase }]}>
              <Text>{l.envase ?? '—'}</Text>
              {l.sacos != null ? <Text style={s.detalle}>{l.sacos.toLocaleString('es-BO')} sacos</Text> : null}
            </View>
            <Text style={[s.td, { width: COL.unidad }]}>TM</Text>
            <Text style={[s.td, s.derecha, { width: COL.peso }]}>{cifra(l.toneladas)}</Text>
            <Text style={[s.td, s.derecha, { width: COL.unitario }]}>{cifra(l.neto)}</Text>
            <Text style={[s.td, s.derecha, { width: COL.subtotal }]}>{cifra(Math.round(l.subtotal * 100) / 100)}</Text>
          </View>
        ))}
        <View style={s.filaPie} wrap={false}>
          <Text style={[s.tf, { flex: 1 }]}>Total · {lineas.length} {lineas.length === 1 ? 'producto' : 'productos'}{sacos != null ? ` · ${sacos.toLocaleString('es-BO')} sacos` : ''}</Text>
          <Text style={[s.tf, s.derecha, { width: COL.peso + 40 }]}>TM {cifra(datos.toneladas)}</Text>
          <Text style={[s.tf, s.derecha, { width: COL.unitario + COL.subtotal + 30 }]}>TOTAL {moneda} {cifra(total)}</Text>
        </View>
      </View>
      <Text style={s.son}>Son: {montoEnLetras(total, c.moneda)}.</Text>

      <View style={s.condiciones}>
        <Condicion titulo="CONDICIONES DE VENTA">{`${c.incoterm} ${lugar} — Incoterms® 2020. ${textoRiesgo(c.incoterm, { lugar, carga: cargaCorta(c.carga, e), lugarEsPlanta: c.lugar?.tipo === 'fabrica', puertoEmbarque: puerto || null })}`}</Condicion>
        <Condicion titulo="LUGAR DE CARGA">{textoLugarCarga(c.carga, e)}</Condicion>
        {maritima && <Condicion titulo="PUERTO DE EMBARQUE">{puerto || '—'}</Condicion>}
        <Condicion titulo="PLAZO DE DESPACHO">{`${c.despacho_desde ? `Del ${formatoFecha(c.despacho_desde)} al ${formatoFecha(c.despacho_hasta)}` : `Hasta el ${formatoFecha(c.despacho_hasta)}`}. ${textoEmbarquesParciales(c.embarques_parciales, c.embarques_parciales_detalle)}`}</Condicion>
        <Condicion titulo="CANTIDAD">{toleranciaLineas(lineas, textoTolerancia)}</Condicion>
        <Condicion titulo="TÉRMINOS DE PAGO">{`${pago.principal}${pago.detalle ? ` · ${pago.detalle}` : ''}`}</Condicion>
        <Condicion titulo="MEDIO DE PAGO">{nombreMedio(c.medio_pago)}</Condicion>
        <Condicion titulo="VALIDEZ DE LA OFERTA">{`${c.validez_dias} ${c.validez_dias === 1 ? 'día hábil' : 'días hábiles'}${c.vence_el ? ` (hasta el ${formatoFecha(c.vence_el)})` : ' desde su emisión'}`}</Condicion>
        <Condicion titulo="SEGURO">{textoSeguro(c.incoterm, nombreSeguro(c.seguro), puerto || null)}</Condicion>
        {c.recargo_pct_semana != null && recogeElComprador(c.incoterm) ? (
          <Condicion titulo="RETRASO EN EL RECOJO">{`Recargo de ${cifra(Number(c.recargo_pct_semana), 1)} % del valor por semana de retraso del comprador, hasta un máximo de ${cifra(Number(c.recargo_tope_pct ?? 0), 1)} %.`}</Condicion>
        ) : null}
        <Condicion titulo="DOCUMENTOS QUE SE ENTREGAN">{e.documentos_entrega || DOCUMENTOS_ENTREGA_DEFECTO}</Condicion>
        <Condicion titulo="CALIDAD">{calidad}</Condicion>
      </View>

      {c.medio_pago === 'transferencia' && e.banco ? (
        <View style={s.condiciones} wrap={false}>
          <Condicion titulo="DATOS PARA EL PAGO">{`Beneficiario: ${e.titular ?? e.razon_social ?? ''}`}</Condicion>
          <Condicion titulo="BANCO">{`${e.banco}${e.banco_direccion ? ` · ${e.banco_direccion}` : ''}`}</Condicion>
          <Condicion titulo="CUENTA">{`${[e.tipo_cuenta, e.cuenta && `N.º ${e.cuenta}`].filter(Boolean).join(' ')}${e.swift ? ` · SWIFT ${e.swift}` : ''}`}</Condicion>
          {e.banco_intermediario ? (
            <Condicion titulo="BANCO INTERMEDIARIO">{`${e.banco_intermediario}${e.swift_intermediario ? ` · SWIFT ${e.swift_intermediario}` : ''}${e.aba_intermediario ? ` · ABA ${e.aba_intermediario}` : ''}`}</Condicion>
          ) : null}
        </View>
      ) : null}

      <View style={s.firmaUnica} wrap={false}>
        <Text style={s.fuerte}>{e.firmante ?? e.titular ?? ''}</Text>
        <Text style={s.firmaCargo}>{(e.cargo ?? '').toUpperCase()}</Text>
      </View>

      <View style={s.pie} fixed>
        <Text>Emitida el {fechaLarga(c.emitida_en!)}</Text>
        <Text>{anexos.length ? `Adjunto: ${anexos.length === 1 ? 'Ficha técnica' : 'Fichas técnicas'} ${anexos.map((a) => `${a.ficha.codigo} v${a.ficha.version}`).join(', ')}` : ''}</Text>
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
  const codigo = codigoCotizacion(c, false);
  const anexoDe = codigo ? `${codigo}${c.version > 1 ? ` v${c.version}` : ''}` : null;
  return renderToBuffer(
    <Document title={`Proforma ${anexoDe ?? ''} · ${c.cliente?.razon_social ?? ''}`} author={exportador.razon_social || 'Industrias Reynales'} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <HojaProforma datos={datos} />
      {fichasDeLineas(lineas).map((a) => <HojaFichaPdf key={a.ficha.id} ficha={a.ficha} producto={a.producto} exportador={exportador} anexoDe={anexoDe} />)}
    </Document>,
  );
}
