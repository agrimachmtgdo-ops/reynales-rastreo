import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import type { Empresa } from '@/lib/empresaDatos';
import { numeroTexto } from '@/lib/acopioCalidad';
import { fechaCorta, MONEDAS, type Moneda } from '@/lib/acopioLiquidacion';
import {
  centavosTexto, estadoDeCuenta, numeroComprobante, saldosPorMoneda, textoMedio, textoTipoCambio, TIPOS_PAGO,
} from '@/lib/acopioPagos';
import type { CuentaProductor, PagoDetalle, Productor } from '@/lib/acopioPagosServidor';
import { marcaPdf } from './marca';

/**
 * Fase 1 · D · PDF de los pagos a productores de maní (carta), con los datos de la empresa de esta base:
 *  · comprobante de un pago o anticipo (a qué liquidaciones se aplicó, firmas de quien entrega y quien recibe); uno
 *    anulado sale marcado ANULADO con su motivo.
 *  · estado de cuenta de un productor: liquidaciones con su saldo, movimientos en orden y saldo por moneda.
 * La app registra pagos: no mueve dinero.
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
  subtitulo: { fontFamily: 'Helvetica-Bold', fontSize: 9, color: C.verdeOscuro, marginBottom: 3 },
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
  firmas: { flexDirection: 'row', justifyContent: 'space-around', marginTop: 36 },
  firma: { width: 170, borderTopWidth: 1, borderTopColor: C.texto, paddingTop: 3, alignItems: 'center', fontSize: 7.5 },
  pie: { position: 'absolute', left: 32, right: 32, bottom: 14, flexDirection: 'row', justifyContent: 'space-between', fontSize: 6.5, color: C.gris },
});

const hora = (iso: string) => new Intl.DateTimeFormat('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' })
  .format(new Date(iso)).replace(',', '');
const textoLiq = (n: number) => `L-${String(n).padStart(5, '0')}`;

type Marca = Awaited<ReturnType<typeof marcaPdf>>;

function Cabeza({ m, empresa, titulo, numero, marca }: { m: Marca; empresa: Empresa; titulo: string; numero: string; marca?: string | null }) {
  const contacto = [empresa.nit && `NIT ${empresa.nit}`, empresa.telefono && `Tel. ${empresa.telefono}`].filter(Boolean).join(' · ');
  const lugar = [empresa.direccion, empresa.ciudad, empresa.pais].filter(Boolean).join(', ');
  return (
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
        <Text style={s.h1}>{titulo}</Text>
        <Text style={s.numero}>{numero}</Text>
        {marca && <Text style={s.marca}>{marca}</Text>}
      </View>
    </View>
  );
}

const Dato = ({ rotulo, valor }: { rotulo: string; valor: string | null | undefined }) => (
  <View style={s.dato}><Text style={s.rotulo}>{rotulo}</Text><Text style={s.valor}>{valor || '—'}</Text></View>
);
const datosProductor = (p: Productor) => (
  <>
    <Dato rotulo="Productor" valor={`${p.nombre} (${p.codigo})`} />
    <Dato rotulo="CI o NIT" valor={p.documento} />
    <Dato rotulo="Comunidad · Municipio" valor={[p.zona, p.municipio].filter(Boolean).join(' · ')} />
  </>
);

/** Comprobante de un pago o anticipo. */
export async function pdfComprobantePagoAcopio(d: PagoDetalle, empresa: Empresa): Promise<Buffer> {
  const m = await marcaPdf();
  const p = d.pago;
  const aplicadas = d.aplicaciones.filter((a) => !a.anulada_en);
  // Uno escrito a mano sale con el oficial al lado (y «fuera de banda» si se apartó o no había oficial vigente).
  const tc = textoTipoCambio(p);
  return renderToBuffer(
    <Document title={`Comprobante ${numeroComprobante(p.numero)}`} author={p.registradoPor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" style={s.pagina}>
        <Cabeza m={m} empresa={empresa} titulo={p.tipo === 'anticipo' ? 'ANTICIPO A PRODUCTOR' : 'PAGO A PRODUCTOR'} numero={numeroComprobante(p.numero)}
          marca={p.anulado_en ? 'ANULADO' : null} />
        <View style={s.datos}>
          {datosProductor(d.productor)}
          <Dato rotulo="Fecha del pago" valor={`${fechaCorta(p.fecha)}${p.fecha_atrasada ? ' (fecha atrasada, autorizada)' : ''}`} />
          <Dato rotulo="Medio" valor={`${textoMedio(p.medio)}${p.referencia ? ` · ${p.referencia}` : ''}`} />
          <Dato rotulo="Tipo de cambio" valor={tc ?? 'Sin tipo de cambio'} />
        </View>
        {(p.tc_fuera_banda || p.tipoCambioPuestoPor) && (
          <Text style={s.nota}>
            {p.tc_fuera_banda ? 'Tipo de cambio fuera de la banda de tesorería (o sin oficial vigente a la fecha del pago): lo registró quien decide. ' : ''}
            {p.tipoCambioPuestoPor && p.tipo_cambio_puesto_en ? `Tipo de cambio puesto después por ${p.tipoCambioPuestoPor} el ${hora(p.tipo_cambio_puesto_en)}.` : ''}
          </Text>
        )}
        {p.anulado_en && (
          <View style={s.aviso} wrap={false}>
            <Text>Anulado el {hora(p.anulado_en)} por {p.anuladoPor}: {p.anulado_motivo}{p.anulado_sin_separacion ? ' (sin separación de funciones: lo anuló el administrador que lo registró)' : ''}</Text>
          </View>
        )}
        <View style={s.totales} wrap={false}>
          <View style={[s.total, s.totalFuerte]}><Text style={s.rotulo}>{p.tipo === 'anticipo' ? 'ANTICIPO' : 'MONTO PAGADO'}</Text><Text style={s.cifra}>{centavosTexto(p.monto_cts, p.moneda)}</Text></View>
          <View style={s.total}><Text style={s.rotulo}>APLICADO A LIQUIDACIONES</Text><Text style={s.cifra}>{centavosTexto(p.monto_cts - p.disponible_cts, p.moneda)}</Text></View>
          <View style={s.total}><Text style={s.rotulo}>SIN APLICAR (A CUENTA)</Text><Text style={s.cifra}>{centavosTexto(p.disponible_cts, p.moneda)}</Text></View>
        </View>
        {d.aplicaciones.length > 0 && (
          <>
            <Text style={s.subtitulo}>Liquidaciones que paga</Text>
            <View style={s.tabla}>
              <View style={s.filaCabeza} fixed>
                <Text style={[s.th, { width: 70 }]}>Liquidación</Text>
                <Text style={[s.th, { width: 90 }, s.der]}>Del pago</Text>
                <Text style={[s.th, { width: 90 }, s.der]}>Abonado</Text>
                <Text style={[s.th, { flex: 1 }]}>Detalle</Text>
              </View>
              {d.aplicaciones.map((a) => (
                <View key={a.id} style={s.fila} wrap={false}>
                  <Text style={[s.td, { width: 70 }]}>{textoLiq(a.liquidacion)}</Text>
                  <Text style={[s.td, { width: 90 }, s.der]}>{centavosTexto(a.monto_pago_cts, p.moneda)}</Text>
                  <Text style={[s.td, { width: 90 }, s.der]}>{centavosTexto(a.monto_cts, a.moneda_cuenta)}</Text>
                  <Text style={[s.td, { flex: 1 }]}>
                    {a.tipo_cambio != null ? `TC ${numeroTexto(a.tipo_cambio)} · ` : ''}{a.al_registrar ? 'Al registrar' : `Aplicado el ${hora(a.aplicado_en)}`}
                    {a.anulada_en ? ` · ANULADA el ${hora(a.anulada_en)}: ${a.anulada_motivo ?? ''}` : ''}
                  </Text>
                </View>
              ))}
            </View>
          </>
        )}
        {aplicadas.length === 0 && p.tipo === 'anticipo' && !p.anulado_en && (
          <Text style={s.nota}>Anticipo a cuenta de las próximas liquidaciones: se descuenta de ellas cuando se aplica.</Text>
        )}
        {p.observaciones ? <Text style={s.nota}>Observaciones: {p.observaciones}</Text> : null}
        <Text style={s.nota}>
          Este comprobante deja constancia del pago registrado en el sistema; el dinero se entrega o transfiere fuera del sistema. Montos en
          {' '}{MONEDAS[p.moneda as Moneda].texto.toLowerCase()}; lo abonado a una liquidación en la otra moneda se convierte con el tipo de cambio del pago.
        </Text>
        <View style={s.firmas} wrap={false}>
          <View style={s.firma}><Text>Entregó · {p.registradoPor}</Text></View>
          <View style={s.firma}><Text>Recibí conforme · {d.productor.nombre}</Text></View>
        </View>
        <View style={s.pie} fixed>
          <Text>{m.nombre} · Registrado el {hora(p.registrado_en)} por {p.registradoPor}</Text>
          <Text render={({ pageNumber, totalPages }) => `Página ${pageNumber} de ${totalPages}`} />
        </View>
      </Page>
    </Document>,
  );
}

/** Estado de cuenta de un productor a la fecha. */
export async function pdfEstadoCuentaAcopio(d: CuentaProductor, empresa: Empresa, generado: string): Promise<Buffer> {
  const m = await marcaPdf();
  const saldos = saldosPorMoneda(d.cuentas, d.pagos, d.aplicaciones);
  const movimientos = estadoDeCuenta(d.cuentas, d.pagos, d.aplicaciones);
  const monedas = (['USD', 'BOB'] as Moneda[]).filter((x) => movimientos.some((v) => v.cambio[x] !== undefined));
  // Por pagar, y también las ya pagadas con avisos sin resolver (un microlote cambió después de aprobarlas).
  const abiertas = d.cuentas.filter((c) => c.estado === 'vigente' && (c.saldo_cts > 0 || !!c.avisos));
  return renderToBuffer(
    <Document title={`Estado de cuenta ${d.productor.codigo}`} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" style={s.pagina}>
        <Cabeza m={m} empresa={empresa} titulo="ESTADO DE CUENTA DEL PRODUCTOR" numero={d.productor.codigo} />
        <View style={s.datos}>
          {datosProductor(d.productor)}
        </View>
        <View style={s.totales} wrap={false}>
          {saldos.length === 0 && <View style={s.total}><Text style={s.rotulo}>SALDO</Text><Text style={s.cifra}>Sin movimientos</Text></View>}
          {saldos.map((x) => (
            <View key={x.moneda} style={[s.total, s.totalFuerte]}>
              <Text style={s.rotulo}>SALDO EN {MONEDAS[x.moneda].simbolo.toUpperCase()}</Text>
              <Text style={s.cifra}>{centavosTexto(x.saldo, x.moneda)}</Text>
              <Text style={s.chico}>Por pagar {centavosTexto(x.porPagar, x.moneda)} · a favor {centavosTexto(x.aFavor, x.moneda)}</Text>
            </View>
          ))}
        </View>
        <Text style={s.nota}>Saldo positivo: la empresa debe al productor. Negativo: anticipos o pagos de más a favor de la empresa.</Text>

        {abiertas.length > 0 && (
          <>
            <Text style={s.subtitulo}>Liquidaciones por pagar o con avisos</Text>
            <View style={s.tabla}>
              <View style={s.filaCabeza} fixed>
                <Text style={[s.th, { width: 70 }]}>Liquidación</Text>
                <Text style={[s.th, { width: 60 }]}>Fecha</Text>
                <Text style={[s.th, { width: 90 }, s.der]}>Monto</Text>
                <Text style={[s.th, { width: 90 }, s.der]}>Saldo</Text>
                <Text style={[s.th, { width: 60 }]}>Vence</Text>
                <Text style={[s.th, { flex: 1 }]}>Avisos</Text>
              </View>
              {abiertas.map((c) => (
                <View key={c.id} style={s.fila} wrap={false}>
                  <Text style={[s.td, { width: 70 }]}>{textoLiq(c.numero)}</Text>
                  <Text style={[s.td, { width: 60 }]}>{fechaCorta(c.fecha)}</Text>
                  <Text style={[s.td, { width: 90 }, s.der]}>{centavosTexto(c.monto_cts, c.moneda)}</Text>
                  <Text style={[s.td, { width: 90 }, s.der]}>{centavosTexto(c.saldo_cts, c.moneda)}</Text>
                  <Text style={[s.td, { width: 60 }]}>{c.vence_el ? fechaCorta(c.vence_el) : 'Sin plazo'}</Text>
                  <Text style={[s.td, { flex: 1 }, c.avisos ? { color: C.rojo } : {}]}>{c.avisos ? `${c.saldo_cts === 0 ? 'PAGADA CON AVISO: ' : ''}${c.avisos}` : ''}</Text>
                </View>
              ))}
            </View>
          </>
        )}

        <Text style={s.subtitulo}>Movimientos</Text>
        <View style={s.tabla}>
          <View style={s.filaCabeza} fixed>
            <Text style={[s.th, { width: 52 }]}>Fecha</Text>
            <Text style={[s.th, { flex: 1 }]}>Movimiento</Text>
            {monedas.map((x) => <Text key={x} style={[s.th, { width: 66 }, s.der]}>{MONEDAS[x].simbolo}</Text>)}
            {monedas.map((x) => <Text key={`s${x}`} style={[s.th, { width: 70 }, s.der]}>Saldo {MONEDAS[x].simbolo}</Text>)}
          </View>
          {movimientos.length === 0 && <View style={s.fila}><Text style={s.td}>Sin movimientos.</Text></View>}
          {movimientos.map((v, i) => (
            <View key={i} style={s.fila} wrap={false}>
              <Text style={[s.td, { width: 52 }]}>{fechaCorta(v.fecha)}</Text>
              <View style={[s.td, { flex: 1 }]}>
                <Text>{v.concepto}</Text>
                {v.detalle ? <Text style={s.chico}>{v.detalle}</Text> : null}
              </View>
              {monedas.map((x) => <Text key={x} style={[s.td, { width: 66 }, s.der]}>{v.cambio[x] ? centavosTexto(v.cambio[x]!, x) : ''}</Text>)}
              {monedas.map((x) => <Text key={`s${x}`} style={[s.td, { width: 70 }, s.der]}>{v.saldo[x] !== undefined ? centavosTexto(v.saldo[x]!, x) : ''}</Text>)}
            </View>
          ))}
        </View>
        <Text style={s.nota}>
          Liquidación aprobada: suma. Pago o anticipo: resta en su moneda. Un pago aplicado a una liquidación en la otra moneda pasa de una moneda a la otra con el
          tipo de cambio del pago. Las anulaciones restan o suman el día que se anulan. Pagos registrados en el sistema: el dinero se entrega o transfiere fuera de él.
        </Text>
        <View style={s.firmas} wrap={false}>
          <View style={s.firma}><Text>Tesorería</Text></View>
          <View style={s.firma}><Text>Productor · conforme</Text></View>
        </View>
        <View style={s.pie} fixed>
          <Text>{m.nombre} · Estado de cuenta al {hora(generado)}</Text>
          <Text render={({ pageNumber, totalPages }) => `Página ${pageNumber} de ${totalPages}`} />
        </View>
      </Page>
    </Document>,
  );
}
