'use client';
import { useState, useTransition, type ChangeEvent } from 'react';
import { leerPlanillaProductores, NOMBRE_CAMPO, TEXTO_ESTADO, type FilaProductor } from '@/lib/acopio';
import type { FilaRevisada, Importacion, Revision } from '@/app/(panel)/acopio/acciones';

/**
 * Fase 1 · A · Carga inicial de productores desde una planilla CSV: 1) elegir el archivo, 2) vista previa (la base
 * dice cuáles son nuevos y cuáles ya están por su CI o NIT), 3) confirmar. Solo se crean los nuevos.
 */
export default function ImportarProductores({ revisar, importar }: {
  revisar: (filas: FilaProductor[]) => Promise<Revision>;
  importar: (filas: FilaProductor[]) => Promise<Importacion>;
}) {
  const [filas, setFilas] = useState<FilaProductor[] | null>(null);
  const [aviso, setAviso] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [revision, setRevision] = useState<Extract<Revision, { ok: true }> | null>(null);
  const [resultado, setResultado] = useState<Extract<Importacion, { ok: true }> | null>(null);
  const [pendiente, iniciar] = useTransition();

  async function alElegir(e: ChangeEvent<HTMLInputElement>) {
    const archivo = e.target.files?.[0];
    e.target.value = '';
    setError(null); setAviso(null); setRevision(null); setResultado(null); setFilas(null);
    if (!archivo) return;
    if (archivo.size > 2 * 1024 * 1024) { setError('El archivo pasa de 2 MB. Guarde solo las columnas de los productores.'); return; }
    if (!/\.(csv|txt)$/i.test(archivo.name)) { setError('Elija un archivo CSV (en Excel: Archivo → Guardar como → CSV).'); return; }
    const bytes = new Uint8Array(await archivo.arrayBuffer());
    // Excel guarda el CSV en UTF-8 o en Windows-1252 (tildes y ñ): si no es UTF-8 válido, se lee como Windows-1252.
    let texto: string;
    try { texto = new TextDecoder('utf-8', { fatal: true }).decode(bytes); } catch { texto = new TextDecoder('windows-1252').decode(bytes); }
    const p = leerPlanillaProductores(texto);
    if (!p.ok) { setError(p.mensaje); return; }
    setFilas(p.filas);
    setAviso(`Columnas leídas: ${p.columnas.map((c) => NOMBRE_CAMPO[c]).join(', ')}.${p.ignoradas.length ? ` No se usan: ${p.ignoradas.join(', ')}.` : ''}`);
    iniciar(async () => {
      const r = await revisar(p.filas);
      if (r.ok) setRevision(r); else setError(r.mensaje);
    });
  }

  function confirmar() {
    if (!filas) return;
    iniciar(async () => {
      const r = await importar(filas);
      if (r.ok) { setResultado(r); setRevision(null); } else setError(r.mensaje);
    });
  }

  const tabla = (lista: FilaRevisada[]) => (
    <div className="tabla-desplazable"><table className="tabla-importar">
      <thead><tr><th>Fila</th><th>Estado</th><th>Código</th><th>Nombre</th><th>CI o NIT</th><th>Comunidad</th><th>Municipio</th><th>Teléfono</th></tr></thead>
      <tbody>
        {lista.map((f) => (
          <tr key={f.fila} className={f.estado === 'error' ? 'fila-error' : undefined}>
            <td>{f.fila}</td>
            <td><span className={`rp-pildora ${f.estado === 'nuevo' || f.estado === 'creado' ? 'verde' : f.estado === 'error' ? 'rojo' : 'oro'}`}>{TEXTO_ESTADO[f.estado]}</span>
              {f.mensaje && f.estado !== 'nuevo' && f.estado !== 'creado' && <small className="lista-errores"> {f.mensaje}</small>}</td>
            <td>{f.codigo ?? '—'}</td><td>{f.nombre ?? '—'}</td><td>{f.documento ?? '—'}</td>
            <td>{f.zona ?? '—'}</td><td>{f.municipio ?? '—'}</td><td>{f.telefono ?? '—'}</td>
          </tr>
        ))}
      </tbody>
    </table></div>
  );

  return (
    <>
      <section className="tarjeta">
        <ol className="pasos-importar">
          <li>Prepare la planilla con una fila de encabezados: <strong>Nombre</strong> y <strong>CI o NIT</strong> (obligatorios), <strong>Comunidad</strong>, <strong>Municipio</strong>, <strong>Teléfono</strong> y <strong>Código</strong> (opcionales).</li>
          <li>En Excel: Archivo → Guardar como → «CSV (delimitado por comas)».</li>
          <li>Elija el archivo, revise la vista previa y confirme. Los productores cuyo CI o NIT ya está registrado no se duplican.</li>
        </ol>
        <label className="selector-excel">
          <span className="boton secundario">{pendiente ? 'Revisando…' : 'Elegir planilla CSV'}</span>
          <input type="file" accept=".csv,.txt,text/csv" onChange={alElegir} className="solo-lector" disabled={pendiente} />
        </label>
        {aviso && <p className="rp-ayuda">{aviso}</p>}
      </section>
      {error && <div className="mensaje-error" role="alert">{error}</div>}

      {revision && (
        <section className="tarjeta">
          <h2>Vista previa: todavía no se guardó nada</h2>
          <p>{revision.nuevos} {revision.nuevos === 1 ? 'productor nuevo' : 'productores nuevos'} · {revision.existen} ya registrados (se dejan como están)
            · {revision.repetidos} repetidos en la planilla · {revision.errores} con errores (corríjalos y vuelva a elegir el archivo).</p>
          {tabla(revision.filas)}
          <button type="button" className="boton" onClick={confirmar} disabled={pendiente || revision.nuevos === 0}>
            {pendiente ? 'Creando…' : revision.nuevos === 0 ? 'No hay productores nuevos' : `Crear ${revision.nuevos} ${revision.nuevos === 1 ? 'productor' : 'productores'}`}</button>
        </section>
      )}

      {resultado && (
        <section className="tarjeta">
          <div role="status" className="mensaje-ok">{resultado.creados === 0 ? 'No se creó ningún productor: ya estaban todos (otra persona pudo cargarlos antes).'
            : `${resultado.creados} ${resultado.creados === 1 ? 'productor creado' : 'productores creados'}.`}</div>
          {tabla(resultado.filas)}
        </section>
      )}
    </>
  );
}
