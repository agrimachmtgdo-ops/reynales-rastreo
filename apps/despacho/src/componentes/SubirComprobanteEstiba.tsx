'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import type { Resultado } from '@/app/(panel)/misiones/acciones';

/**
 * I1 · Paso 2 del anticipo o del pago: con el recibo ya impreso con su número y firmado, se sube la foto
 * (cámara del celular) o el archivo. Se guarda en la carpeta de su semana y cuadrilla del almacenamiento «estiba».
 */
export default function SubirComprobanteEstiba({ tipo, id, semana, cuadrilla, guardar, cambiar = false, chico = false }: {
  tipo: 'anticipo' | 'pago'; id: string; semana: string; cuadrilla: string;
  guardar: (tipo: 'anticipo' | 'pago', id: string, ruta: string) => Promise<Resultado>;
  /** Ya tiene comprobante y quien mira es administrador: el botón dice «Cambiar foto». */
  cambiar?: boolean; chico?: boolean;
}) {
  const router = useRouter();
  const camara = useRef<HTMLInputElement>(null);
  const galeria = useRef<HTMLInputElement>(null);
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);

  async function subir(archivo: File | null | undefined) {
    if (!archivo) return;
    setOcupado(true);
    setEstado({ tipo: 'avance', texto: 'Preparando la foto…' });
    try {
      const { prepararArchivo } = await import('@/lib/comprimir');
      const listo = await prepararArchivo(archivo);
      const ruta = `${semana}/${cuadrilla}/${tipo}-firmado-${crypto.randomUUID()}.${listo.extension}`;
      await subirConAvance(ruta, listo.blob, listo.tipo, (p) => setEstado({ tipo: 'avance', texto: `Subiendo… ${p} %` }), 'estiba');
      const r = await guardar(tipo, id, ruta);
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) router.refresh();
    } catch (e) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(e, 'No se pudo subir la foto.') });
    } finally {
      setOcupado(false);
    }
  }

  const clase = `boton ${chico ? 'boton-chico ' : ''}`;
  return (
    <div className="subir-comprobante-estiba no-imprimir">
      <button type="button" className={`${clase}${cambiar ? 'secundario' : ''}`} disabled={ocupado} onClick={() => camara.current?.click()}>
        {ocupado ? 'Subiendo…' : cambiar ? 'Cambiar foto' : '📷 Subir foto firmada'}
      </button>
      {!ocupado && <button type="button" className={`${clase}secundario`} onClick={() => galeria.current?.click()}>Elegir archivo</button>}
      <input ref={camara} type="file" accept="image/*" capture="environment" hidden onChange={(e) => { void subir(e.target.files?.[0]); e.target.value = ''; }} />
      <input ref={galeria} type="file" accept="image/*,application/pdf" hidden onChange={(e) => { void subir(e.target.files?.[0]); e.target.value = ''; }} />
      {estado && <span role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'texto-alerta' : 'ayuda-campo'}>{estado.texto}</span>}
    </div>
  );
}
