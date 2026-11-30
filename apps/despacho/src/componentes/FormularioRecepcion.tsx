'use client';
import { mensajeFallo } from '@/lib/subir';
import { useState, type FormEvent } from 'react';
import { useRouter } from 'next/navigation';
import { PRESENTACIONES } from '@/lib/lotes';
import { NOVEDAD, textoCantidad, type Novedad } from '@/lib/entrega';
import type { DatosRecepcion, Resultado } from '@/app/transbordo/acciones';
import { SelectorFotos, subirFotosTransbordo, usarFotos } from './FotosTransbordo';

const kgPorUnidad = (p: string) => PRESENTACIONES.find((x) => x.id === p)?.kg ?? null;
const numero = (t: string) => (t.trim() === '' ? null : Number(t.replace(',', '.')));

/**
 * Recepción de un camión del tramo anterior en el transbordo: el operador cuenta lo que llegó,
 * marca la novedad y toma al menos una foto. Al guardar, el camión queda «Entregado en transbordo».
 */
export default function FormularioRecepcion({
  asignacionId, misionId, esperado, tolerancia, registrar,
}: {
  asignacionId: string;
  misionId: string;
  esperado: { presentacion: string | null; unidades: number | null; kg: number | null } | null;
  tolerancia: number;
  registrar: (asignacionId: string, misionId: string, d: DatosRecepcion) => Promise<Resultado>;
}) {
  const router = useRouter();
  const inicial = esperado?.presentacion && esperado.presentacion !== 'mixta' ? esperado.presentacion : 'granel';
  const [presentacion, setPresentacion] = useState(inicial);
  const [cantidad, setCantidad] = useState('');
  const [novedad, setNovedad] = useState<Novedad>('sin_novedad');
  const [nota, setNota] = useState('');
  const fotos = usarFotos();
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);

  const porUnidad = kgPorUnidad(presentacion);
  const n = numero(cantidad);
  const kg = n == null || Number.isNaN(n) ? null : porUnidad ? n * porUnidad : n;
  const dif = kg != null && esperado?.kg ? ((kg - esperado.kg) / esperado.kg) * 100 : null;
  const falta = dif != null && dif < -tolerancia;

  const completo = () => {
    if (!esperado) return;
    setCantidad(String(porUnidad && esperado.unidades != null && esperado.presentacion === presentacion ? esperado.unidades : esperado.kg ?? ''));
  };

  async function enviar(e: FormEvent) {
    e.preventDefault();
    setEstado(null);
    if (kg == null || kg < 0) return setEstado({ tipo: 'error', texto: porUnidad ? 'Escriba cuántos sacos o big bags recibió.' : 'Escriba los kilos que recibió.' });
    if (porUnidad && !Number.isInteger(n)) return setEstado({ tipo: 'error', texto: 'La cantidad de sacos o big bags es un número entero.' });
    if (falta && novedad === 'sin_novedad') return setEstado({ tipo: 'error', texto: 'Recibió menos de lo que salió: marque la novedad «Faltante» o revise el conteo.' });
    if (novedad === 'otra' && nota.trim().length < 3) return setEstado({ tipo: 'error', texto: 'Describa la novedad.' });
    if (fotos.fotos.length < 1) return setEstado({ tipo: 'error', texto: 'Tome al menos una foto de la carga recibida.' });
    setOcupado(true);
    try {
      const rutas = await subirFotosTransbordo(misionId, fotos.fotos, (t) => setEstado({ tipo: 'avance', texto: t }));
      setEstado({ tipo: 'avance', texto: 'Guardando…' });
      const r = await registrar(asignacionId, misionId, {
        presentacion, unidades: porUnidad ? n : null, kg: porUnidad ? null : n, novedad, nota: nota.trim() || null, fotos: rutas,
      });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) { fotos.limpiar(); router.refresh(); }
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeFallo(err, 'No se pudo guardar la recepción.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <form className="inspeccion" onSubmit={enviar} noValidate>
      {estado && (
        <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>{estado.texto}</div>
      )}
      {esperado?.kg != null && (
        <p className="ayuda">Salió de fábrica: <strong>{textoCantidad(esperado.presentacion, esperado.unidades, esperado.kg)}</strong>.</p>
      )}
      <fieldset disabled={ocupado} style={{ border: 0, padding: 0, margin: 0 }}>
        <div className="rejilla">
          <label><span className="etiqueta-campo">Presentación</span>
            <select value={presentacion} onChange={(e) => setPresentacion(e.target.value)}>
              {PRESENTACIONES.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
            </select>
          </label>
          <label><span className="etiqueta-campo">{porUnidad ? 'Cantidad recibida' : 'Kg recibidos'} <span className="obligatorio" aria-hidden="true">*</span></span>
            <input value={cantidad} onChange={(e) => setCantidad(e.target.value)} inputMode="decimal" maxLength={8}
              placeholder={porUnidad ? 'Ej. 580' : 'Ej. 29000'} />
          </label>
        </div>
        {esperado?.kg != null && <button type="button" className="boton boton-chico secundario" onClick={completo}>Llegó completo</button>}
        {kg != null && esperado?.kg != null && (
          <p className={falta ? 'alerta' : 'ayuda'}>
            {Math.round(kg).toLocaleString('es-BO')} kg de {Math.round(esperado.kg).toLocaleString('es-BO')} kg
            {dif != null && Math.abs(dif) > tolerancia ? ` (diferencia de ${dif.toFixed(1)} %; máximo ${tolerancia.toLocaleString('es-BO')} %)` : ' · dentro de lo permitido'}
          </p>
        )}
        <div className="rejilla">
          <label><span className="etiqueta-campo">Novedad</span>
            <select value={novedad} onChange={(e) => setNovedad(e.target.value as Novedad)}>
              {(Object.keys(NOVEDAD) as Novedad[]).map((k) => <option key={k} value={k}>{NOVEDAD[k]}</option>)}
            </select>
          </label>
          <label><span className="etiqueta-campo">Detalle</span>
            <input value={nota} onChange={(e) => setNota(e.target.value)} maxLength={300} placeholder="Obligatorio si la novedad es «Otra»" />
          </label>
        </div>
      </fieldset>
      <SelectorFotos estado={fotos} texto="Fotos de la carga recibida (1 a 4)" ocupado={ocupado} />
      <div className="acciones-inspeccion">
        <button className="boton" disabled={ocupado}>{ocupado ? 'Guardando…' : 'Guardar recepción'}</button>
      </div>
    </form>
  );
}
