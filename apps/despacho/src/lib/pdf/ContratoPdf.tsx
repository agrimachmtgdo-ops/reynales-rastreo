import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import type { Contrato, EventoContrato } from '@/lib/contrato';
import { marcaPdf, type MarcaPdf } from './marca';
import { firmanteComprador, lineaFirmante } from '../contratoArchivo';

/**
 * W5a · PDF del contrato: hoja 1 con el contrato (contenido congelado al emitir), firmas y QR de verificación;
 * hoja 2 con la constancia de firma (quién firmó, cuándo y cómo, y la huella del contenido).
 */

Font.registerHyphenationCallback((palabra) => [palabra]);

const C = { cafe: '#5a371b', dorado: '#e2a900', verdeOscuro: '#007a33', gris: '#6b6b6b', borde: '#e6dccb', texto: '#2b1d0f', crema: '#f7f2e9' };

const s = StyleSheet.create({
  pagina: { paddingTop: 30, paddingBottom: 44, paddingHorizontal: 38, fontFamily: 'Helvetica', fontSize: 8, color: C.texto, lineHeight: 1.25 },
  cabeza: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'flex-start', paddingBottom: 8, borderBottomWidth: 2, borderBottomColor: C.dorado, marginBottom: 8 },
  logo: { width: 110, height: 35, objectFit: 'contain' },
  numero: { alignItems: 'flex-end', maxWidth: 330 },
  titulo: { fontFamily: 'Helvetica-Bold', fontSize: 10.5, color: C.cafe, textAlign: 'right' },
  gris: { fontSize: 7.5, color: C.gris },
  parrafo: { marginBottom: 3 },
  clausula: { flexDirection: 'row', gap: 8, paddingVertical: 2.4, borderBottomWidth: 0.5, borderBottomColor: C.borde },
  dt: { width: 112, fontFamily: 'Helvetica-Bold', fontSize: 7, color: C.cafe, paddingTop: 0.5 },
  dd: { flex: 1, fontSize: 7.6 },
  cierre: { marginTop: 6, fontSize: 7.6 },
  firmas: { flexDirection: 'row', gap: 22, marginTop: 6, alignItems: 'flex-end' },
  firma: { flex: 1, alignItems: 'center' },
  imagenFirma: { height: 40, maxWidth: 170, objectFit: 'contain', marginBottom: -2 },
  espacioFirma: { height: 40 },
  lineaFirma: { alignSelf: 'stretch', borderTopWidth: 1, borderTopColor: C.cafe, paddingTop: 3, alignItems: 'center' },
  fuerte: { fontFamily: 'Helvetica-Bold' },
  cargo: { fontSize: 6.8, color: C.gris, textAlign: 'center' },
  qr: { width: 70, alignItems: 'center' },
  qrImagen: { width: 64, height: 64 },
  verificacion: { marginTop: 6, flexDirection: 'row', justifyContent: 'space-between', fontSize: 6.8, color: C.gris },
  pie: { position: 'absolute', left: 38, right: 38, top: 752, flexDirection: 'row', justifyContent: 'space-between', paddingTop: 4, borderTopWidth: 1, borderTopColor: C.borde, fontSize: 6.8, color: C.gris },
  h2: { fontFamily: 'Helvetica-Bold', fontSize: 11, color: C.cafe, marginBottom: 4 },
  caja: { backgroundColor: C.crema, borderRadius: 4, paddingVertical: 7, paddingHorizontal: 10, marginBottom: 7, gap: 2 },
  rotulo: { fontFamily: 'Helvetica-Bold', fontSize: 8.5, color: C.texto },
  linea: { fontSize: 8, color: C.texto },
  hito: { flexDirection: 'row', gap: 8, paddingVertical: 3, borderBottomWidth: 0.5, borderBottomColor: C.borde },
  hora: { width: 112, fontSize: 7.6, color: C.gris },
  textoHito: { flex: 1, fontSize: 7.8 },
  huella: { fontFamily: 'Courier', fontSize: 8 },
});

const horaLaPaz = (iso: string) => new Date(iso).toLocaleString('es-BO', {
  timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false,
});

const TEXTO_EVENTO: Record<string, (d: Record<string, unknown>) => string> = {
  generado: () => 'Contrato generado desde la proforma aprobada. Contenido congelado y huella calculada.',
  firmado_reynales: (d) => `Firmado por el vendedor: ${d.firmante ?? ''}${d.cargo ? `, ${d.cargo}` : ''} · ${d.modo === 'automatica' ? 'firma automática (precio de lista o mayor)' : 'con PIN personal'}.`,
  pin_fallido: (d) => `Intento de firma con PIN incorrecto (${d.firmante ?? ''})${d.bloqueado ? ': firma bloqueada 15 minutos' : ''}.`,
  enviado: (d) => `Enviado por WhatsApp a ${d.contacto ?? 'el comprador'}${d.telefono ? ` (+${d.telefono})` : ''}.`,
  abierto: (d) => `El comprador abrió el enlace de firma${d.contacto ? ` (${d.contacto})` : ''}.`,
  firmado_cliente: (d) => `Firmado por el comprador${d.nombre ? `: ${d.nombre}` : ''}${d.documento ? `, documento ${d.documento}` : ''}${d.telefono ? ` (+${d.telefono})` : ''} desde el enlace personal`
    // E3 · identidad: código por WhatsApp confirmado y declaración de facultad.
    + `${d.codigo_verificado ? ', con código de verificación enviado por WhatsApp a ese número' : ''}`
    + `${d.declara_facultad ? `; declaró tener facultad para obligar a ${d.empresa ?? 'la empresa compradora'}` : ''}${d.ip ? ` · IP ${d.ip}` : ''}.`,
  foto_confirmada: (d) => `Firma en papel: foto recibida de ${d.nombre ?? 'el comprador'}${d.telefono ? ` (+${d.telefono})` : ''} y confirmada${d.qr ? ' (código QR correcto)' : ' (revisada a la vista)'}.`,
  copia_enviada: () => 'Copia final enviada al comprador por WhatsApp.',
  recordatorio: () => 'Recordatorio de firma enviado al comprador.',
  anulado: (d) => `Contrato anulado: ${d.motivo ?? ''}.`,
};

export interface DatosPdfContrato {
  contrato: Contrato;
  eventos: EventoContrato[];
  /** PNG en base64 de la firma de Reynales (solo si ya firmó). */
  firmaReynales: string | null;
  /** W5b · PNG en base64 de la firma del cliente (solo si firmó en el celular). */
  firmaCliente?: string | null;
  /** QR (data URL PNG) que apunta a la página pública de verificación. */
  qr: string;
  urlVerificacion: string;
}

function HojaContrato({ d, m }: { d: DatosPdfContrato; m: MarcaPdf }) {
  const k = d.contrato;
  const x = k.contenido;
  const firmoReynales = !!k.firma_reynales_en;
  const firmoCliente = !!k.firma_cliente_en;
  // E2 · el bloque del comprador nombra a quien firma (o a quien se envió el enlace) con su cargo.
  const firmante = firmanteComprador(k, d.eventos);
  return (
    <Page size="LETTER" style={s.pagina}>
      <View style={s.cabeza}>
        {m.logo ? <Image src={m.logo} style={s.logo} /> : <View style={s.logo} />}
        <View style={s.numero}>
          <Text style={s.titulo}>{x.titulo[0]}</Text>
          <Text style={s.titulo}>{x.titulo[1]}</Text>
          <Text style={s.gris}>{x.lugar_fecha}</Text>
        </View>
      </View>

      <Text style={s.parrafo}>{x.destinatario}</Text>
      <Text style={[s.parrafo, { marginBottom: 5 }]}>{x.introduccion}</Text>

      {x.clausulas.map((cl, i) => (
        <View key={i} style={s.clausula} wrap={false}>
          <Text style={s.dt}>{cl.titulo.toUpperCase()}</Text>
          <Text style={s.dd}>{cl.texto}</Text>
        </View>
      ))}

      <Text style={s.cierre}>{x.cierre}</Text>
      <View style={s.firmas} wrap={false}>
        <View style={s.firma}>
          {firmoReynales && d.firmaReynales ? <Image src={`data:image/png;base64,${d.firmaReynales}`} style={s.imagenFirma} /> : <View style={s.espacioFirma} />}
          <View style={s.lineaFirma}>
            <Text style={s.fuerte}>{k.firma_reynales_nombre ?? x.firmas.vendedor.nombre}</Text>
            <Text style={s.cargo}>{firmoReynales ? `${(k.firma_reynales_cargo ?? '').toUpperCase()} · EL VENDEDOR` : x.firmas.vendedor.cargo}</Text>
            <Text style={s.cargo}>{firmoReynales ? `Firmado el ${horaLaPaz(k.firma_reynales_en!)}` : 'Pendiente de firma'}</Text>
          </View>
        </View>
        <View style={s.firma}>
          {firmoCliente && d.firmaCliente
            ? <Image src={`data:image/png;base64,${d.firmaCliente}`} style={s.imagenFirma} />
            : firmoCliente ? <Text style={[s.cargo, { height: 40, paddingTop: 14 }]}>Firmado en papel (foto recibida por WhatsApp)</Text> : <View style={s.espacioFirma} />}
          <View style={s.lineaFirma}>
            <Text style={s.fuerte}>{x.firmas.comprador.nombre}</Text>
            <Text style={s.cargo}>{firmante ? lineaFirmante(firmante) : x.firmas.comprador.cargo}</Text>
            <Text style={s.cargo}>{firmoCliente
              ? `Firmado el ${horaLaPaz(k.firma_cliente_en!)}`
              : firmante ? 'Pendiente de firma' : 'Nombre y C.I./DNI: ______________________'}</Text>
          </View>
        </View>
        <View style={s.qr}>
          <Image src={d.qr} style={s.qrImagen} />
          <Text style={[s.cargo, { fontSize: 6 }]}>Verificar</Text>
        </View>
      </View>
      <View style={s.verificacion}>
        <Text>Huella {k.huella.slice(0, 16).toUpperCase()}… · código {k.codigo}</Text>
        <Text>{d.urlVerificacion}</Text>
      </View>

      <View style={s.pie} fixed>
        <Text>{x.pie[0]}</Text>
        <Text>{x.pie[1]}</Text>
        <Text render={({ pageNumber, totalPages }) => `Hoja ${pageNumber} de ${totalPages}`} />
      </View>
    </Page>
  );
}

function HojaConstancia({ d, m }: { d: DatosPdfContrato; m: MarcaPdf }) {
  const k = d.contrato;
  const hitos = d.eventos.filter((e) => e.tipo !== 'pdf');
  return (
    <Page size="LETTER" style={s.pagina}>
      <View style={s.cabeza}>
        {m.logo ? <Image src={m.logo} style={s.logo} /> : <View style={s.logo} />}
        <View style={s.numero}>
          <Text style={s.titulo}>HOJA DE CONSTANCIA DE FIRMA</Text>
          <Text style={s.titulo}>CONTRATO N.º {k.numero}</Text>
          <Text style={s.gris}>Generada por el sistema · horas de La Paz, Bolivia (UTC-4)</Text>
        </View>
      </View>

      <View style={s.caja}>
        <Text style={s.rotulo}>Vendedor · {k.contenido.partes.vendedor}</Text>
        <Text style={s.linea}>{k.firma_reynales_en
          ? `${k.firma_reynales_nombre}, ${k.firma_reynales_cargo} · ${horaLaPaz(k.firma_reynales_en)} · ${k.firma_reynales_modo === 'automatica' ? 'firma automática (proforma a precio de lista o mayor)' : 'firma con PIN personal desde el panel'}`
          : 'Pendiente de firma.'}</Text>
      </View>
      <View style={s.caja}>
        <Text style={s.rotulo}>Comprador · {k.contenido.partes.comprador}</Text>
        <Text style={s.linea}>{k.firma_cliente_en
          ? `${k.firma_cliente_nombre ?? ''}${k.firma_cliente_cargo ? `, ${k.firma_cliente_cargo}` : ''} · ${horaLaPaz(k.firma_cliente_en)} · ${k.firma_cliente_modo === 'papel'
            ? 'firmó en papel; foto recibida por WhatsApp y confirmada'
            : 'firma manuscrita en pantalla, desde el enlace personal enviado por WhatsApp a su número registrado'}`
          : k.estado === 'firmado' ? 'Firmado.' : 'Pendiente de firma.'}</Text>
      </View>
      <View style={s.caja}>
        <Text style={s.rotulo}>Integridad</Text>
        <Text style={s.linea}>Huella SHA-256 del contenido del contrato (no cambia al firmar):</Text>
        <Text style={s.huella}>{k.huella.toUpperCase()}</Text>
        <Text style={s.linea}>Código de verificación {k.codigo} · {d.urlVerificacion}</Text>
      </View>

      <Text style={[s.h2, { marginTop: 6 }]}>Historial</Text>
      {hitos.map((e) => (
        <View key={e.id} style={s.hito} wrap={false}>
          <Text style={s.hora}>{horaLaPaz(e.en)}</Text>
          <Text style={s.textoHito}>{(TEXTO_EVENTO[e.tipo] ?? (() => e.tipo))(e.detalle ?? {})}</Text>
        </View>
      ))}

      <View style={s.pie} fixed>
        <Text>Constancia del contrato N.º {k.numero}</Text>
        <Text>{k.contenido.partes.vendedor}</Text>
        <Text render={({ pageNumber, totalPages }) => `Hoja ${pageNumber} de ${totalPages}`} />
      </View>
    </Page>
  );
}

export async function pdfContrato(d: DatosPdfContrato): Promise<Buffer> {
  // Documento con huella que se guarda o se envía al cliente: sin los datos reales de la empresa no se arma.
  const m = await marcaPdf({ copiaFija: true });
  return renderToBuffer(
    <Document title={`Contrato ${d.contrato.numero} · ${d.contrato.contenido.partes.comprador}`} author={d.contrato.contenido.partes.vendedor}
      creator="Panel Reynales" producer="Panel Reynales" language="es">
      <HojaContrato d={d} m={m} />
      <HojaConstancia d={d} m={m} />
    </Document>,
  );
}
