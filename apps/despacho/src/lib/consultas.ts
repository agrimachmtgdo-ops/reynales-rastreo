/** Columnas que usa el tablero en vivo (con datos relacionados). */
export const SELECT_ASIGNACION_EN_VIVO = `
  id, mision_id, etapa, conductor_id, vehiculo_id, transportista_id, ultima_lat, ultima_lon, ultima_velocidad_kmh, ultima_senal, toneladas_cargadas, tramo, toneladas_declaradas, precinto, kg_lotes, emergencia_en, emergencia_motivo, detenido_desde,
  tel_version, tel_bateria, tel_cargando, tel_gps, tel_permiso, tel_estado_en, tel_lote_puntos, tel_lote_desde, tel_pendientes, tel_ahorro, tel_datos, demora_motivo, demora_desde, demora_hasta,
  mision:misiones ( codigo, cliente:clientes ( razon_social ), destino:ubicaciones!misiones_destino_id_fkey ( nombre ) ),
  conductor:conductores ( id, nombre, telefono ),
  vehiculo:vehiculos ( placa ),
  transportista:transportistas ( razon_social, telefono )
`;
