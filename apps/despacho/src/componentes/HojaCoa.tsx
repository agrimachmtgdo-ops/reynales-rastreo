import { ETAPAS, NOMBRE_ETAPA, TEXTO_DICTAMEN, type DatosHojaCoa, type Dictamen, type FilaCoa } from '@/lib/coa';
import { nombrePresentacion, formatoKg } from '@/lib/lotes';
import { saldoTexto } from '@/lib/lotesProducidos';
import { nandina } from './HojaFicha';
import { LogoEmpresa, RazonSocialEmpresa } from '@/componentes/EmpresaContexto';

const fecha = (f: string | null | undefined) => {
  if (!f) return '—';
  const d = f.length > 10 ? new Date(f) : new Date(`${f}T12:00:00Z`);
  return d.toLocaleDateString('es-BO', { timeZone: f.length > 10 ? 'America/La_Paz' : 'UTC', day: '2-digit', month: '2-digit', year: 'numeric' });
};

function CeldaDictamen({ d, nota }: { d: Dictamen; nota: number | null }) {
  return <td className={`dictamen-coa ${d}`}>{TEXTO_DICTAMEN[d]}{nota ? ` (${nota})` : ''}</td>;
}

const cifraPct = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 });

function Tabla({ titulo, filas }: { titulo: string; filas: FilaCoa[] }) {
  return (
    <table className="tabla-doc tabla-coa">
      <thead><tr><th>{titulo}</th><th>Unidad</th><th className="numero">Especificación</th><th className="numero">Resultado</th><th>Dictamen</th></tr></thead>
      <tbody>
        {filas.map((f) => (
          <tr key={f.parametro} className={f.dictamen === 'conforme' || f.dictamen === 'informativo' ? undefined : `fila-${f.dictamen}`}>
            <td>{f.parametro}</td><td>{f.unidad}</td><td className="numero">{f.especificacion}</td><td className="numero fuerte">{f.resultado}</td>
            <CeldaDictamen d={f.dictamen} nota={f.nota} />
          </tr>
        ))}
      </tbody>
    </table>
  );
}

/** Hoja impresa del certificado de análisis (diseño «Certificado de análisis (COA) - v1 lote»). */
export default function HojaCoa({ datos }: { datos: DatosHojaCoa }) {
  const { lote, producto, ficha, coa, liberacion, numero } = datos;
  const e = datos.exportador;
  const valido = Boolean(numero && liberacion);
  const calidad = producto.nombre.match(/C-?\d$/i)?.[0];
  const cantidad = lote.presentacion === 'granel'
    ? formatoKg(Number(lote.kg_producidos))
    : `${saldoTexto(lote.presentacion, lote.unidades_producidas, Number(lote.kg_producidos))} (${nombrePresentacion(lote.presentacion).toLowerCase()}) · ${formatoKg(Number(lote.kg_producidos))}`;
  return (
    <article className="hoja-documento hoja-coa">
      <header className="cabeza-documento">
        <LogoEmpresa className="logo-documento" />
        <div className="titulo-documento">
          <h1>CERTIFICADO DE ANÁLISIS</h1>
          <span className="subtitulo-verde">{calidad ? `${producto.nombre.replace(/\s*C-?\d$/i, '')} · Calidad ${calidad.toUpperCase()}` : producto.nombre}</span>
        </div>
        <div className="numero-documento">
          <span>N.º</span>
          <strong>{valido ? numero : 'BORRADOR'}</strong>
          <span>{valido ? `Emitido el ${fecha(liberacion!.creado_en)}` : 'No válido hasta liberar el lote'}</span>
        </div>
      </header>

      {!valido && <p className="aviso-borrador-coa" role="note">BORRADOR · El certificado vale solo cuando calidad libera el lote.</p>}

      <div className="tres-columnas-doc">
        <div>
          <span className="rotulo-doc">Lote</span>
          <p className="fuerte">{lote.codigo}</p>
          <p>Producido el {fecha(lote.fecha_produccion)}{lote.vence ? ` · vence el ${fecha(lote.vence)}` : ''}</p>
          <p>{cantidad}</p>
        </div>
        <div>
          <span className="rotulo-doc">Especificación</span>
          {ficha ? <p>Ficha técnica {ficha.codigo} · versión {ficha.version}</p> : <p>Plantilla de análisis del producto</p>}
          {ficha?.norma && <p>{ficha.norma}</p>}
          {producto.partida_arancelaria && <p>NANDINA {nandina(producto.partida_arancelaria)}</p>}
        </div>
        <div>
          <span className="rotulo-doc">Fabricante</span>
          <p>{e.razon_social || <RazonSocialEmpresa />}{e.nit ? ` · NIT ${e.nit}` : ''}</p>
          <p>Planta de {e.lugar_emision || 'Yacuiba'}{e.ciudad ? `, ${e.ciudad.split(',').slice(1).join(',').trim() || e.ciudad}` : ''}, {e.pais || 'Bolivia'}</p>
        </div>
      </div>

      {coa.planta && <Tabla titulo={`Control físico en planta · muestra del ${fecha(coa.planta.fecha)}`} filas={coa.planta.filas} />}
      {coa.composicion && (
        <table className="tabla-doc tabla-coa">
          <thead>
            <tr><th>Composición por tamaño (%)</th><th className="numero">C-1</th><th className="numero">C-2</th><th className="numero">C-3</th><th className="numero">Fuera de calibre</th><th>Dictamen</th></tr>
          </thead>
          <tbody>
            <tr className={coa.composicion.cumple === false ? 'fila-aceptado' : undefined}>
              <td>{coa.composicion.clase ? `Presentación ${coa.composicion.clase}` : coa.composicion.clases.length ? `Cumple ${coa.composicion.clases.join(', ')}` : 'Sin presentación'}</td>
              <td className="numero fuerte">{cifraPct(coa.composicion.c1)}</td>
              <td className="numero fuerte">{cifraPct(coa.composicion.c2)}</td>
              <td className="numero fuerte">{cifraPct(coa.composicion.c3)}</td>
              <td className="numero">{cifraPct(coa.composicion.fuera)}</td>
              <td>{coa.composicion.cumple === false ? 'No corresponde' : coa.composicion.cumple ? 'Conforme' : 'Informativo'}</td>
            </tr>
          </tbody>
        </table>
      )}
      {coa.laboratorio && <Tabla titulo={`Laboratorio${coa.laboratorio.fuente ? ` · ${coa.laboratorio.fuente}` : ''}`} filas={coa.laboratorio.filas} />}
      {coa.externoNoExigido && <p className="tenue">Informe externo de laboratorio: no exigido por la plantilla autorizada del producto.</p>}
      {coa.aflatoxinas && (
        <table className="tabla-doc tabla-coa">
          <thead>
            <tr><th>Aflatoxinas · 3 muestras del lote</th><th className="numero">Especificación</th>{ETAPAS.map((x) => <th key={x} className="numero">{NOMBRE_ETAPA[x]}</th>)}<th>Dictamen</th></tr>
          </thead>
          <tbody>
            {coa.aflatoxinas.filas.map((f) => (
              <tr key={f.parametro} className={f.dictamen === 'conforme' ? undefined : `fila-${f.dictamen}`}>
                <td>{f.parametro}{f.unidad !== '—' ? ` (${f.unidad})` : ''}</td><td className="numero">{f.especificacion}</td>
                {ETAPAS.map((x) => <td key={x} className="numero fuerte">{f.valores[x]}</td>)}
                <CeldaDictamen d={f.dictamen} nota={f.nota} />
              </tr>
            ))}
          </tbody>
        </table>
      )}
      {!coa.planta && !coa.laboratorio && !coa.aflatoxinas && !coa.composicion && <p className="tenue">El lote todavía no tiene análisis registrados.</p>}

      <div className={`dictamen-final-coa ${valido && coa.conforme ? 'ok' : 'pendiente'}`}>
        <div>
          <span className="rotulo-doc">Dictamen</span>
          <strong>{valido ? (coa.conforme ? 'LOTE CONFORME · LIBERADO' : coa.pendientes?.length ? 'LOTE LIBERADO · REVISIÓN PENDIENTE' : 'LOTE LIBERADO') : `BORRADOR · lote ${lote.estado === 'retenido' ? 'retenido' : 'en análisis'}`}</strong>
          {valido && <span>Liberado el {fecha(liberacion!.creado_en)}{liberacion!.usuario ? ` por ${liberacion!.usuario}` : ''}.</span>}
        </div>
        <div>
          <span className="fuerte">Observaciones</span>
          {!!coa.pendientes?.length && <p>Sin conformidad automática: {coa.pendientes.join('; ')}.</p>}
          {coa.observaciones.map((o, i) => <p key={i}>({i + 1}) {o}</p>)}
          <p className="tenue">Los resultados corresponden solo a las muestras del lote indicado. Los certificados del laboratorio quedan archivados con el lote.</p>
        </div>
      </div>

      <div className="firmas-doc">
        <div><strong>Analizó: {e.calidad_nombre || 'Responsable de calidad'}</strong><span>{e.calidad_cargo || 'Control de calidad'} · {e.razon_social || <RazonSocialEmpresa />}</span></div>
        <div><strong>Aprobó: {e.firmante || ''}</strong><span>{e.cargo || ''}</span></div>
      </div>
      <footer className="pie-documento">
        <span>{valido ? numero : 'Borrador'} · lote {lote.codigo}{ficha ? ` · ficha ${ficha.codigo} v${ficha.version}` : ''}</span>
        <span>{e.razon_social || <RazonSocialEmpresa />} · {e.lugar_emision || 'Yacuiba'}, {e.pais || 'Bolivia'}</span>
      </footer>
    </article>
  );
}
