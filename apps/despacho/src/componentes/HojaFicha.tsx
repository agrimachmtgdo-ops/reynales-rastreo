import { especificacion, porGrupo, type FichaEspecificacion } from '@/lib/fichas';

const fecha = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { timeZone: 'UTC', day: '2-digit', month: '2-digit', year: 'numeric' });

/** NANDINA de 10 dígitos con puntos: 1201900000 → 1201.90.00.00. */
export const nandina = (n: string | null | undefined) => {
  const d = (n ?? '').replace(/\D/g, '');
  return d.length === 10 ? `${d.slice(0, 4)}.${d.slice(4, 6)}.${d.slice(6, 8)}.${d.slice(8)}` : (n ?? '');
};

/**
 * Hoja impresa de la ficha técnica (diseño «Ficha técnica PDF - v1 Reynales»). Se usa sola y como anexo de la proforma.
 * El primer grupo de parámetros va a todo el ancho (con unidad y método); los demás, de a dos columnas.
 */
export default function HojaFicha({ ficha, producto, exportador, anexoDe }: {
  ficha: FichaEspecificacion;
  producto: { nombre: string; partida_arancelaria: string | null };
  exportador: Record<string, string> | null;
  anexoDe?: string | null;
}) {
  const grupos = porGrupo(ficha.parametros);
  const [primero, ...resto] = grupos;
  const e = exportador ?? {};
  const calidad = producto.nombre.match(/C-?\d$/i)?.[0];
  return (
    <article className="hoja-documento hoja-ficha">
      <header className="cabeza-documento">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src="/logo.png" alt="Industrias Reynales" className="logo-documento" />
        <div className="titulo-documento">
          <h1>FICHA TÉCNICA DE PRODUCTO</h1>
          <span className="subtitulo-verde">{calidad ? `${producto.nombre.replace(/\s*C-?\d$/i, '')} · Calidad ${calidad.toUpperCase()}` : producto.nombre}</span>
        </div>
        <div className="numero-documento">
          <span>Código {ficha.codigo}</span>
          <strong>Versión {ficha.version}</strong>
          <span>Vigente desde {fecha(ficha.vigente_desde)}</span>
        </div>
      </header>

      <div className="dos-columnas-doc">
        <div>
          <span className="rotulo-doc">Producto</span>
          {ficha.descripcion && <p>{ficha.descripcion}</p>}
          {producto.partida_arancelaria && <p>NANDINA {nandina(producto.partida_arancelaria)}</p>}
        </div>
        <div>
          <span className="rotulo-doc">Origen y fabricante</span>
          <p>{e.razon_social ?? 'Industrias Reynales'}{e.nit ? ` · NIT ${e.nit}` : ''}</p>
          <p>Planta de {e.lugar_emision ?? 'Yacuiba'}{e.ciudad ? `, ${e.ciudad.split(',').slice(1).join(',').trim() || e.ciudad}` : ''}, {e.pais ?? 'Bolivia'}</p>
          {ficha.norma && <p>Referencia normativa: {ficha.norma}</p>}
        </div>
      </div>

      {primero && (
        <table className="tabla-doc">
          <thead><tr><th>{primero[0]}</th><th>Unidad</th><th className="numero">Especificación</th><th>Método</th></tr></thead>
          <tbody>
            {primero[1].map((p, i) => (
              <tr key={i}><td>{p.parametro}</td><td>{p.unidad ?? '—'}</td><td className="numero fuerte">{especificacion(p)}</td><td className="tenue">{p.metodo ?? ''}</td></tr>
            ))}
          </tbody>
        </table>
      )}
      {resto.length > 0 && (
        <div className="tablas-ficha">
          {resto.map(([grupo, ps]) => (
            <table key={grupo} className="tabla-doc">
              <thead><tr><th>{grupo}</th><th className="numero">Especificación</th></tr></thead>
              <tbody>
                {ps.map((p, i) => (
                  <tr key={i}><td>{p.parametro}</td><td className="numero fuerte">{especificacion(p)}{p.unidad && p.tipo !== 'texto' ? ` ${p.unidad}` : ''}</td></tr>
                ))}
              </tbody>
            </table>
          ))}
        </div>
      )}

      {ficha.textos.length > 0 && (
        <dl className="condiciones-doc">
          {ficha.textos.map((t, i) => <div key={i}><dt>{t.titulo.toUpperCase()}</dt><dd>{t.texto}</dd></div>)}
        </dl>
      )}

      <div className="firmas-doc">
        <div><strong>Elaborado: Control de calidad</strong><span>{e.razon_social ?? 'Industrias Reynales'}</span></div>
        <div><strong>Aprobado: {e.firmante ?? ''}</strong><span>{e.cargo ?? ''}</span></div>
      </div>
      <footer className="pie-documento">
        <span>{ficha.codigo} · versión {ficha.version}</span>
        <span>{anexoDe ? `Anexo de la proforma N.º ${anexoDe}` : (e.razon_social ?? 'Industrias Reynales')}</span>
      </footer>
    </article>
  );
}
