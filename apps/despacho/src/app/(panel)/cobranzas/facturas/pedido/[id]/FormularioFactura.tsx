'use client';
import { useMemo, useState } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import { leerNumero } from '@/lib/numeros';
import { cifra, monto as dinero, type Moneda } from '@/lib/cobranzas';
import { montoSugerido, type EnvioPedido } from '@/lib/ventas';
import { registrarFacturaVenta } from '../../acciones';

export interface CuotaPorFacturar { id: string; numero: number; monto: number; termino: string; vence_regla: string; pagado: number }

/**
 * E4a · Registrar factura (diseño «Ventas - E4 facturas del pedido»): número, fecha, envíos que cubre, DEX y archivo.
 * La factura se une a las cuotas sin factura; si cubre menos que una cuota, la cuota se divide.
 */
export default function FormularioFactura({ pedido, cliente, moneda, precio, porFacturar, cuotas, envios, hoy }: {
  pedido: string; cliente: string; moneda: Moneda; precio: number | null; porFacturar: number;
  cuotas: CuotaPorFacturar[]; envios: EnvioPedido[]; hoy: string;
}) {
  const router = useRouter();
  const libres = envios.filter((e) => !e.factura);
  const [elegidos, setElegidos] = useState<string[]>(libres.filter((e) => e.despachado > 0).map((e) => e.id));
  const [cuotasSel, setCuotasSel] = useState<string[]>(cuotas.map((q) => q.id));
  const [numero, setNumero] = useState('');
  const [fecha, setFecha] = useState(hoy);
  const [montoTexto, setMontoTexto] = useState('');
  const [venceEl, setVenceEl] = useState('');
  const [dexNumero, setDexNumero] = useState('');
  const [dexFecha, setDexFecha] = useState('');
  const [nota, setNota] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<{ tipo: 'error' | 'ok' | 'avance'; texto: string } | null>(null);
  const sugerido = useMemo(() => montoSugerido(envios, elegidos, precio, porFacturar), [envios, elegidos, precio, porFacturar]);
  const montoNum = leerNumero(montoTexto);
  const enCuotas = cuotas.filter((q) => cuotasSel.includes(q.id)).reduce((s, q) => s + q.monto, 0);
  const pasa = montoNum != null && montoNum > enCuotas + 0.005;
  const conFechaFija = cuotas.some((q) => cuotasSel.includes(q.id) && q.vence_regla === 'fecha');

  const alternar = (lista: string[], set: (v: string[]) => void, id: string) => set(lista.includes(id) ? lista.filter((x) => x !== id) : [...lista, id]);

  async function guardar(e: React.FormEvent) {
    e.preventDefault();
    if (!numero.trim()) return setEstado({ tipo: 'error', texto: 'Escriba el número de la factura.' });
    if (montoNum == null || !(montoNum > 0)) return setEstado({ tipo: 'error', texto: 'Escriba el monto de la factura.' });
    if (!cuotasSel.length) return setEstado({ tipo: 'error', texto: 'Elija al menos una cuota.' });
    if (pasa) return setEstado({ tipo: 'error', texto: `La factura pasa lo que falta facturar en esas cuotas (${dinero(enCuotas, moneda)}).` });
    let ruta: string | null = null;
    try {
      if (archivo) {
        setEstado({ tipo: 'avance', texto: 'Preparando el archivo…' });
        const { prepararArchivo } = await import('@/lib/comprimir');
        const listo = await prepararArchivo(archivo);
        ruta = `${cliente}/ven/${crypto.randomUUID()}.${listo.extension}`;
        await subirConAvance(ruta, listo.blob, listo.tipo, (p) => setEstado({ tipo: 'avance', texto: `Subiendo la factura… ${p} %` }), 'cobranzas');
      }
    } catch {
      return setEstado({ tipo: 'error', texto: 'No se pudo subir el archivo. Revise la conexión o registre la factura sin archivo.' });
    }
    setEstado({ tipo: 'avance', texto: 'Guardando…' });
    const r = await registrarFacturaVenta({
      pedido_id: pedido, cuotas: cuotasSel, envios: elegidos, numero, fecha, monto: montoNum, vence_el: venceEl || null,
      dex_numero: dexNumero.trim() || null, dex_fecha: dexFecha || null, archivo_ruta: ruta, nota: nota.trim() || null,
    });
    setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
    if (r.ok) {
      setNumero(''); setMontoTexto(''); setDexNumero(''); setDexFecha(''); setNota(''); setArchivo(null); setVenceEl('');
      router.refresh();
    }
  }

  if (!cuotas.length) {
    return <p className="ayuda">No hay cuotas por facturar. Si el pedido aún no tiene cuotas, genérelas desde la tarjeta «Pagos» del pedido.</p>;
  }
  return (
    <form className="ven-form" onSubmit={guardar}>
      <div className="ven-form-fila">
        <label>Número de factura<input value={numero} onChange={(e) => setNumero(e.target.value)} maxLength={40} required /></label>
        <label>Fecha de la factura<input type="date" value={fecha} max={hoy} onChange={(e) => setFecha(e.target.value)} required /></label>
        <label>Monto ({moneda === 'USD' ? 'US$' : 'Bs'})
          <input inputMode="decimal" value={montoTexto} onChange={(e) => setMontoTexto(e.target.value)} placeholder={sugerido != null ? cifra(sugerido) : ''} required />
        </label>
      </div>
      {sugerido != null && (
        <p className="ayuda">Sugerido por lo despachado de los envíos elegidos: <strong>{dinero(sugerido, moneda)}</strong>{' '}
          <button type="button" className="boton-enlace" onClick={() => setMontoTexto(cifra(sugerido))}>Usar</button></p>
      )}
      <fieldset className="ven-elegir">
        <legend>Cuotas que cubre</legend>
        {cuotas.map((q) => (
          <label key={q.id} className="ven-check">
            <input type="checkbox" checked={cuotasSel.includes(q.id)} onChange={() => alternar(cuotasSel, setCuotasSel, q.id)} />
            Cuota {q.numero} · {dinero(q.monto, moneda)}{q.pagado > 0 ? ` · pagado ${dinero(q.pagado, moneda)}` : ''}
          </label>
        ))}
        <small>Se cubren en orden; si el monto es menor, la última cuota se divide y el resto queda por facturar.</small>
      </fieldset>
      {libres.length > 0 && (
        <fieldset className="ven-elegir">
          <legend>Envíos que cubre</legend>
          {libres.map((e) => (
            <label key={e.id} className="ven-check">
              <input type="checkbox" checked={elegidos.includes(e.id)} onChange={() => alternar(elegidos, setElegidos, e.id)} />
              Envío {e.numero} · {e.despachado > 0 ? `${e.despachado.toLocaleString('es-BO')} t despachadas` : `${e.toneladas.toLocaleString('es-BO')} t programadas`}
              {e.factura_mision ? ` · factura en la misión: ${e.factura_mision}` : ''}
            </label>
          ))}
        </fieldset>
      )}
      <div className="ven-form-fila">
        <label>DEX (opcional)<input value={dexNumero} onChange={(e) => setDexNumero(e.target.value)} maxLength={40} /></label>
        <label>Fecha del DEX<input type="date" value={dexFecha} max={hoy} onChange={(e) => setDexFecha(e.target.value)} /></label>
        {conFechaFija && <label>Vence el (opcional)<input type="date" value={venceEl} onChange={(e) => setVenceEl(e.target.value)} /></label>}
      </div>
      <label>Archivo de la factura (PDF o foto, opcional)
        <input type="file" accept="application/pdf,image/*" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} />
      </label>
      <label>Nota (opcional)<input value={nota} onChange={(e) => setNota(e.target.value)} maxLength={300} /></label>
      {estado && <p role="status" className={estado.tipo === 'error' ? 'mensaje-error' : estado.tipo === 'ok' ? 'mensaje-ok' : 'ayuda'}>{estado.texto}</p>}
      <div className="botones"><button className="boton" type="submit" disabled={estado?.tipo === 'avance'}>Registrar factura</button></div>
    </form>
  );
}
