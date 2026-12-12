'use client';
import { mensajeFallo } from '@/lib/subir';
import { useState, type FormEvent } from 'react';
import { useRouter } from 'next/navigation';
import { PRESENTACIONES } from '@/lib/lotes';
import { leerKg } from '@/lib/pesos';
import { NOVEDAD, textoCantidad, type Novedad } from '@/lib/entrega';
import type { DatosRecepcion, Resultado } from '@/app/transbordo/acciones';
import { SelectorFotos, subirFotosTransbordo, usarFotos } from './FotosTransbordo';
import { ESTADO_PRECINTO, type EstadoPrecinto } from '@/lib/precinto';

const kgPorUnidad = (p: string) => PRESENTACIONES.find((x) => x.id === p)?.kg ?? null;
/** «29.000» = 29.000 kg (punto de miles, como en la balanza). */
const numero = (t: string) => leerKg(t);

/**
 * Recepción de un camión del tramo anterior en el transbordo: el operador (o despacho, si la empresa
 * no tiene cuenta) cuenta lo que llegó, revisa el precinto con foto, marca la novedad y toma al menos
 * una foto. En granel pide el ticket de balanza con su foto. Una diferencia no bloquea: despacho
 * recibe el aviso. Al guardar, el camión queda «Entregado en transbordo».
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
  const [precinto, setPrecinto] = useState<EstadoPrecinto | ''>('');
  const [precintoLeido, setPrecintoLeido] = useState('');
  const [ticket, setTicket] = useState('');
  const fotos = usarFotos();
  const fotoPrecinto = usarFotos(1);
  const fotoTicket = usarFotos(1);
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);

  const porUnidad = kgPorUnidad(presentacion);
  const n = numero(cantidad);
  const kg = n == null || Number.isNaN(n) ? null : porUnidad ? n * porUnidad : n;
  const dif = kg != null && esperado?.kg ? ((kg - esperado.kg) / esperado.kg) * 100 : null;
  // En sacos y big bags se compara el número de unidades; en granel, los kg con la tolerancia.
  const comparaUnidades = !!porUnidad && esperado?.unidades != null && esperado.presentacion === presentacion;
  const difUnidades = comparaUnidades && n != null && Number.isInteger(n) ? n - (esperado!.unidades as number) : null;
  const fuera = comparaUnidades ? difUnidades != null && difUnidades !== 0 : dif != null && Math.abs(dif) > tolerancia;
  const granel = presentacion === 'granel';

  const completo = () => {
    if (!esperado) return;
    setCantidad(String(porUnidad && esperado.unidades != null && esperado.presentacion === presentacion ? esperado.unidades : esperado.kg ?? ''));
  };

  async function enviar(e: FormEvent) {
    e.preventDefault();
    setEstado(null);
    if (kg == null || kg < 0) return setEstado({ tipo: 'error', texto: porUnidad ? 'Escriba cuántos sacos o big bags recibió.' : 'Escriba los kilos que recibió.' });
    if (porUnidad && !Number.isInteger(n)) return setEstado({ tipo: 'error', texto: 'La cantidad de sacos o big bags es un número entero.' });
    if (novedad === 'otra' && nota.trim().length < 3) return setEstado({ tipo: 'error', texto: 'Describa la novedad.' });
    if (!precinto) return setEstado({ tipo: 'error', texto: 'Indique cómo llegó el precinto.' });
    if (precinto !== 'sin_precinto' && fotoPrecinto.fotos.length < 1) return setEstado({ tipo: 'error', texto: 'Tome la foto del precinto.' });
    if (granel && (ticket.trim().length < 2 || fotoTicket.fotos.length < 1)) {
      return setEstado({ tipo: 'error', texto: 'En granel, escriba el número del ticket de balanza y tome su foto.' });
    }
    if (fotos.fotos.length < 1) return setEstado({ tipo: 'error', texto: 'Tome al menos una foto de la carga recibida.' });
    setOcupado(true);
    try {
      const avance = (t: string) => setEstado({ tipo: 'avance', texto: t });
      const rutas = await subirFotosTransbordo(misionId, fotos.fotos, avance);
      const [rutaPrecinto] = precinto !== 'sin_precinto' ? await subirFotosTransbordo(misionId, fotoPrecinto.fotos, () => avance('Subiendo la foto del precinto…')) : [];
      const [rutaTicket] = granel ? await subirFotosTransbordo(misionId, fotoTicket.fotos, () => avance('Subiendo la foto del ticket…')) : [];
      setEstado({ tipo: 'avance', texto: 'Guardando…' });
      const r = await registrar(asignacionId, misionId, {
        presentacion, unidades: porUnidad ? n : null, kg: porUnidad ? null : n, novedad, nota: nota.trim() || null, fotos: rutas,
        precinto_estado: precinto, precinto_leido: precintoLeido.trim() || null, precinto_foto: rutaPrecinto ?? null,
        ticket_balanza: granel ? ticket.trim() : null, ticket_foto: rutaTicket ?? null,
      });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) { fotos.limpiar(); fotoPrecinto.limpiar(); fotoTicket.limpiar(); router.refresh(); }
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
          <label><span className="etiqueta-campo">{porUnidad ? 'Cantidad recibida' : 'Kg recibidos'} <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
            <input aria-required="true" value={cantidad} onChange={(e) => setCantidad(e.target.value)} inputMode="decimal" maxLength={8}
              placeholder={porUnidad ? 'Ej. 580' : 'Ej. 29000'} />
          </label>
        </div>
        {esperado?.kg != null && <button type="button" className="boton boton-chico secundario" onClick={completo}>Llegó completo</button>}
        {comparaUnidades && difUnidades != null ? (
          <p className={fuera ? 'alerta' : 'ayuda'}>
            {n} de {esperado!.unidades} {PRESENTACIONES.find((p) => p.id === presentacion)?.unidad}
            {fuera ? ` (${difUnidades! > 0 ? 'sobran' : 'faltan'} ${Math.abs(difUnidades!)}). Puede guardar: despacho recibirá el aviso.` : ' · completo'}
          </p>
        ) : kg != null && esperado?.kg != null && (
          <p className={fuera ? 'alerta' : 'ayuda'}>
            {Math.round(kg).toLocaleString('es-BO')} kg de {Math.round(esperado.kg).toLocaleString('es-BO')} kg
            {fuera ? ` (diferencia de ${dif!.toFixed(1)} %; máximo ${tolerancia.toLocaleString('es-BO')} %). Puede guardar: despacho recibirá el aviso.` : ' · dentro de lo permitido'}
          </p>
        )}
        {granel && (
          <label><span className="etiqueta-campo">N.º del ticket de balanza <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
            <input aria-required="true" value={ticket} onChange={(e) => setTicket(e.target.value)} maxLength={40} placeholder="Ej. 004512" />
          </label>
        )}
        <div className="rejilla">
          <label><span className="etiqueta-campo">Precinto al llegar <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
            <select aria-required="true" value={precinto} onChange={(e) => setPrecinto(e.target.value as EstadoPrecinto | '')}>
              <option value="">Elegir…</option>
              {(Object.keys(ESTADO_PRECINTO) as EstadoPrecinto[]).map((k) => <option key={k} value={k}>{ESTADO_PRECINTO[k]}</option>)}
            </select>
          </label>
          {precinto && precinto !== 'sin_precinto' && (
            <label><span className="etiqueta-campo">Número que se lee</span>
              <input value={precintoLeido} onChange={(e) => setPrecintoLeido(e.target.value)} maxLength={60} placeholder="Ej. PR-004512" />
            </label>
          )}
        </div>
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
      {precinto && precinto !== 'sin_precinto' && <SelectorFotos estado={fotoPrecinto} texto="Foto del precinto" ocupado={ocupado} />}
      {granel && <SelectorFotos estado={fotoTicket} texto="Foto del ticket de balanza" ocupado={ocupado} />}
      <SelectorFotos estado={fotos} texto="Fotos de la carga recibida (1 a 4)" ocupado={ocupado} />
      <div className="acciones-inspeccion">
        <button className="boton" disabled={ocupado}>{ocupado ? 'Guardando…' : 'Guardar recepción'}</button>
      </div>
    </form>
  );
}
