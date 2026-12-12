import 'server-only';
import { Document, Font, Image, Page, StyleSheet, Text, View, renderToBuffer } from '@react-pdf/renderer';
import { duracion, fechaCorta, porcentaje, type AvisosResumen, type Tiempos } from '@/lib/alarmasTiempos';
import { marcaPdf } from './marca';

/**
 * Centro de alarmas E3 · PDF carta de «Tiempo de respuesta por área»: logo, filtros, fecha y autor.
 * Ojo: Helvetica no tiene ≥ ≤ → − × ÷ (se escriben con texto).
 */
Font.registerHyphenationCallback((palabra) => [palabra]);

const C = { dorado: '#e2a900', verde: '#00963f', verdeOscuro: '#007a33', gris: '#5f6b66', borde: '#dfe5e2', texto: '#1a2420', claro: '#f4f6f5', verdeClaro: '#e3f4e9', oro: '#8a5a00', oroClaro: '#fdf6e3', rojo: '#a3261b', cafe: '#5a371b' };

const s = StyleSheet.create({
  pagina: { paddingTop: 30, paddingBottom: 46, paddingHorizontal: 34, fontFamily: 'Helvetica', fontSize: 8.5, color: C.texto, lineHeight: 1.3 },
  cabeza: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', paddingBottom: 8, borderBottomWidth: 2, borderBottomColor: C.dorado, marginBottom: 10 },
  logo: { width: 110, height: 35, objectFit: 'contain' },
  titulo: { alignItems: 'flex-end', maxWidth: 360 },
  h1: { fontFamily: 'Helvetica-Bold', fontSize: 14 },
  sub: { fontSize: 7.5, color: C.gris, textAlign: 'right', marginTop: 2 },
  filtros: { backgroundColor: C.claro, borderRadius: 3, paddingVertical: 5, paddingHorizontal: 8, marginBottom: 10, fontSize: 7.5, color: C.gris },
  cifras: { flexDirection: 'row', gap: 6, marginBottom: 10 },
  cifra: { flex: 1, borderWidth: 1, borderColor: C.borde, borderTopWidth: 3, borderTopColor: C.verde, borderRadius: 3, padding: 6 },
  cifraRotulo: { fontSize: 7, color: C.gris, fontFamily: 'Helvetica-Bold' },
  cifraValor: { fontSize: 13, fontFamily: 'Helvetica-Bold', marginTop: 3, marginBottom: 3, lineHeight: 1.15 },
  cifraPie: { fontSize: 6.8, color: C.gris },
  h2: { fontFamily: 'Helvetica-Bold', fontSize: 9.5, color: C.verdeOscuro, marginTop: 6, marginBottom: 4 },
  tabla: { borderWidth: 1, borderColor: C.borde, marginBottom: 6 },
  filaCabeza: { flexDirection: 'row', backgroundColor: C.verdeClaro },
  th: { fontFamily: 'Helvetica-Bold', color: C.verdeOscuro, fontSize: 7.2, paddingVertical: 3, paddingHorizontal: 4 },
  fila: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde },
  filaUsted: { flexDirection: 'row', borderTopWidth: 1, borderTopColor: C.borde, backgroundColor: C.oroClaro },
  td: { paddingVertical: 3, paddingHorizontal: 4, fontSize: 7.6 },
  der: { textAlign: 'right' },
  dosCol: { flexDirection: 'row', gap: 10 },
  col: { flex: 1 },
  nota: { fontSize: 7, color: C.gris, marginTop: 6 },
  pie: { position: 'absolute', left: 34, right: 34, bottom: 22, flexDirection: 'row', justifyContent: 'space-between', paddingTop: 4, borderTopWidth: 1, borderTopColor: C.borde, fontSize: 7, color: C.gris },
  oro: { color: C.oro },
  rojo: { color: C.rojo },
});

export interface EncabezadoAlarmas { filtros: string; autor: string; emitido: string }

type Col = { t: string; w?: number; der?: boolean };
function Tabla({ cols, filas, ultima }: { cols: Col[]; filas: (string | number)[][]; ultima?: (string | number)[] }) {
  const est = (c: Col) => [c.w ? { width: c.w } : { flex: 1 }, c.der ? s.der : {}];
  return (
    <View style={s.tabla}>
      <View style={s.filaCabeza} fixed>{cols.map((c, i) => <Text key={i} style={[s.th, ...est(c)]}>{c.t}</Text>)}</View>
      {filas.map((f, k) => (
        <View key={k} style={s.fila} wrap={false}>{cols.map((c, i) => <Text key={i} style={[s.td, ...est(c)]}>{String(f[i] ?? '')}</Text>)}</View>
      ))}
      {ultima && <View style={s.filaUsted} wrap={false}>{cols.map((c, i) => <Text key={i} style={[s.td, ...est(c)]}>{String(ultima[i] ?? '')}</Text>)}</View>}
    </View>
  );
}

export const periodoPdf = (f: { desde: string; hasta: string }) => (f.desde === f.hasta ? fechaCorta(f.desde) : `${fechaCorta(f.desde)} al ${fechaCorta(f.hasta)}`);

export async function pdfTiemposAlarmas(e: EncabezadoAlarmas, t: Tiempos, previo: { texto: string; mediana: number | null }, avisos: AvisosResumen | null): Promise<Buffer> {
  const m = await marcaPdf();
  const meta = avisos?.meta ?? 90;
  const debajo = t.pct != null && Math.round(t.pct * 100) < meta;
  return renderToBuffer(
    <Document title="Tiempo de respuesta por área" author={e.autor} creator="Panel Reynales" producer="Panel Reynales" language="es">
      <Page size="LETTER" style={s.pagina}>
        <View style={s.cabeza} fixed>
          {/* eslint-disable-next-line jsx-a11y/alt-text */}
          {m.logo ? <Image style={s.logo} src={m.logo} /> : null}
          <View style={s.titulo}>
            <Text style={s.h1}>Tiempo de respuesta por área</Text>
            <Text style={s.sub}>{m.nombre} · Centro de alarmas · minutos en horario laboral</Text>
          </View>
        </View>
        <Text style={s.filtros}>{e.filtros} · Emitido {e.emitido} por {e.autor}</Text>

        <View style={s.cifras}>
          <View style={s.cifra}>
            <Text style={s.cifraRotulo}>RESUELTAS A TIEMPO</Text>
            <Text style={[s.cifraValor, debajo ? s.rojo : {}]}>{porcentaje(t.pct)}</Text>
            <Text style={s.cifraPie}>Meta mínima {meta} % · {t.aTiempo} de {t.evaluadas} alarmas</Text>
          </View>
          <View style={s.cifra}>
            <Text style={s.cifraRotulo}>TIEMPO TÍPICO DE RESOLUCIÓN</Text>
            <Text style={s.cifraValor}>{duracion(t.mediana)}</Text>
            <Text style={s.cifraPie}>Mediana · {previo.texto}: {duracion(previo.mediana)}</Text>
          </View>
          <View style={[s.cifra, { borderTopColor: C.dorado }]}>
            <Text style={s.cifraRotulo}>ESCALARON A GERENCIA</Text>
            <Text style={[s.cifraValor, s.oro]}>{t.escaladas}</Text>
            <Text style={s.cifraPie}>{porcentaje(t.pctEscaladas)} de las alarmas del equipo</Text>
          </View>
          <View style={[s.cifra, { borderTopColor: C.rojo }]}>
            <Text style={s.cifraRotulo}>URGENTES</Text>
            <Text style={[s.cifraValor, t.urgentes ? s.rojo : {}]}>{t.urgentes}</Text>
            <Text style={s.cifraPie}>{t.medianaUrgentes == null ? 'Ninguna' : `Tomadas en ${duracion(t.medianaUrgentes)} (mediana)`}</Text>
          </View>
        </View>

        <Text style={s.h2}>Por área</Text>
        <Tabla
          cols={[{ t: 'Área' }, { t: 'Alarmas', w: 50, der: true }, { t: 'Tiempo típico', w: 75, der: true }, { t: 'Plazo típico', w: 70, der: true }, { t: 'A tiempo', w: 55, der: true }, { t: 'Escalaron', w: 55, der: true }]}
          filas={t.areas.map((a) => [a.area, a.alarmas, duracion(a.mediana), duracion(a.plazo), porcentaje(a.pct), a.escalaron])}
          ultima={['Gerencia (por decidir)', t.usted.alarmas, duracion(t.usted.mediana), 'Sin plazo', '—', t.usted.abiertas ? `${t.usted.abiertas} abiertas` : '—']} />

        <View style={s.dosCol}>
          <View style={s.col}>
            <Text style={s.h2}>Lo que más se repite</Text>
            {t.repetidas.length
              ? <Tabla cols={[{ t: 'Tipo de alarma' }, { t: 'Veces', w: 45, der: true }]} filas={t.repetidas.map((r) => [r.nombre, r.cantidad])} />
              : <Text style={s.nota}>Sin alarmas en el período.</Text>}
          </View>
          <View style={s.col}>
            <Text style={s.h2}>Avisos al celular</Text>
            <Tabla cols={[{ t: 'Dato' }, { t: 'Valor', w: 80, der: true }]} filas={[
              ['Celulares con avisos', avisos?.suscripciones ?? '—'],
              ['Silencio (solo urgentes)', avisos ? `${avisos.silencio.desde} a ${avisos.silencio.hasta}` : '—'],
              ['Avisos enviados en el período', avisos?.enviados ?? '—'],
            ]} />
          </View>
        </View>
        <Text style={s.nota}>
          «A tiempo» = resuelta dentro del plazo de su tipo (Catálogos, Alarmas), contando solo el horario laboral. Las abiertas que ya pasaron su plazo
          cuentan como fuera de plazo. Las de «Por decidir» no tienen plazo: se muestra cuánto tardó gerencia. Urgentes: tiempo real hasta que alguien la toma.
        </Text>

        <View style={s.pie} fixed>
          <Text>Tiempo de respuesta por área · {e.emitido}</Text>
          <Text render={({ pageNumber, totalPages }) => `Hoja ${pageNumber} de ${totalPages}`} />
        </View>
      </Page>
    </Document>,
  );
}
