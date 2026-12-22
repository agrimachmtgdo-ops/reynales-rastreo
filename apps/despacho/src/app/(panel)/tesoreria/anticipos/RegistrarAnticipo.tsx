'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import { leerMonto, monto as dinero, type Moneda } from '@/lib/tesoreria';
import { MEDIO_PAGO_CXP, type MedioPago } from '@/lib/cxp';
import { registrarAnticipoCxp } from './acciones';

export interface OpcionTercero { id: string; nombre: string }
export interface OpcionCentro { id: string; codigo: string; nombre: string }
export interface OpcionCuenta { id: string; nombre: string; moneda: Moneda; clase: 'banco' | 'caja' }
type Estado = { tipo: 'ok' | 'error' | 'avance'; texto: string } | null;

/**
 * E6a · Entregar anticipo a un proveedor (diseño «E6 anticipos entregados y recibidos»). Maní y estiba siguen en sus
 * módulos. Todo anticipo pide dos aprobaciones; recién aprobado sale el dinero.
 */
export default function RegistrarAnticipo({ terceros, centros, cuentas, hoy, limitePropietario }: {
  terceros: OpcionTercero[]; centros: OpcionCentro[]; cuentas: OpcionCuenta[]; hoy: string; limitePropietario: number;
}) {
  const router = useRouter();
  const [tercero, setTercero] = useState('');
  const [finalidad, setFinalidad] = useState('');
  const [entrega, setEntrega] = useState('');
  const [centro, setCentro] = useState('');
  const [cuenta, setCuenta] = useState('');
  const [medio, setMedio] = useState<MedioPago>('transferencia');
  const [fecha, setFecha] = useState(hoy);
  const [montoTxt, setMontoTxt] = useState('');
  const [referencia, setReferencia] = useState('');
  const [nota, setNota] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<Estado>(null);
  const [ocupado, setOcupado] = useState(false);

  const cta = cuentas.find((c) => c.id === cuenta) ?? null;
  const valor = leerMonto(montoTxt);

  async function registrar() {
    setEstado(null);
    if (!tercero) return setEstado({ tipo: 'error', texto: 'Elija a quién se entrega el anticipo.' });
    if (finalidad.trim().length < 5) return setEstado({ tipo: 'error', texto: 'Escriba para qué es el anticipo (al menos 5 letras).' });
    if (!cta) return setEstado({ tipo: 'error', texto: 'Elija de qué cuenta o caja sale.' });
    if (valor === null || valor <= 0) return setEstado({ tipo: 'error', texto: 'Escriba el monto del anticipo.' });
    setOcupado(true);
    try {
      let ruta: string | null = null;
      if (archivo) {
        const { prepararArchivo } = await import('@/lib/comprimir');
        setEstado({ tipo: 'avance', texto: 'Preparando el comprobante…' });
        const listo = await prepararArchivo(archivo);
        ruta = `cxp/${fecha.slice(0, 4)}/${crypto.randomUUID()}.${listo.extension}`;
        await subirConAvance(ruta, listo.blob, listo.tipo, (p) => setEstado({ tipo: 'avance', texto: `Subiendo el comprobante… ${p} %` }), 'tesoreria');
      }
      const r = await registrarAnticipoCxp({
        tercero_id: tercero, finalidad: finalidad.trim(), entrega_esperada: entrega || null, centro_id: centro || null, cuenta_id: cta.id,
        medio, fecha, monto: valor, referencia: referencia.trim() || null, nota: nota.trim() || null, comprobante_ruta: ruta,
      });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje ?? (r.ok ? 'Listo.' : 'No se pudo registrar.') });
      if (r.ok) {
        setTercero(''); setFinalidad(''); setEntrega(''); setMontoTxt(''); setReferencia(''); setNota(''); setArchivo(null);
        router.refresh();
      }
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo registrar el anticipo.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <section className="tarjeta teso-panel" aria-labelledby="titulo-nuevo-anticipo">
      <h2 id="titulo-nuevo-anticipo">Entregar anticipo a un proveedor</h2>
      <p className="ayuda">Insumos, sacos, repuestos o servicios. El maní se adelanta en Acopio y la estiba en Almacén.</p>
      <div className="teso-form">
        <label>A quién
          <select value={tercero} onChange={(e) => setTercero(e.target.value)} required>
            <option value="">Elija el proveedor…</option>
            {terceros.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
          </select></label>
        <label>Para qué es<input value={finalidad} maxLength={300} onChange={(e) => setFinalidad(e.target.value)} placeholder="Ej.: 20.000 sacos de 50 kg" /></label>
        <label>Cuándo entrega (opcional)<input type="date" value={entrega} min={fecha} onChange={(e) => setEntrega(e.target.value)} /></label>
        <label>Centro de costo (opcional)
          <select value={centro} onChange={(e) => setCentro(e.target.value)}>
            <option value="">Sin centro</option>
            {centros.map((c) => <option key={c.id} value={c.id}>{c.codigo} · {c.nombre}</option>)}
          </select></label>
        <label>Sale de
          <select value={cuenta} onChange={(e) => { setCuenta(e.target.value); const c = cuentas.find((x) => x.id === e.target.value); if (c) setMedio(c.clase === 'caja' ? 'efectivo' : 'transferencia'); }}>
            <option value="">Elija la cuenta o caja…</option>
            {cuentas.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
          </select></label>
        <label>Cómo
          <select value={medio} onChange={(e) => setMedio(e.target.value as MedioPago)}>
            {(Object.keys(MEDIO_PAGO_CXP) as MedioPago[]).map((m) => <option key={m} value={m}>{MEDIO_PAGO_CXP[m]}</option>)}
          </select></label>
        <label>Fecha en que sale el dinero<input type="date" value={fecha} onChange={(e) => setFecha(e.target.value)} /></label>
        <label>Monto{cta ? ` (${cta.moneda === 'USD' ? 'USD' : 'Bs'})` : ''}<input inputMode="decimal" value={montoTxt} onChange={(e) => setMontoTxt(e.target.value)} /></label>
        <label>Referencia (opcional)<input value={referencia} maxLength={120} onChange={(e) => setReferencia(e.target.value)} /></label>
        <label>Comprobante o proforma (opcional)<input className="teso-archivo" type="file" accept="application/pdf,image/jpeg,image/png,image/webp" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} /></label>
        <label>Nota<input value={nota} maxLength={500} onChange={(e) => setNota(e.target.value)} placeholder="Opcional" /></label>
      </div>
      <div className="anticipo-aviso">
        <strong>Necesita 2 aprobaciones (todo anticipo)</strong>
        <span>Las dan administración o gerencia, personas distintas de quien registra. Desde {dinero(limitePropietario, 'BOB')} una de ellas es del propietario. Recién aprobado sale el dinero y queda «Por revisar» en el libro.</span>
      </div>
      {estado && <p className={estado.tipo === 'error' ? 'mensaje-error' : estado.tipo === 'ok' ? 'mensaje-ok' : 'ayuda'} role={estado.tipo === 'error' ? 'alert' : 'status'}>{estado.texto}</p>}
      <button type="button" className="boton" disabled={ocupado} onClick={registrar}>{ocupado ? 'Registrando…' : 'Registrar anticipo'}</button>
    </section>
  );
}
