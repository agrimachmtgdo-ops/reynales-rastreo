'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import { archivoLogo, BUCKET_LOGO } from '@/lib/empresaDatos';
import { fijarLogoEmpresa, usarLogoDelSitio } from './acciones';

/** Sube el logo (PNG o JPG, hasta 2 MB) al almacenamiento público «empresa» y lo deja como logo de la empresa. */
export default function SubirLogo({ esLogoDelSitio }: { esLogoDelSitio: boolean }) {
  const router = useRouter();
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);

  async function subir(e: React.FormEvent) {
    e.preventDefault();
    if (!archivo) return setEstado({ tipo: 'error', texto: 'Elija el archivo del logo.' });
    const revisado = archivoLogo(archivo.type, archivo.size);
    if (!revisado.ok) return setEstado({ tipo: 'error', texto: revisado.mensaje });
    setOcupado(true);
    try {
      await subirConAvance(revisado.nombre, archivo, archivo.type, (p) => setEstado({ tipo: 'avance', texto: `Subiendo… ${p} %` }), BUCKET_LOGO);
      const r = await fijarLogoEmpresa(revisado.nombre);
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) { setArchivo(null); router.refresh(); }
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo subir el logo.') });
    } finally {
      setOcupado(false);
    }
  }

  async function volverAlDelSitio() {
    setOcupado(true);
    const r = await usarLogoDelSitio();
    setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
    setOcupado(false);
    if (r.ok) router.refresh();
  }

  return (
    <form onSubmit={subir} className="form-logo-empresa">
      {estado && <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>{estado.texto}</div>}
      <fieldset disabled={ocupado}>
        <label>Archivo del logo (PNG o JPG, hasta 2 MB)
          <input type="file" accept="image/png,image/jpeg" onChange={(e) => { setArchivo(e.target.files?.[0] ?? null); setEstado(null); }} />
        </label>
        <div className="botones-mensaje">
          <button className="boton" disabled={!archivo}>Subir logo</button>
          {!esLogoDelSitio && <button type="button" className="boton secundario" onClick={volverAlDelSitio}>Usar el logo del sitio</button>}
        </div>
      </fieldset>
    </form>
  );
}
