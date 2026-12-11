'use client';
import { useMemo, useState } from 'react';
import FormularioAccion from './FormularioAccion';
import { useConfirmar } from './Confirmar';
import type { ResultadoFormulario as Resultado } from './errorCampo';
import { cifraFicha, GRUPOS_SUGERIDOS, TEXTOS_SUGERIDOS, TIPOS_PARAMETRO, type ParametroFicha, type TextoFicha, type TipoParametro } from '@/lib/fichas';

interface Fila { grupo: string; parametro: string; unidad: string; tipo: TipoParametro; minimo: string; maximo: string; texto: string; metodo: string }
export interface FuenteFicha { nombre: string; parametros: ParametroFicha[]; textos: TextoFicha[] }

const aFila = (p: ParametroFicha): Fila => ({
  grupo: p.grupo, parametro: p.parametro, unidad: p.unidad ?? '', tipo: p.tipo,
  minimo: p.minimo == null ? '' : cifraFicha(p.minimo), maximo: p.maximo == null ? '' : cifraFicha(p.maximo), texto: p.texto ?? '', metodo: p.metodo ?? '',
});
const VACIA: Fila = { grupo: 'Fisicoquímicas', parametro: '', unidad: '%', tipo: 'maximo', minimo: '', maximo: '', texto: '', metodo: '' };
/** «13,0» → «13.0» para la base de datos (acepta coma o punto decimal). */
const aNumero = (v: string) => v.trim().replace(/\s/g, '').replace(',', '.');
const clave = (f: Fila) => JSON.stringify([f.grupo.trim(), f.parametro.trim(), f.unidad.trim(), f.tipo, aNumero(f.minimo), aNumero(f.maximo), f.texto.trim(), f.metodo.trim()]);

/** Editor de especificaciones (diseño «Especificaciones del producto - v1 editor»). Guardar crea una versión nueva. */
export default function EditorFicha({ accion, inicial, version, fuentes, soloLectura }: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  inicial: { codigo: string; descripcion: string; norma: string; parametros: ParametroFicha[]; textos: TextoFicha[] };
  /** Versión vigente (0 si el producto todavía no tiene ficha). */
  version: number;
  fuentes: FuenteFicha[];
  soloLectura: boolean;
}) {
  const filasIniciales = useMemo(() => inicial.parametros.map(aFila), [inicial.parametros]);
  const textosIniciales = useMemo(() => {
    const t = [...inicial.textos];
    for (const s of TEXTOS_SUGERIDOS) if (!t.some((x) => x.titulo === s)) t.push({ titulo: s, texto: '' });
    return t;
  }, [inicial.textos]);
  const [codigo, setCodigo] = useState(inicial.codigo);
  const [descripcion, setDescripcion] = useState(inicial.descripcion);
  const [norma, setNorma] = useState(inicial.norma);
  const [filas, setFilas] = useState<Fila[]>(filasIniciales.length ? filasIniciales : [{ ...VACIA }]);
  const [textos, setTextos] = useState<TextoFicha[]>(textosIniciales);
  const [fuente, setFuente] = useState('');

  const cambiar = (i: number, campo: keyof Fila, valor: string) => setFilas((fs) => fs.map((f, j) => (j === i ? { ...f, [campo]: valor } : f)));
  const mover = (i: number, d: -1 | 1) => setFilas((fs) => {
    const j = i + d;
    if (j < 0 || j >= fs.length) return fs;
    const n = [...fs];
    [n[i], n[j]] = [n[j]!, n[i]!];
    return n;
  });
  const { pedir, dialogo } = useConfirmar();
  const copiar = async () => {
    const f = fuentes.find((x) => x.nombre === fuente);
    if (!f) return;
    if (filas.some((x) => x.parametro.trim()) && !(await pedir({ titulo: `¿Reemplazar los parámetros por los de ${f.nombre}?`,
      texto: 'Los parámetros escritos en esta pantalla se cambian por los de esa ficha. No se guarda nada hasta que pulse «Guardar».',
      accion: 'Sí, reemplazar' })).ok) return;
    setFilas(f.parametros.map(aFila));
    if (f.textos.length) setTextos((ts) => ts.map((t) => ({ ...t, texto: f.textos.find((x) => x.titulo === t.titulo)?.texto ?? t.texto })));
  };

  // Cambios respecto de la versión vigente, para el aviso de abajo.
  const cambios = useMemo(() => {
    const lista: string[] = [];
    if (codigo.trim().toUpperCase() !== inicial.codigo) lista.push('código');
    if (descripcion.trim() !== inicial.descripcion || norma.trim() !== inicial.norma) lista.push('datos generales');
    const antes = new Map(filasIniciales.map((f) => [f.parametro.trim(), f]));
    for (const f of filas) {
      if (!f.parametro.trim()) continue;
      const a = antes.get(f.parametro.trim());
      if (!a) lista.push(`nuevo: ${f.parametro.trim()}`);
      else if (clave(a) !== clave(f)) lista.push(f.parametro.trim());
    }
    for (const a of filasIniciales) if (!filas.some((f) => f.parametro.trim() === a.parametro.trim())) lista.push(`quitado: ${a.parametro}`);
    if (filas.map((f) => f.parametro.trim()).filter(Boolean).join('|') !== filasIniciales.map((f) => f.parametro.trim()).join('|') && !lista.length) lista.push('orden');
    if (textos.some((t) => t.texto.trim() !== (inicial.textos.find((x) => x.titulo === t.titulo)?.texto ?? ''))) lista.push('textos');
    return lista;
  }, [codigo, descripcion, norma, filas, textos, inicial, filasIniciales]);

  const datos = JSON.stringify({
    codigo, descripcion, norma,
    parametros: filas.filter((f) => f.parametro.trim()).map((f) => ({
      grupo: f.grupo, parametro: f.parametro, unidad: f.unidad, tipo: f.tipo,
      minimo: f.tipo === 'rango' || f.tipo === 'minimo' ? aNumero(f.minimo) : '',
      maximo: f.tipo === 'rango' || f.tipo === 'maximo' ? aNumero(f.maximo) : '',
      texto: f.tipo === 'texto' ? f.texto : '', metodo: f.metodo,
    })),
    textos: textos.filter((t) => t.texto.trim()),
  });

  const cuerpo = (
    <>
      {dialogo}
      <input type="hidden" name="datos" value={datos} />
      <section className="tarjeta bloque-ficha">
        <div className="cabecera-bloque-ficha"><h2>Datos generales</h2>
          {version > 0 && <span className="chip-precio chip-precio-vigente">Versión {version} vigente</span>}</div>
        <div className="rejilla-datos-ficha">
          <label>Código<input value={codigo} onChange={(e) => setCodigo(e.target.value)} maxLength={30} required disabled={soloLectura} placeholder="FT-SOY-C1" /></label>
          <label>Descripción del producto<input value={descripcion} onChange={(e) => setDescripcion(e.target.value)} maxLength={300} disabled={soloLectura} /></label>
          <label>Norma de referencia<input value={norma} onChange={(e) => setNorma(e.target.value)} maxLength={80} disabled={soloLectura} placeholder="NB 313008" /></label>
        </div>
        <p className="ayuda">El nombre del producto y la NANDINA se toman del catálogo de productos.</p>
      </section>

      <section className="tarjeta bloque-ficha">
        <div className="cabecera-bloque-ficha">
          <h2>Parámetros de calidad</h2>
          {!soloLectura && (
            <div className="acciones-editor-ficha">
              {fuentes.length > 0 && (
                <span className="copiar-ficha">
                  <select value={fuente} onChange={(e) => setFuente(e.target.value)} aria-label="Copiar de otro producto">
                    <option value="">Copiar de otro producto…</option>
                    {fuentes.map((f) => <option key={f.nombre} value={f.nombre}>{f.nombre}</option>)}
                  </select>
                  <button type="button" className="boton secundario" onClick={copiar} disabled={!fuente}>Copiar</button>
                </span>
              )}
              <button type="button" className="boton secundario" onClick={() => setFilas((fs) => [...fs, { ...VACIA, grupo: fs.at(-1)?.grupo ?? VACIA.grupo }])}>+ Agregar parámetro</button>
            </div>
          )}
        </div>
        <datalist id="grupos-ficha">{GRUPOS_SUGERIDOS.map((g) => <option key={g} value={g} />)}</datalist>
        <div className="tabla-desplazable">
          <table className="tabla tabla-parametros-ficha">
            <thead><tr><th>Grupo</th><th>Parámetro</th><th>Unidad</th><th>Tipo</th><th>Mínimo</th><th>Máximo</th><th>Método</th>{!soloLectura && <th aria-label="Orden" />}</tr></thead>
            <tbody>
              {filas.map((f, i) => {
                const original = filasIniciales.find((a) => a.parametro.trim() === f.parametro.trim());
                const cambiada = !!original && clave(original) !== clave(f);
                return (
                  <tr key={i} className={cambiada ? 'fila-cambiada' : undefined}>
                    <td><input list="grupos-ficha" value={f.grupo} onChange={(e) => cambiar(i, 'grupo', e.target.value)} maxLength={40} disabled={soloLectura} aria-label="Grupo" /></td>
                    <td><input value={f.parametro} onChange={(e) => cambiar(i, 'parametro', e.target.value)} maxLength={80} disabled={soloLectura} aria-label="Parámetro" placeholder="Ej. Humedad" /></td>
                    <td><input className="corto" value={f.unidad} onChange={(e) => cambiar(i, 'unidad', e.target.value)} maxLength={20} disabled={soloLectura || f.tipo === 'texto'} aria-label="Unidad" /></td>
                    <td>
                      <select value={f.tipo} onChange={(e) => cambiar(i, 'tipo', e.target.value)} disabled={soloLectura} aria-label="Tipo">
                        {TIPOS_PARAMETRO.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
                      </select>
                    </td>
                    {f.tipo === 'texto' ? (
                      <td colSpan={2}><input value={f.texto} onChange={(e) => cambiar(i, 'texto', e.target.value)} maxLength={80} disabled={soloLectura} aria-label="Especificación" placeholder="Ej. Ausencia" /></td>
                    ) : (
                      <>
                        <td><input className="corto" inputMode="decimal" value={f.tipo === 'maximo' ? '' : f.minimo} onChange={(e) => cambiar(i, 'minimo', e.target.value)}
                          disabled={soloLectura || f.tipo === 'maximo'} aria-label="Mínimo" /></td>
                        <td><input className="corto" inputMode="decimal" value={f.tipo === 'minimo' ? '' : f.maximo} onChange={(e) => cambiar(i, 'maximo', e.target.value)}
                          disabled={soloLectura || f.tipo === 'minimo'} aria-label="Máximo" /></td>
                      </>
                    )}
                    <td><input value={f.metodo} onChange={(e) => cambiar(i, 'metodo', e.target.value)} maxLength={60} disabled={soloLectura} aria-label="Método" /></td>
                    {!soloLectura && (
                      <td className="orden-ficha">
                        {cambiada && original ? <small className="antes-ficha" title="Valor de la versión vigente">antes {original.tipo === 'texto' ? original.texto : [original.minimo, original.maximo].filter(Boolean).join('–')}</small> : null}
                        <button type="button" onClick={() => mover(i, -1)} aria-label="Subir" disabled={i === 0}>↑</button>
                        <button type="button" onClick={() => mover(i, 1)} aria-label="Bajar" disabled={i === filas.length - 1}>↓</button>
                        <button type="button" onClick={() => setFilas((fs) => fs.filter((_, j) => j !== i))} aria-label="Quitar">✕</button>
                      </td>
                    )}
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
        <p className="ayuda">Tipos: Rango (mínimo y máximo), Mínimo, Máximo o Texto (ej. «Ausencia»). Use coma decimal: 9,5.</p>
      </section>

      <section className="tarjeta bloque-ficha">
        <h2>Envase, almacenamiento y transporte</h2>
        <div className="textos-ficha">
          {textos.map((t, i) => (
            <label key={t.titulo}>{t.titulo}
              <textarea rows={2} value={t.texto} maxLength={500} disabled={soloLectura}
                onChange={(e) => setTextos((ts) => ts.map((x, j) => (j === i ? { ...x, texto: e.target.value } : x)))} placeholder="Déjelo vacío si no aplica" />
            </label>
          ))}
        </div>
      </section>
    </>
  );

  if (soloLectura) return <div className="editor-ficha">{cuerpo}<p className="ayuda">Solo el administrador y gerencia cambian las fichas técnicas.</p></div>;
  return (
    <div className="editor-ficha">
      <FormularioAccion accion={accion} boton={version > 0 ? `Guardar como versión ${version + 1}` : 'Guardar versión 1'}
        confirmar={version > 0 ? `Se crea la versión ${version + 1}, vigente desde hoy. Las proformas ya emitidas conservan la suya. ¿Guardar?` : undefined}>
        {cuerpo}
        {version > 0 && cambios.length > 0 && (
          <div className="aviso-version-ficha">
            <strong>{cambios.length === 1 ? '1 cambio sin guardar' : `${cambios.length} cambios sin guardar`}: {cambios.slice(0, 6).join(', ')}{cambios.length > 6 ? '…' : ''}</strong>
            <span>Al guardar se crea la versión {version + 1}, vigente desde hoy. Las proformas ya emitidas conservan la versión que se les adjuntó; las nuevas llevan la nueva. Las versiones anteriores no se borran.</span>
          </div>
        )}
      </FormularioAccion>
    </div>
  );
}
