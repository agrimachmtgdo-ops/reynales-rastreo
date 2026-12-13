import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import type { Empresa } from '@/lib/empresaDatos';
import { numeroTexto } from '@/lib/acopioCalidad';
import {
  fechaCorta, montoTexto, numeroLiquidacion, precioTexto, RECLASIFICACIONES, textoDescuentoLinea, textoEstadoLiquidacion, type Moneda,
} from '@/lib/acopioLiquidacion';
import type { LiquidacionDetalle } from '@/lib/acopioLiquidacionServidor';
import { textoPlazoPago, venceDesdeAprobacion } from '@/lib/acopioPagos';
import { marcaPdf } from './marca';

/**
 * Fase 1 · C · Liquidación a un productor de maní en PDF (carta): datos de la empresa, del productor, una fila por
 * microlote (calibre pagado, precio, descuentos e importe redondeado), totales en las dos monedas y firmas. Mientras no
 * está aprobada sale marcada como BORRADOR o EN REVISIÓN; una anulada, ANULADA.
 */

Font.registerHyphenationCallback((palabra) => [palabra]);

const C = { dorado: '#e2a900', verdeOscuro: '#007a33', gris: '#5f6b66', borde: '#dfe5e2', texto: '#1a2420', verdeClaro: '#e3f4e9', rojo: '#a3261b' };

const s = StyleSheet.create({
  pagina: { paddingTop: 26, paddingBottom: 34, paddingHorizontal: 32, fontFamily: 'Helvetica', fontSize: 8.5, color: C.texto, lineHeight: 1.3 },
  cabeza: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'flex-start', paddingBottom: 6, borderBottomWidth: 2, borderBottomColor: C.dorado, marginBottom: 8 },
  empresa: { flexDirection: 'row', gap: 8, alignItems: 'center', maxWidth: 340 },
  logo: { width: 80, height: 30, objectFit: 'contain' },
  razon: { fontFamily: 'Helvetica-Bold', fontSize: 9.5 },
  datoEmpresa: { fontSize: 7, color: C.gris },
  titulo: { alignItems: 'flex-end' },
  h1: { fontFamily: 'Helvetica-Bold', fontSize: 12 },
  numero: { fontFamily: 'Helvetica-Bold', fontSize: 13, color: C.verdeOscuro, marginTop: 2 },
  marca: { fontFamily: 'Helvetica-Bold', fontSize: 11, color: C.rojo, marginTop: 2 },
  datos: { flexDirection: 'row', flexWrap: 'wrap', borderWidth: 1, borderColor: C.borde, borderRadius: 3, marginBottom: 8 },
  dato: { width: '33.33%', paddingVertical: 4, paddingHorizontal: 6, borderBottomWidth: 1, borderBottomColor: C.borde },
  rotulo: { fontSize: 6.8, color: C.gris, fontFamily: 'Helvetica-Bold' },
  valor: { fontSize: 9, marginTop: 1 },
  tabla: { borderWidth: 1, borderColor: C.borde, marginBottom: 8 },
  filaCabeza: { flexDirection: 'row', backgroundColor: C.verdeClaro },
  th: { fontFamily: 'Helvetica-Bold', color: C.verdeOscuro, fontSize: 7, paddingVertical: 3, paddingHorizontal: 4 },
  fila: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde },
  td: { paddingVertical: 2.5, paddingHorizontal: 4, fontSize: 7.5 },
  chico: { fontSize: 6.5, color: C.gris },
  der: { textAlign: 'right' },
  totales: { flexDirection: 'row', gap: 6, marginBottom: 8 },
  total: { flex: 1, borderWidth: 1, borderColor: C.borde, borderRadius: 3, padding: 6, alignItems: 'center' },
  totalFuerte: { borderColor: C.verdeOscuro, backgroundColor: C.verdeClaro },
  cifra: { fontFamily: 'Helvetica-Bold', fontSize: 11, marginTop: 2 },
  nota: { fontSize: 7, color: C.gris, marginBottom: 4 },
  aviso: { fontSize: 8, color: C.rojo, borderWidth: 1, borderColor: C.rojo, borderRadius: 3, padding: 5, marginBottom: 6 },
  avisoTitulo: { fontFamily: 'Helvetica-Bold', fontSize: 8 },
  firmas: { flexDirection: 'row', justifyContent: 'space-around', marginTop: 30 },
  firma: { width: 150, borderTopWidth: 1, borderTopColor: C.texto, paddingTop: 3, alignItems: 'center', fontSize: 7.5 },
  pie: { position: 'absolute', left: 32, right: 32, bottom: 14, flexDirection: 'row', justifyContent: 'space-between', fontSize: 6.5, color: C.gris },
});

const hora = (iso: string) => new Intl.DateTimeFormat('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' })
  .format(new Date(iso)).replace(',', '');
const W = { ml: 78, boleta: 40, kg: 52, calibre: 70, precio: 92, desc: 0, importe: 70 };

export async function pdfLiquidacionAcopio(l: LiquidacionDetalle, empresa: Empresa): Promise<Buffer> {
  const m = await marcaPdf();
  const contacto = [empresa.nit && `NIT ${empresa.nit}`, empresa.telefono && `Tel. ${empresa.telefono}`].filter(Boolean).join(' · ');
  const lugar = [empresa.direccion, empresa.ciudad, empresa.pais].filter(Boolean).join(', ');
  const otra: Moneda = l.moneda === 'USD' ? 'BOB' : 'USD';
  const dato = (rotulo: string, valor: string | null | undefined) => (
    <View style={s.dato}><Text style={s.rotulo}>{rotulo}</Text><Text style={s.valor}>{valor || '—'}</Text></View>
  );
  const marca = l.estado === 'aprobada' ? null : textoEstadoLiquidacion(l.estado).toUpperCase();
  const abiertas = l.alertas.filter((a) => !a.resuelta);
  const tcTexto = l.tipo_cambio_fuente === 'manual'
    ? `${numeroTexto(l.tipo_cambio)} Bs por USD, escrito a mano (${l.tipo_cambio_motivo ?? '—'})${l.tipo_cambio_oficial != null && l.tipo_cambio_oficial_fecha
      ? ` · oficial ${numeroTexto(l.tipo_cambio_oficial)} del ${fechaCorta(l.tipo_cambio_oficial_fecha)}` : ' · sin tipo de cambio oficial cargado'}`
    : `${numeroTexto(l.tipo_cambio)} Bs por USD, cargado del ${l.tipo_cambio_fecha ? fechaCorta(l.tipo_cambio_fecha) : '—'}`;
  return renderToBuffer(
    <Document title={`Liquidación ${numeroLiquidacion(l.numero)}`} author={l.preparado.nombre} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" style={s.pagina}>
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
            <Text style={s.h1}>LIQUIDACIÓN DE ACOPIO</Text>
            <Text style={s.numero}>{numeroLiquidacion(l.numero)}</Text>
            {marca && <Text style={s.marca}>{marca}</Text>}
          </View>
        </View>

        <View style={s.datos}>
          {dato('Productor', `${l.productor.nombre} (${l.productor.codigo})`)}
          {dato('CI o NIT', l.productor.documento)}
          {dato('Comunidad · Municipio', [l.productor.zona, l.productor.municipio].filter(Boolean).join(' · '))}
          {dato('Fecha', fechaCorta(l.fecha))}
          {dato('Boletas', l.boletas.map((b) => `${b.numero} (${fechaCorta(b.fecha)})`).join(', '))}
          {dato('Tipo de cambio', tcTexto)}
          {/* Plazo de pago (al contado o a crédito) y, aprobada, su vencimiento. */}
          {l.plazo && dato('Pago', `${textoPlazoPago(l.plazo.dias)}${l.aprobado && l.plazo.dias != null
            ? ` · vence el ${fechaCorta(venceDesdeAprobacion(l.aprobado.en, l.plazo.dias) ?? '')}` : ''}`)}
        </View>

        {abiertas.length > 0 && (
          <View style={s.aviso} wrap={false}>
            <Text style={s.avisoTitulo}>ATENCIÓN: CAMBIÓ UN MICROLOTE DE ESTA LIQUIDACIÓN{l.estado === 'aprobada' ? ' DESPUÉS DE APROBARLA' : ''}</Text>
            {abiertas.map((a) => <Text key={a.id}>{a.texto}</Text>)}
          </View>
        )}
        {l.tipo_cambio_aviso ? <View style={s.aviso} wrap={false}><Text>{l.tipo_cambio_aviso}</Text></View> : null}
        {l.sinSeparacion ? (
          <View style={s.aviso} wrap={false}>
            <Text>Sin separación de funciones: la aprobó el administrador, que también la preparó, recalculó o envió a revisión.</Text>
          </View>
        ) : null}

        <View style={s.tabla}>
          <View style={s.filaCabeza} fixed>
            <Text style={[s.th, { width: W.ml }]}>Microlote</Text>
            <Text style={[s.th, { width: W.boleta }]}>Boleta</Text>
            <Text style={[s.th, { width: W.kg }, s.der]}>Kg</Text>
            <Text style={[s.th, { width: W.calibre }]}>Calibre</Text>
            <Text style={[s.th, { width: W.precio }]}>Precio</Text>
            <Text style={[s.th, { flex: 1 }]}>Descuentos</Text>
            <Text style={[s.th, { width: W.importe }, s.der]}>Importe</Text>
          </View>
          {l.lineas.map((x) => (
            <View key={x.orden} style={s.fila} wrap={false}>
              <Text style={[s.td, { width: W.ml }]}>{x.codigo}</Text>
              <Text style={[s.td, { width: W.boleta }]}>{x.boleta_numero}</Text>
              <View style={[s.td, { width: W.kg }]}>
                <Text style={s.der}>{numeroTexto(x.kg)}</Text>
                {x.kg_descontados > 0 ? <Text style={[s.chico, s.der]}>−{numeroTexto(x.kg_descontados)} ({numeroTexto(x.pct_descontado)} %)</Text> : null}
              </View>
              <View style={[s.td, { width: W.calibre }]}>
                <Text>{x.clase_declarada ?? '—'}{x.clase_liquidada && x.clase_liquidada !== x.clase_declarada ? ` → ${x.clase_liquidada}` : ''}</Text>
                <Text style={s.chico}>{RECLASIFICACIONES[x.reclasificacion] ?? x.reclasificacion}</Text>
              </View>
              <View style={[s.td, { width: W.precio }]}>
                {x.tramos.length === 0 ? <Text>—</Text> : x.tramos.map((t, i) => (
                  <Text key={i}>{x.tramos.length > 1 ? `${t.codigo ?? '—'} ${numeroTexto(t.kg)} kg: ` : ''}{precioTexto(t.precio_kg, t.moneda)}{t.pactado ? ' (pactado)' : ''}</Text>
                ))}
              </View>
              <View style={[s.td, { flex: 1 }]}>
                {x.descuentos.filter((d) => d.aplica || d.exento).map((d) => <Text key={d.regla}>{textoDescuentoLinea(d)}</Text>)}
                {x.pct_descontado > 0 ? <Text style={s.chico}>Descontado: {numeroTexto(x.pct_descontado)} % de los kg; se pagan {numeroTexto(x.kg_pagados)} kg.</Text> : null}
              </View>
              <Text style={[s.td, { width: W.importe }, s.der]}>{montoTexto(x.importe, l.moneda)}</Text>
            </View>
          ))}
        </View>

        <View style={s.totales} wrap={false}>
          <View style={s.total}><Text style={s.rotulo}>KG LIQUIDADOS</Text><Text style={s.cifra}>{numeroTexto(l.total_kg)} kg</Text></View>
          <View style={[s.total, s.totalFuerte]}><Text style={s.rotulo}>TOTAL A PAGAR</Text><Text style={s.cifra}>{montoTexto(l.total, l.moneda)}</Text></View>
          <View style={s.total}><Text style={s.rotulo}>EQUIVALENTE</Text><Text style={s.cifra}>{montoTexto(l.total_otra_moneda, otra)}</Text></View>
        </View>
        <Text style={s.nota}>
          Cada línea se redondea a 2 decimales; el total es la suma de las líneas. Precios por calibre vigentes en la fecha de cada boleta; los de la otra moneda
          se convierten con el tipo de cambio de la liquidación. Un descuento por porcentaje descuenta ese % de los kg por cada punto que el análisis pasa el
          umbral (tope 100 %). Los microlotes rechazados no se pagan.
          {l.anulada ? ` Anulada el ${hora(l.anulada.en)} por ${l.anulada.nombre}: ${l.anulada.motivo}` : ''}
        </Text>
        {l.observaciones ? <Text style={s.nota}>Observaciones: {l.observaciones}</Text> : null}

        <View style={s.firmas} wrap={false}>
          <View style={s.firma}><Text>Preparó · {l.preparado.nombre}</Text></View>
          <View style={s.firma}><Text>Aprobó{l.aprobado ? ` · ${l.aprobado.nombre}` : ''}</Text></View>
          <View style={s.firma}><Text>Productor · conforme</Text></View>
        </View>

        <View style={s.pie} fixed>
          <Text>{m.nombre} · {l.aprobado ? `Aprobada el ${hora(l.aprobado.en)}` : `Calculada el ${hora(l.calculado.en)}`}</Text>
          <Text render={({ pageNumber, totalPages }) => `Página ${pageNumber} de ${totalPages}`} />
        </View>
      </Page>
    </Document>,
  );
}
