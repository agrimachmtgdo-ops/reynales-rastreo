import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import { esMateriaPrima, NOMBRE_RUBRO, placaTexto, RUBROS, resumenRubro, type CastigoRubro, type Recepcion } from '@/lib/recepciones';
import {
  NOMBRE_EVENTO, condicionesYRechazos, dec1, dec2, humedadPorTramo, kgEntero, liquidoDe, minutosEnPlanta, pct1, porGrupo, problemasTexto, recibida,
  registroControl, resumenAditivos, rubroPrincipal, textoDecision, textoMinutos, tiempos, toneladas, totales,
  type MetasRecepcion, type RecepcionReporte, type Totales,
} from '@/lib/recepcionesReportes';
import { marcaPdf, type MarcaPdf } from './marca';

/**
 * RR1–RR2 · PDF tamaño carta de los reportes de recepciones: logo, filtros usados, fecha y autor.
 *  - pdfResumenRecepciones: cifras, por producto, descuento por rubro y detalle por camión.
 *  - pdfRankingProveedores: ranking por peso líquido.
 *  - pdfResumenProveedor: «Resumen del proveedor» con firmas (documento informativo en kg, no es una liquidación).
 */

Font.registerHyphenationCallback((palabra) => [palabra]);

const C = { cafe: '#5a371b', dorado: '#e2a900', verde: '#00963f', verdeOscuro: '#007a33', gris: '#5f6b66', borde: '#dfe5e2', texto: '#1a2420', claro: '#f4f6f5', verdeClaro: '#e3f4e9', oro: '#8a5a00', rojo: '#a3261b' };

const s = StyleSheet.create({
  pagina: { paddingTop: 30, paddingBottom: 46, paddingHorizontal: 34, fontFamily: 'Helvetica', fontSize: 8.5, color: C.texto, lineHeight: 1.3 },
  cabeza: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', paddingBottom: 8, borderBottomWidth: 2, borderBottomColor: C.dorado, marginBottom: 10 },
  logo: { width: 110, height: 35, objectFit: 'contain' },
  titulo: { alignItems: 'flex-end', maxWidth: 360 },
  h1: { fontFamily: 'Helvetica-Bold', fontSize: 14, color: C.texto },
  sub: { fontSize: 7.5, color: C.gris, textAlign: 'right', marginTop: 2 },
  filtros: { backgroundColor: C.claro, borderRadius: 3, paddingVertical: 5, paddingHorizontal: 8, marginBottom: 10, fontSize: 7.5, color: C.gris },
  cifras: { flexDirection: 'row', gap: 6, marginBottom: 10 },
  cifra: { flex: 1, borderWidth: 1, borderColor: C.borde, borderTopWidth: 3, borderTopColor: C.verde, borderRadius: 3, padding: 6 },
  cifraRotulo: { fontSize: 7, color: C.gris, fontFamily: 'Helvetica-Bold' },
  cifraValor: { fontSize: 13, fontFamily: 'Helvetica-Bold', marginTop: 3, marginBottom: 3, lineHeight: 1.15 },
  cifraPie: { fontSize: 6.8, color: C.gris, marginTop: 1 },
  h2: { fontFamily: 'Helvetica-Bold', fontSize: 9.5, color: C.verdeOscuro, marginTop: 6, marginBottom: 4 },
  tabla: { borderWidth: 1, borderColor: C.borde, marginBottom: 6 },
  filaCabeza: { flexDirection: 'row', backgroundColor: C.verdeClaro },
  th: { fontFamily: 'Helvetica-Bold', color: C.verdeOscuro, fontSize: 7.2, paddingVertical: 3, paddingHorizontal: 4 },
  fila: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde },
  td: { paddingVertical: 3, paddingHorizontal: 4, fontSize: 7.6 },
  filaPie: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde, backgroundColor: C.claro },
  tf: { fontFamily: 'Helvetica-Bold', paddingVertical: 3, paddingHorizontal: 4, fontSize: 7.6 },
  der: { textAlign: 'right' },
  dosCol: { flexDirection: 'row', gap: 10 },
  col: { flex: 1 },
  caja: { borderWidth: 1, borderColor: C.borde, borderRadius: 3, padding: 8, marginBottom: 10, flexDirection: 'row', justifyContent: 'space-between' },
  cajaNombre: { fontFamily: 'Helvetica-Bold', fontSize: 12 },
  cajaDato: { alignItems: 'flex-end' },
  nota: { fontSize: 7, color: C.gris, marginTop: 6 },
  firmas: { flexDirection: 'row', gap: 40, marginTop: 40 },
  firma: { flex: 1, alignItems: 'center', paddingTop: 4, borderTopWidth: 1, borderTopColor: C.texto },
  firmaCargo: { fontSize: 7, color: C.gris },
  pie: { position: 'absolute', left: 34, right: 34, bottom: 22, flexDirection: 'row', justifyContent: 'space-between', paddingTop: 4, borderTopWidth: 1, borderTopColor: C.borde, fontSize: 7, color: C.gris },
  oro: { color: C.oro },
  rojo: { color: C.rojo },
  fuerte: { fontFamily: 'Helvetica-Bold' },
});

export interface Encabezado { titulo: string; filtros: string; autor: string; emitido: string }

function Cabeza({ e, m }: { e: Encabezado; m: MarcaPdf }) {
  return (
    <>
      <View style={s.cabeza} fixed>
        {/* eslint-disable-next-line jsx-a11y/alt-text */}
        {m.logo ? <Image style={s.logo} src={m.logo} /> : null}
        <View style={s.titulo}>
          <Text style={s.h1}>{e.titulo}</Text>
          <Text style={s.sub}>{m.nombre} · Recepciones de planta · cifras en kg</Text>
        </View>
      </View>
      <Text style={s.filtros}>{e.filtros} · Emitido {e.emitido} por {e.autor}</Text>
    </>
  );
}

function Pie({ e }: { e: Encabezado }) {
  return (
    <View style={s.pie} fixed>
      <Text>{e.titulo} · {e.emitido}</Text>
      <Text render={({ pageNumber, totalPages }) => `Hoja ${pageNumber} de ${totalPages}`} />
    </View>
  );
}

/** Tabla simple: columnas con ancho (puntos o flex) y alineación. */
type Col = { t: string; w?: number; der?: boolean };
function Tabla({ cols, filas, pie }: { cols: Col[]; filas: (string | number)[][]; pie?: (string | number)[] }) {
  const est = (c: Col) => [c.w ? { width: c.w } : { flex: 1 }, c.der ? s.der : {}];
  return (
    <View style={s.tabla}>
      <View style={s.filaCabeza} fixed>{cols.map((c, i) => <Text key={i} style={[s.th, ...est(c)]}>{c.t}</Text>)}</View>
      {filas.map((f, k) => (
        <View key={k} style={s.fila} wrap={false}>{cols.map((c, i) => <Text key={i} style={[s.td, ...est(c)]}>{String(f[i] ?? '')}</Text>)}</View>
      ))}
      {pie && <View style={s.filaPie} wrap={false}>{cols.map((c, i) => <Text key={i} style={[s.tf, ...est(c)]}>{String(pie[i] ?? '')}</Text>)}</View>}
    </View>
  );
}

const grado = (g: number | null) => (g == null ? '—' : dec2(g));
const gradoFila = (r: Recepcion) => (recibida(r) && Number(r.neto_kg) > 0 ? (r.grado != null ? Number(r.grado) : (100 * liquidoDe(r)) / Number(r.neto_kg)) : null);
const fechaCorta = (iso: string) => new Intl.DateTimeFormat('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' }).format(new Date(iso)).replace(',', '');

function Rubros({ t }: { t: Totales }) {
  const filas = RUBROS.filter((r) => (t.rubros[r] ?? 0) > 0).map((r) => [NOMBRE_RUBRO[r], kgEntero(t.rubros[r]!), t.descuentoKg > 0 ? pct1(t.rubros[r]! / t.descuentoKg) : '—']);
  if (t.sinDetalleKg > 0) filas.push(['Sin detalle por rubro', kgEntero(t.sinDetalleKg), pct1(t.sinDetalleKg / Math.max(t.descuentoKg, 1))]);
  if (!filas.length) return <Text style={s.nota}>Sin descuentos en el período.</Text>;
  return <Tabla cols={[{ t: 'Rubro' }, { t: 'kg', w: 60, der: true }, { t: '% del descuento', w: 80, der: true }]} filas={filas} pie={['Total', kgEntero(t.descuentoKg), '100 %']} />;
}

/** Resumen de recepciones (pantalla Resumen). */
export async function pdfResumenRecepciones(e: Encabezado, filas: Recepcion[], metas: MetasRecepcion): Promise<Buffer> {
  const m = await marcaPdf();
  const soya = filas.filter((r) => esMateriaPrima(r.tipo));
  const t = totales(soya);
  const ad = resumenAditivos(filas);
  const todo = totales(filas);
  const detalle = [...filas].filter((r) => r.estado !== 'en_planta').reverse();
  return renderToBuffer(
    <Document title={e.titulo} author={e.autor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" style={s.pagina}>
        <Cabeza e={e} m={m} />
        <View style={s.cifras}>
          <View style={s.cifra}><Text style={s.cifraRotulo}>SOYA · NETO FÍSICO</Text><Text style={s.cifraValor}>{toneladas(t.netoKg)} t</Text><Text style={s.cifraPie}>{t.recibidos} camiones recibidos</Text></View>
          <View style={s.cifra}><Text style={s.cifraRotulo}>PESO LÍQUIDO</Text><Text style={s.cifraValor}>{toneladas(t.liquidoKg)} t</Text><Text style={s.cifraPie}>Descuento {kgEntero(t.descuentoKg)} kg</Text></View>
          <View style={s.cifra}><Text style={s.cifraRotulo}>GRADO PROMEDIO</Text><Text style={[s.cifraValor, t.grado != null && t.grado < metas.grado ? s.oro : {}]}>{grado(t.grado)}</Text><Text style={s.cifraPie}>Meta mín. {dec1(metas.grado)}</Text></View>
          <View style={s.cifra}><Text style={s.cifraRotulo}>RECHAZOS</Text><Text style={[s.cifraValor, t.pctRechazos != null && t.pctRechazos * 100 > metas.rechazos_pct ? s.rojo : {}]}>{pct1(t.pctRechazos)}</Text><Text style={s.cifraPie}>{t.rechazados} de {t.camiones} · meta máx. {dec1(metas.rechazos_pct)} %</Text></View>
          <View style={s.cifra}><Text style={s.cifraRotulo}>HUMEDAD MEDIA</Text><Text style={s.cifraValor}>{t.humedad == null ? '—' : `${dec1(t.humedad)} %`}</Text><Text style={s.cifraPie}>{t.condicion} con condición</Text></View>
        </View>
        <View style={s.dosCol}>
          <View style={s.col}>
            <Text style={s.h2}>Por producto</Text>
            <Tabla cols={[{ t: 'Producto' }, { t: 'Cam.', w: 30, der: true }, { t: 'Neto kg', w: 58, der: true }, { t: 'Grado', w: 36, der: true }, { t: 'Líquido kg', w: 58, der: true }]}
              filas={porGrupo(filas, 'producto').map((g) => [g.nombre, g.recibidos, kgEntero(g.netoKg), grado(g.grado), kgEntero(g.liquidoKg)])} />
            <Text style={s.nota}>Aditivos: {ad.recibidos} recibidos ({kgEntero(ad.kg)} kg) · {ad.cuarentena} en cuarentena · {ad.rechazados} rechazados.</Text>
          </View>
          <View style={s.col}>
            <Text style={s.h2}>Descuento por rubro (soya)</Text>
            <Rubros t={t} />
          </View>
        </View>
        <Text style={s.h2}>Detalle por camión ({detalle.length})</Text>
        <Tabla cols={[{ t: 'Fecha', w: 52 }, { t: 'Lote', w: 62 }, { t: 'Guía', w: 52 }, { t: 'Proveedor · producto' }, { t: 'Neto kg', w: 50, der: true }, { t: 'Grado', w: 34, der: true }, { t: 'Líquido kg', w: 52, der: true }, { t: 'Decisión', w: 64 }]}
          filas={detalle.map((r) => [fechaCorta(r.fecha), r.lote?.codigo ?? '—', r.guia ?? '—', `${r.proveedor?.nombre ?? '—'} · ${r.producto?.nombre ?? '—'}`,
            recibida(r) ? kgEntero(Number(r.neto_kg)) : '0', grado(gradoFila(r)), recibida(r) ? kgEntero(liquidoDe(r)) : '0', textoDecision(r).texto])}
          pie={['Total', '', '', 'Recibido (sin anuladas ni rechazadas)', kgEntero(todo.netoKg), '', kgEntero(todo.liquidoKg), '']} />
        <Pie e={e} />
      </Page>
    </Document>,
  );
}

/** Ranking de proveedores (pantalla Proveedores, varios proveedores). */
export async function pdfRankingProveedores(e: Encabezado, base: Recepcion[]): Promise<Buffer> {
  const m = await marcaPdf();
  const ranking = porGrupo(base, 'proveedor');
  const t = totales(base);
  return renderToBuffer(
    <Document title={e.titulo} author={e.autor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" style={s.pagina}>
        <Cabeza e={e} m={m} />
        <Tabla cols={[{ t: '#', w: 18 }, { t: 'Proveedor' }, { t: 'Cam.', w: 28, der: true }, { t: 'Neto t', w: 44, der: true }, { t: 'Líquido t', w: 46, der: true }, { t: 'Grado', w: 34, der: true }, { t: 'Con castigo', w: 54, der: true }, { t: 'Rubro que más castiga', w: 92 }, { t: 'Rech.', w: 28, der: true }]}
          filas={ranking.map((g, i) => {
            const rp = rubroPrincipal(g);
            return [i + 1, `${g.nombre}${g.codigo ? ` (${g.codigo})` : ''}`, g.recibidos, toneladas(g.netoKg), toneladas(g.liquidoKg), grado(g.grado),
              g.recibidos ? `${g.conCastigo} de ${g.recibidos}` : '—', rp ? `${rp.nombre} · ${kgEntero(rp.kg)} kg` : '—', g.rechazados];
          })}
          pie={['', 'Total', t.recibidos, toneladas(t.netoKg), toneladas(t.liquidoKg), grado(t.grado), `${t.conCastigo} de ${t.recibidos}`, '', t.rechazados]} />
        <Text style={s.nota}>Ordenado por peso líquido (neto x grado / 100). Documento informativo en kg; no es una liquidación de pago.</Text>
        <Pie e={e} />
      </Page>
    </Document>,
  );
}

/** «Resumen del proveedor» (un solo proveedor), para entregarle con firmas. */
export async function pdfResumenProveedor(e: Encabezado, p: { nombre: string; codigo: string | null; zona: string | null } | undefined, base: Recepcion[], tablas: { producto: string; castigos: CastigoRubro[] }[]): Promise<Buffer> {
  const m = await marcaPdf();
  const t = totales(base);
  const filas = [...base].filter((r) => r.estado !== 'en_planta' && !r.anulada_en);
  return renderToBuffer(
    <Document title={e.titulo} author={e.autor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" style={s.pagina}>
        <Cabeza e={e} m={m} />
        <View style={s.caja} wrap={false}>
          <View>
            <Text style={s.cajaNombre}>{p?.nombre ?? 'Proveedor'}</Text>
            <Text style={s.cifraPie}>{[p?.codigo, p?.zona].filter(Boolean).join(' · ')}</Text>
          </View>
          <View style={s.cajaDato}><Text style={s.cifraRotulo}>CAMIONES</Text><Text style={s.fuerte}>{t.recibidos}{t.rechazados ? ` + ${t.rechazados} rech.` : ''}</Text></View>
          <View style={s.cajaDato}><Text style={s.cifraRotulo}>NETO FÍSICO</Text><Text style={s.fuerte}>{kgEntero(t.netoKg)} kg</Text></View>
          <View style={s.cajaDato}><Text style={s.cifraRotulo}>DESCUENTO</Text><Text style={[s.fuerte, s.oro]}>{kgEntero(t.descuentoKg)} kg</Text></View>
          <View style={s.cajaDato}><Text style={s.cifraRotulo}>PESO LÍQUIDO</Text><Text style={s.fuerte}>{kgEntero(t.liquidoKg)} kg</Text></View>
          <View style={s.cajaDato}><Text style={s.cifraRotulo}>GRADO</Text><Text style={s.fuerte}>{grado(t.grado)}</Text></View>
        </View>
        <Tabla cols={[{ t: 'Fecha', w: 52 }, { t: 'Placa · guía', w: 78 }, { t: 'Producto' }, { t: 'Neto kg', w: 50, der: true }, { t: 'Hum %', w: 32, der: true }, { t: 'Imp %', w: 32, der: true }, { t: 'Grado', w: 34, der: true }, { t: 'Líquido kg', w: 50, der: true }, { t: 'Observación', w: 80 }]}
          filas={filas.map((r) => [fechaCorta(r.fecha), `${placaTexto(r.placa)}${r.guia ? ` · ${r.guia}` : ''}`, r.producto?.nombre ?? '—',
            recibida(r) ? kgEntero(Number(r.neto_kg)) : '0', dec1(Number(r.humedad_pct)), r.impurezas_pct == null ? '—' : dec1(Number(r.impurezas_pct)),
            grado(gradoFila(r)), recibida(r) ? kgEntero(liquidoDe(r)) : '0',
            r.estado === 'rechazada' ? 'Rechazado' : r.decision === 'condicion' ? `Con condición${r.decision_motivo ? `: ${r.decision_motivo}` : ''}` : ''])}
          pie={['Total', `${filas.length} camiones`, '', kgEntero(t.netoKg), t.humedad == null ? '' : dec1(t.humedad), t.impurezas == null ? '' : dec1(t.impurezas), grado(t.grado), kgEntero(t.liquidoKg), '']} />
        <View style={s.dosCol} wrap={false}>
          <View style={s.col}>
            <Text style={s.h2}>Descuento por rubro</Text>
            <Rubros t={t} />
          </View>
          <View style={s.col}>
            <Text style={s.h2}>Tabla aplicada</Text>
            {tablas.length === 0 && <Text style={s.nota}>Sin tabla de castigos cargada.</Text>}
            {tablas.map((x) => (
              <View key={x.producto}>
                <Text style={[s.td, s.fuerte]}>{x.producto}</Text>
                {x.castigos.map((c) => <Text key={c.rubro} style={s.td}>{NOMBRE_RUBRO[c.rubro]}: tolerancia {resumenRubro(c).replace(/ → /g, ' · relación ')}</Text>)}
              </View>
            ))}
            <Text style={s.nota}>Castigo = (valor - tolerancia) x relación; grado = 100 - suma de castigos; líquido = neto x grado / 100.</Text>
          </View>
        </View>
        <View style={s.firmas} wrap={false}>
          <View style={s.firma}><Text style={s.fuerte}>Recepción de planta</Text><Text style={s.firmaCargo}>{m.nombre}</Text></View>
          <View style={s.firma}><Text style={s.fuerte}>Proveedor (conformidad)</Text><Text style={s.firmaCargo}>{p?.nombre ?? ''}</Text></View>
        </View>
        <Text style={s.nota}>Documento informativo en kg; no es una liquidación de pago.</Text>
        <Pie e={e} />
      </Page>
    </Document>,
  );
}

export const respuestaPdf = (pdf: Buffer, nombre: string, descargar: boolean) => new Response(new Uint8Array(pdf), {
  headers: {
    'Content-Type': 'application/pdf',
    'Content-Disposition': `${descargar ? 'attachment' : 'inline'}; filename="${nombre}"`,
    'Cache-Control': 'no-store',
  },
});

/** Calidad y castigos (soya). */
export async function pdfCalidad(e: Encabezado, filas: Recepcion[]): Promise<Buffer> {
  const m = await marcaPdf();
  const soya = filas.filter((r) => esMateriaPrima(r.tipo)) as RecepcionReporte[];
  const t = totales(soya);
  const hum = humedadPorTramo(soya);
  const cr = condicionesYRechazos(soya);
  return renderToBuffer(
    <Document title={e.titulo} author={e.autor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" style={s.pagina}>
        <Cabeza e={e} m={m} />
        <View style={s.dosCol}>
          <View style={s.col}>
            <Text style={s.h2}>Kilos descontados por rubro</Text>
            <Rubros t={t} />
            <Text style={s.nota}>Neto recibido {kgEntero(t.netoKg)} kg · descuento {t.netoKg > 0 ? pct1(t.descuentoKg / t.netoKg) : '—'} del neto.</Text>
          </View>
          <View style={s.col}>
            <Text style={s.h2}>Humedad al llegar</Text>
            <Tabla cols={[{ t: 'Tramo' }, { t: 'Camiones', w: 60, der: true }]} filas={hum.tramos.map((x) => [x.texto, x.camiones])} />
            <Text style={s.nota}>{hum.sinSecadora} camiones con aviso «Sin secadora» (más de 13 %). Olor a moho: {cr.moho} · insectos vivos: {cr.insectos}.</Text>
          </View>
        </View>
        <Text style={s.h2}>Condiciones y rechazos ({cr.condicion} con condición · {cr.rechazados} rechazados)</Text>
        <Tabla cols={[{ t: 'Fecha', w: 52 }, { t: 'Proveedor', w: 100 }, { t: 'Sobre el máximo' }, { t: 'Decisión', w: 62 }, { t: 'Autorizó', w: 64 }, { t: 'Motivo', w: 120 }]}
          filas={cr.filas.map((r) => [fechaCorta(r.fecha), r.proveedor?.nombre ?? '—', problemasTexto(r).map((x) => x.texto).join('; ') || '—', textoDecision(r).texto, r.autorizo?.nombre ?? '—', r.decision_motivo ?? '—'])} />
        {!cr.filas.length && <Text style={s.nota}>Ningún camión aceptado con condición ni rechazado en el período.</Text>}
        <Text style={s.nota}>El descuento de cada camión se reparte entre los rubros según sus puntos de castigo (tabla local de Santa Cruz).</Text>
        <Pie e={e} />
      </Page>
    </Document>,
  );
}

/** Tiempos y control (soya y aditivos). */
export async function pdfTiempos(e: Encabezado, filas: Recepcion[], metas: MetasRecepcion): Promise<Buffer> {
  const m = await marcaPdf();
  const t = tiempos(filas);
  const eventos = registroControl(filas as RecepcionReporte[]);
  return renderToBuffer(
    <Document title={e.titulo} author={e.autor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" style={s.pagina}>
        <Cabeza e={e} m={m} />
        <View style={s.cifras}>
          <View style={s.cifra}><Text style={s.cifraRotulo}>TIEMPO EN PLANTA · MEDIANA</Text><Text style={[s.cifraValor, t.mediana != null && t.mediana > metas.planta_min ? s.rojo : {}]}>{textoMinutos(t.mediana)}</Text><Text style={s.cifraPie}>Meta máx. {metas.planta_min} min · {t.medidos} camiones</Text></View>
          <View style={s.cifra}><Text style={s.cifraRotulo}>MÁS DE 2 HORAS</Text><Text style={s.cifraValor}>{t.largas}</Text><Text style={s.cifraPie}>{t.peor ? `Peor: ${textoMinutos(t.peor.m)}, ${placaTexto(t.peor.r.placa)}` : 'Ninguno'}</Text></View>
          <View style={s.cifra}><Text style={s.cifraRotulo}>ALERTAS DE TARA</Text><Text style={s.cifraValor}>{t.alertas}</Text><Text style={s.cifraPie}>Confirmadas al salir</Text></View>
          <View style={s.cifra}><Text style={s.cifraRotulo}>ANULADAS</Text><Text style={[s.cifraValor, t.anuladas ? s.rojo : {}]}>{t.anuladas}</Text><Text style={s.cifraPie}>Con motivo y responsable</Text></View>
        </View>
        <Text style={s.h2}>Registro de control ({eventos.length})</Text>
        <Tabla cols={[{ t: 'Fecha', w: 52 }, { t: 'Tipo', w: 66 }, { t: 'Camión · proveedor', w: 130 }, { t: 'Detalle' }, { t: 'Responsable', w: 80 }]}
          filas={eventos.map((x) => [fechaCorta(x.fecha), NOMBRE_EVENTO[x.tipo].texto, x.camion, x.detalle, x.responsable ?? '—'])} />
        {!eventos.length && <Text style={s.nota}>Sin anulaciones, alertas de tara ni esperas largas en el período.</Text>}
        <Text style={s.h2}>Tiempo de cada camión</Text>
        <Tabla cols={[{ t: 'Entrada', w: 56 }, { t: 'Placa', w: 56 }, { t: 'Proveedor · producto' }, { t: 'En planta', w: 60, der: true }, { t: 'Estado', w: 70 }]}
          filas={filas.filter((r) => r.entrada_en && r.pesaje !== 'plataforma').map((r) => [fechaCorta(r.entrada_en!), placaTexto(r.placa), `${r.proveedor?.nombre ?? '—'} · ${r.producto?.nombre ?? '—'}`, textoMinutos(minutosEnPlanta(r)), textoDecision(r).texto])} />
        <Pie e={e} />
      </Page>
    </Document>,
  );
}
