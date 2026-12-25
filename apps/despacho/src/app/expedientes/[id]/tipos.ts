import type { Requisito, Yo } from '@/lib/gd/textos';

export interface Persona { id: string; nombre: string; area: string }
export interface Version { id: string; numero: number; variante: string; mime: string; nombre_original: string | null; motivo: string | null; subido_en: string; bytes: number }
export interface Documento { id: string; tipo: string; numero: string | null; fecha: string | null; vigencia: string | null; vigente_desde: string | null; vigente_hasta: string | null; reservado: boolean; estado: string; motivo: string | null; creado_por: string; creado_en: string; /** Peso neto que dice una lista de empaque. */ kg_neto: number | null; gd_versiones: Version[] }
export interface Factura {
  id: string; documento_id: string; emisor_nit: string | null; cuf: string | null; cuf_leido: string | null; numero: string | null; fecha_emision: string | null; comprador: string | null; comprador_nit: string | null; sucursal: number | null; punto_venta: number | null;
  moneda: string | null; tipo_cambio: number | null; mercaderia: number | null; flete_nacional: number | null; flete_internacional: number | null; otros_gastos: number | null; descuento: number | null; total: number | null;
  estado_sin: string; etapa: string; respaldo_id: string | null; sustituida_por: string | null; revision: number;
  /** De GD-03: clase de factura según su CUF (1 compra y venta, 3 comercial de exportación), total en bolivianos e Incoterm. */
  sector: number | null; total_bob: number | null; incoterm: string | null;
}
export interface Linea { factura_id: string; renglon: number; clase: string; codigo: string | null; descripcion: string; producto_id: string | null; unidad: string | null; cantidad: number; kg_unidad: number | null; kg: number | null; precio: number; descuento: number; importe: number }
export interface Vinculacion { factura_id: string; estado: string; vinculo_id: string | null; destino_tipo: string | null; destino_id: string | null; cambio_en_finanzas: boolean; dudas: string[]; pendientes: string[]; condicion_fiscal: string; fiscalmente_confirmada: boolean }
export interface Enlace { id: string; tipo: string; destino_id: string; texto: string | null; detalle: string | null; factura_id: string | null; version_id: string | null; activo: boolean }
export interface Observacion { id: string; documento_id: string | null; factura_id: string | null; regla: string; gravedad: string; detalle: string; responsable_id: string | null; vence: string | null; estado: string; resolucion: string | null; creado_en: string; resuelta_en: string | null }
export interface Contexto {
  yo: Yo; expediente: { id: string; codigo: string; titulo: string; mercado: string; pais: string | null; estado: string; cliente_id: string | null; cliente: string | null; responsable_id: string | null };
  editable: boolean; personas: Persona[]; requisitos: Requisito[]; documentos: Documento[]; facturas: Factura[]; vinculacion: Vinculacion[]; enlaces: Enlace[]; observaciones: Observacion[];
}
export const versiones = (d?: Documento) => [...(d?.gd_versiones ?? [])].sort((a, b) => b.numero - a.numero);
export type Nombre = (id: string | null) => string;
