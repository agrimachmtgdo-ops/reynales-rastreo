'use client';
import { useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { mensajeExcepcion } from '@/lib/errores';
import { TIPO_DOCUMENTO, TIPOS_CON_VIGENCIA, VARIANTE } from '@/lib/gd/textos';
import CamposVigencia from './CamposVigencia';
import CampoFecha from '../(panel)/erp/CampoFecha';
import { crearDocumento } from './acciones';
import { subirVersion } from './subir';

const MAXIMO = 20 * 1024 * 1024;

/**
 * Carga un archivo: crea el documento si hace falta, lo sube al depósito privado y lo registra como versión. Una versión nueva no borra
 * la anterior. Si algo falla a mitad, el segundo intento sigue con el mismo documento y no lo duplica.
 */
export default function CargarArchivo({ expediente, documento, tipos, conVigencia = false, hayVersion = false, confirma = false, recibe }: {
  expediente: string | null; documento?: string; tipos?: string[]; conVigencia?: boolean; hayVersion?: boolean; confirma?: boolean; recibe: boolean;
}) {
  const router = useRouter();
  const creado = useRef<string | null>(null); const quedo = useRef('');
  const [tipo, setTipo] = useState((tipos?.length === 1 && tipos[0]) || '');
  const vigencia = !documento && (conVigencia || TIPOS_CON_VIGENCIA.includes(tipo));
  const [fase, setFase] = useState<string | null>(null);
  const [aviso, setAviso] = useState<{ ok: boolean; texto: string } | null>(null);
  if (!recibe) return <p className="erp-aviso espera">El depósito todavía no recibe originales: falta el ensayo de restauración del respaldo. Puede registrar los datos y cargar el archivo después.</p>;

  async function enviar(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget; const d = new FormData(form); const v = (k: string) => String(d.get(k) ?? '').trim();
    const archivo = d.get('archivo') as File | null;
    setAviso(null);
    if (!archivo?.size) return setAviso({ ok: false, texto: 'Elija el archivo.' });
    if (archivo.size > MAXIMO) return setAviso({ ok: false, texto: 'El archivo pesa más de 20 MB.' });
    try {
      let id = documento ?? creado.current;
      if (!id) {
        setFase('Registrando…');
        const r = await crearDocumento({ expediente, tipo: v('tipo'), numero: v('numero'), fecha: v('fecha'), vigencia: v('vigencia'), desde: v('vigente_desde'), hasta: v('vigente_hasta'), motivoVigencia: v('motivo_vigencia') });
        if (!r.id) return setAviso({ ok: false, texto: r.error ?? 'No se pudo registrar.' });
        id = creado.current = r.id; quedo.current = r.aviso ?? '';
      }
      const r = await subirVersion({ archivo, documento: id, expediente, variante: v('variante'), motivo: v('motivo') }, setFase);
      setAviso({ ok: r.ok && !quedo.current, texto: [r.mensaje, r.ok ? quedo.current : ''].filter(Boolean).join(' ') });
      if (r.ok) { creado.current = null; quedo.current = ''; form.reset(); router.refresh(); }
    } catch (err) {
      setAviso({ ok: false, texto: mensajeExcepcion(err, 'No se pudo cargar el archivo.') });
    } finally { setFase(null); }
  }
  return (
    <form onSubmit={enviar}>
      {aviso ? <div role="status" className={aviso.ok ? 'mensaje-ok' : 'mensaje-error'}>{aviso.texto}</div> : null}
      <div className="erp-rejilla tres">
        {!documento && tipos ? (
          <label className="erp-campo">Documento
            <select name="tipo" required value={tipo} onChange={(e) => setTipo(e.target.value)}>{tipos.length > 1 ? <option value="" disabled>Elija</option> : null}{tipos.map((x) => <option key={x} value={x}>{TIPO_DOCUMENTO[x]}</option>)}</select>
          </label>) : null}
        {!documento ? <label className="erp-campo">Número<input name="numero" maxLength={60} /></label> : null}
        {!documento ? <CampoFecha nombre="fecha" etiqueta="Fecha" obligatorio={false} /> : null}
        {vigencia ? <CamposVigencia confirma={confirma} permiteDesconocida /> : null}
        <label className="erp-campo doble">Archivo<input type="file" name="archivo" required accept=".pdf,.jpg,.jpeg,.png,.webp,.xml,.xlsx" /><small>PDF, foto, XML o Excel. Hasta 20 MB.</small></label>
        <label className="erp-campo">Qué es<select name="variante" defaultValue="original_digital">{Object.entries(VARIANTE).map(([k, x]) => <option key={k} value={k}>{x}</option>)}</select></label>
        {hayVersion ? <label className="erp-campo ancho">Motivo de la versión nueva<input name="motivo" required minLength={5} maxLength={300} placeholder="Copia firmada por el cliente" /></label> : null}
      </div>
      <button className="boton" disabled={!!fase}>{fase ?? 'Guardar archivo'}</button>
    </form>
  );
}
