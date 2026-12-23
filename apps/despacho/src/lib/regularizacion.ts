/** Regularización histórica de pedidos: hechos anteriores al sistema que Gerencia reconoce con respaldo. */
export interface NotaRegularizable { id: string; codigo: string; fecha: string; kg: number; estado: string }
export interface Regularizacion {
  id: string; numero: number; estado: 'propuesta' | 'aplicada' | 'rechazada' | 'anulada';
  entrega: boolean; entrega_fecha: string | null;
  cobro_monto: number | null; cobro_moneda: 'USD' | 'BOB' | null; cobro_fecha: string | null; cobro_cuenta: string | null; cobro_operacion: string | null;
  factura_numero: string | null; factura_fecha: string | null;
  motivo: string; respaldo: string; archivo: string | null; pedido_kg: number; reconocido_kg: number; diferencia_motivo: string | null;
  propuso: string | null; propuesto_en: string; decidio: string | null; decidido_en: string | null; decision_nota: string | null;
  anulo: string | null; anulado_en: string | null; anulado_motivo: string | null;
  notas: { codigo: string; kg: number }[];
}
export interface VistaRegularizacion {
  puede_decidir: boolean; pedido_kg: number;
  envios: { numero: number; estado: string; camiones: number; terminados: number; kg: number; transbordo: boolean }[];
  notas: NotaRegularizable[];
  cuotas: { moneda: 'USD' | 'BOB'; saldo: number; factura: string | null }[];
  historial: Regularizacion[];
}

export const codigoRegularizacion = (n: number) => `REG-${String(n).padStart(4, '0')}`;
export const ESTADO_REGULARIZACION: Record<Regularizacion['estado'], string> = {
  propuesta: 'Por decidir', aplicada: 'Aplicada', rechazada: 'Rechazada', anulada: 'Anulada',
};

export interface Situacion { comercial: string; logistica: string; facturacion: string; financiera: string | null; factura_anterior: string | null }
type Tono = 'ok' | 'pendiente' | 'alerta' | 'neutro';
const T: Record<string, Record<string, [string, Tono]>> = {
  comercial: { borrador: ['Borrador', 'neutro'], abierto: ['Abierto', 'pendiente'], cumplido: ['Cumplido', 'ok'], cerrado: ['Cerrado', 'ok'], cancelado: ['Cancelado', 'neutro'] },
  logistica: { sin_salida: ['Sin salida', 'neutro'], parcial: ['Despacho parcial', 'pendiente'], en_camino: ['Despachado, falta la entrega', 'pendiente'], entregado: ['Entregado', 'ok'], venta_local: ['Retirado por venta local', 'ok'] },
  facturacion: { sin_salida: ['Nada por facturar todavía', 'neutro'], por_facturar: ['Por facturar', 'pendiente'], parcial: ['Facturado en parte', 'pendiente'], facturado: ['Facturado', 'ok'],
    factura_en_cuota: ['Factura anotada en la cuota', 'ok'], anterior: ['Facturado antes del sistema', 'ok'], venta_local: ['En sus notas de venta', 'ok'] },
  financiera: { sin_cuotas: ['Sin cuotas', 'neutro'], pendiente: ['Por cobrar', 'pendiente'], parcial: ['Cobrado en parte', 'pendiente'], vencido: ['Vencido', 'alerta'], pagado: ['Cobrado', 'ok'], venta_local: ['En sus notas de venta', 'ok'] },
};
export const NOMBRE_SITUACION = { comercial: 'Pedido', logistica: 'Entrega', facturacion: 'Facturación', financiera: 'Cobro' } as const;

/** Las cuatro situaciones del pedido: cada una se cierra por su cuenta. La de cobro falta si el usuario no la ve. */
export function situaciones(s: Situacion): { clave: string; nombre: string; texto: string; tono: Tono }[] {
  return (Object.keys(NOMBRE_SITUACION) as (keyof typeof NOMBRE_SITUACION)[]).filter((k) => s[k]).map((k) => {
    const [texto, tono] = T[k]![s[k]!] ?? [String(s[k]), 'neutro' as Tono];
    return { clave: k, nombre: NOMBRE_SITUACION[k], texto: k === 'facturacion' && s.factura_anterior ? `${texto} (${s.factura_anterior})` : texto, tono };
  });
}

/** Frase con lo que cambia al aplicar, para que Gerencia decida sabiendo el efecto exacto. */
export function efectos(r: Regularizacion): string[] {
  const kg = (n: number) => `${Number(n).toLocaleString('es-BO')} kg`;
  const e: string[] = [];
  if (r.entrega) e.push(`Reconoce entregados ${kg(r.reconocido_kg)} que ya salieron. No crea camiones ni descuenta existencias.`);
  if (r.notas.length) e.push(`Cubre el pedido con ${r.notas.map((n) => n.codigo).join(', ')} (${kg(r.reconocido_kg)}). Las cuotas del pedido se anulan, porque el cobro está en esas notas.`);
  if (r.cobro_monto) e.push(`Baja la deuda del pedido en ${r.cobro_moneda === 'USD' ? 'USD' : 'Bs'} ${Number(r.cobro_monto).toLocaleString('es-BO', { minimumFractionDigits: 2 })}. No suma en ningún banco ni caja.`);
  if (r.factura_numero) e.push(`Los camiones dejan de aparecer por facturar: ya tienen la factura ${r.factura_numero}.`);
  const dif = Number(r.reconocido_kg) - Number(r.pedido_kg);
  if ((r.entrega || r.notas.length) && Math.abs(dif) >= 0.5) e.push(`Diferencia con lo pedido: ${dif > 0 ? '+' : '−'}${kg(Math.abs(dif))}. Queda anotada; no se ajusta.`);
  return e;
}
