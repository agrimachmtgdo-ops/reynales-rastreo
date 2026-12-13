import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import type { Empresa } from '@/lib/empresaDatos';
import { fechaBoleta, kgTexto, numeroBoleta, taraDistinta } from '@/lib/acopio';
import { marcaPdf } from './marca';

/**
 * Fase 1 · A · Boleta de acopio de maní en PDF (media carta): datos de la empresa (tabla empresa), número, productor,
 * producto, pesadas, bruto, tara de sacos y neto, con espacio para las firmas. Una anulada sale marcada «ANULADA».
 */

Font.registerHyphenationCallback((palabra) => [palabra]);

const C = { dorado: '#e2a900', verdeOscuro: '#007a33', gris: '#5f6b66', borde: '#dfe5e2', texto: '#1a2420', claro: '#f4f6f5', verdeClaro: '#e3f4e9', rojo: '#a3261b' };

const s = StyleSheet.create({
  pagina: { paddingTop: 24, paddingBottom: 30, paddingHorizontal: 30, fontFamily: 'Helvetica', fontSize: 8.5, color: C.texto, lineHeight: 1.3 },
  cabeza: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'flex-start', paddingBottom: 6, borderBottomWidth: 2, borderBottomColor: C.dorado, marginBottom: 8 },
  empresa: { flexDirection: 'row', gap: 8, alignItems: 'center', maxWidth: 330 },
  logo: { width: 80, height: 30, objectFit: 'contain' },
  razon: { fontFamily: 'Helvetica-Bold', fontSize: 9.5 },
  datoEmpresa: { fontSize: 7, color: C.gris },
  titulo: { alignItems: 'flex-end' },
  h1: { fontFamily: 'Helvetica-Bold', fontSize: 12 },
  numero: { fontFamily: 'Helvetica-Bold', fontSize: 13, color: C.verdeOscuro, marginTop: 2 },
  anulada: { fontFamily: 'Helvetica-Bold', fontSize: 11, color: C.rojo, marginTop: 2 },
  datos: { flexDirection: 'row', flexWrap: 'wrap', borderWidth: 1, borderColor: C.borde, borderRadius: 3, marginBottom: 8 },
  dato: { width: '50%', paddingVertical: 4, paddingHorizontal: 6, borderBottomWidth: 1, borderBottomColor: C.borde },
  rotulo: { fontSize: 6.8, color: C.gris, fontFamily: 'Helvetica-Bold' },
  valor: { fontSize: 9, marginTop: 1 },
  tabla: { borderWidth: 1, borderColor: C.borde, marginBottom: 8 },
  filaCabeza: { flexDirection: 'row', backgroundColor: C.verdeClaro },
  th: { fontFamily: 'Helvetica-Bold', color: C.verdeOscuro, fontSize: 7.5, paddingVertical: 3, paddingHorizontal: 5 },
  fila: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde },
  td: { paddingVertical: 2.5, paddingHorizontal: 5, fontSize: 8 },
  der: { textAlign: 'right' },
  totales: { flexDirection: 'row', gap: 6, marginBottom: 8 },
  total: { flex: 1, borderWidth: 1, borderColor: C.borde, borderRadius: 3, padding: 6, alignItems: 'center' },
  totalNeto: { borderColor: C.verdeOscuro, backgroundColor: C.verdeClaro },
  cifra: { fontFamily: 'Helvetica-Bold', fontSize: 11, marginTop: 2 },
  nota: { fontSize: 7, color: C.gris, marginBottom: 4 },
  firmas: { flexDirection: 'row', justifyContent: 'space-around', marginTop: 26 },
  firma: { width: 170, borderTopWidth: 1, borderTopColor: C.texto, paddingTop: 3, alignItems: 'center', fontSize: 7.5 },
  pie: { position: 'absolute', left: 30, right: 30, bottom: 14, flexDirection: 'row', justifyContent: 'space-between', fontSize: 6.5, color: C.gris },
});

export interface BoletaPdf {
  numero: number; fecha: string; productor: { nombre: string; codigo: string; documento: string | null; zona: string | null; municipio: string | null };
  producto: string; placa: string | null; observaciones: string | null;
  pesadas: { numero: number; bruto_kg: number; sacos: number }[];
  sacos: number; bruto_kg: number; tara_saco_kg: number; tara_kg: number; neto_kg: number;
  /** Peso de un saco vacío de la configuración al registrarla (si difiere, lo cambió el administrador o gerencia). */
  tara_saco_config_kg: number;
  registradoPor: string; registradoEn: string; anulada: { en: string; motivo: string } | null;
  /** Fase 1 · B · Resumen de la muestra de calidad de la boleta, si la tiene. */
  calidad?: string | null;
}

const hora = (iso: string) => new Intl.DateTimeFormat('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' })
  .format(new Date(iso)).replace(',', '');
const sacosTexto = (n: number) => `${n.toLocaleString('es-BO')} ${n === 1 ? 'saco' : 'sacos'}`;

export async function pdfBoletaAcopio(b: BoletaPdf, empresa: Empresa): Promise<Buffer> {
  const m = await marcaPdf();
  const contacto = [empresa.nit && `NIT ${empresa.nit}`, empresa.telefono && `Tel. ${empresa.telefono}`].filter(Boolean).join(' · ');
  const lugar = [empresa.direccion, empresa.ciudad, empresa.pais].filter(Boolean).join(', ');
  const dato = (rotulo: string, valor: string | null | undefined) => (
    <View style={s.dato}><Text style={s.rotulo}>{rotulo}</Text><Text style={s.valor}>{valor || '—'}</Text></View>
  );
  return renderToBuffer(
    <Document title={`Boleta de acopio ${numeroBoleta(b.numero)}`} author={b.registradoPor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="A5" orientation="landscape" style={s.pagina}>
        <View style={s.cabeza}>
          <View style={s.empresa}>
            {m.logo && <Image src={m.logo} style={s.logo} />}
            <View>
              <Text style={s.razon}>{empresa.razon_social || m.razonSocial}</Text>
              {lugar !== '' && <Text style={s.datoEmpresa}>{lugar}</Text>}
              {contacto !== '' && <Text style={s.datoEmpresa}>{contacto}</Text>}
            </View>
          </View>
          <View style={s.titulo}>
            <Text style={s.h1}>BOLETA DE ACOPIO</Text>
            <Text style={s.numero}>{numeroBoleta(b.numero)}</Text>
            {b.anulada && <Text style={s.anulada}>ANULADA</Text>}
          </View>
        </View>

        <View style={s.datos}>
          {dato('Productor', `${b.productor.nombre} (${b.productor.codigo})`)}
          {dato('CI o NIT', b.productor.documento)}
          {dato('Comunidad', b.productor.zona)}
          {dato('Municipio', b.productor.municipio)}
          {dato('Fecha', fechaBoleta(b.fecha))}
          {dato('Producto', b.producto)}
          {b.placa ? dato('Placa', b.placa) : null}
          {b.observaciones ? dato('Observaciones', b.observaciones) : null}
        </View>

        <View style={s.tabla}>
          <View style={s.filaCabeza}>
            <Text style={[s.th, { width: 60 }]}>Pesada</Text>
            <Text style={[s.th, { flex: 1 }, s.der]}>Sacos</Text>
            <Text style={[s.th, { flex: 1 }, s.der]}>Peso bruto</Text>
          </View>
          {b.pesadas.map((p) => (
            <View key={p.numero} style={s.fila} wrap={false}>
              <Text style={[s.td, { width: 60 }]}>{p.numero}</Text>
              <Text style={[s.td, { flex: 1 }, s.der]}>{p.sacos.toLocaleString('es-BO')}</Text>
              <Text style={[s.td, { flex: 1 }, s.der]}>{kgTexto(p.bruto_kg)}</Text>
            </View>
          ))}
        </View>

        <View style={s.totales} wrap={false}>
          <View style={s.total}><Text style={s.rotulo}>SACOS</Text><Text style={s.cifra}>{b.sacos.toLocaleString('es-BO')}</Text></View>
          <View style={s.total}><Text style={s.rotulo}>PESO BRUTO</Text><Text style={s.cifra}>{kgTexto(b.bruto_kg)}</Text></View>
          <View style={s.total}><Text style={s.rotulo}>TARA DE SACOS</Text><Text style={s.cifra}>{kgTexto(b.tara_kg)}</Text></View>
          <View style={[s.total, s.totalNeto]}><Text style={s.rotulo}>PESO NETO</Text><Text style={s.cifra}>{kgTexto(b.neto_kg)}</Text></View>
        </View>
        <Text style={s.nota}>
          Tara de sacos: {sacosTexto(b.sacos)} × {b.tara_saco_kg.toLocaleString('es-BO', { maximumFractionDigits: 3 })} kg por saco vacío
          {taraDistinta(b) ? ` (distinto de la configuración: ${b.tara_saco_config_kg.toLocaleString('es-BO', { maximumFractionDigits: 3 })} kg)` : ''}.
          {b.anulada ? ` Anulada el ${hora(b.anulada.en)}: ${b.anulada.motivo}` : ''}
        </Text>
        {b.calidad ? <Text style={s.nota}>Calidad de la muestra: {b.calidad}.</Text> : null}

        <View style={s.firmas} wrap={false}>
          <View style={s.firma}><Text>Entregué conforme · Productor</Text></View>
          <View style={s.firma}><Text>Recibí conforme · Planta</Text></View>
        </View>

        <View style={s.pie} fixed>
          <Text>{m.nombre} · Registró {b.registradoPor} el {hora(b.registradoEn)}</Text>
          <Text render={({ pageNumber, totalPages }) => `Página ${pageNumber} de ${totalPages}`} />
        </View>
      </Page>
    </Document>,
  );
}
