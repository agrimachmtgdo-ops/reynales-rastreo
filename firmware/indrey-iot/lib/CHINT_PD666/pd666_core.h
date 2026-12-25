// INDREY IoT · E2 · Analizador CHINT PD666-2S3 (manual ZTW0.464.0120 V1).
// Núcleo sin Arduino: trama Modbus RTU de lectura (función 03H), CRC, respuesta, flotante ABCD y conversiones.
// Se prueba en la PC con test/test_pd666_core.cpp. Aquí no existe ninguna función que escriba en el medidor.
#pragma once
#include <stddef.h>
#include <stdint.h>

namespace pd666 {

// Registros (Tabla 4 del manual). Datos del lado secundario, flotante IEEE 754 de 32 bits, orden ABCD.
constexpr uint16_t REG_IRAT = 0x0006;   // relación TC, entero 16 bits (1..9999)
constexpr uint16_t REG_URAT = 0x0007;   // relación TP ×10, entero 16 bits (10 = conexión directa)
constexpr uint16_t REG_UAB = 0x2000;    // bloque 0x2000..0x202B: Uab..PFt (44 registros, todos definidos)
constexpr uint16_t REG_FREQ = 0x2044;
constexpr uint16_t REG_IMPEP = 0x101E;
constexpr uint16_t BLOQUE_ELECTRICO_REGS = 0x2C;  // 0x2000..0x202B

constexpr uint8_t FUNC_LEER = 0x03;  // única función que usa este módulo

enum class Resultado : uint8_t {
  Ok = 0,
  SinRespuesta,      // nada llegó antes del plazo
  Corta,             // llegó menos de lo esperado
  CrcMalo,
  OtroEsclavo,       // respondió otra dirección
  Excepcion,         // el medidor respondió con código de excepción Modbus
  FuncionInesperada,
  LargoInesperado,
};

const char *textoResultado(Resultado r);

uint16_t crc16(const uint8_t *datos, size_t n);

/** Arma la trama 03H «leer registros». Devuelve 8 (largo de la trama). */
size_t armarLectura(uint8_t esclavo, uint16_t registro, uint16_t cantidad, uint8_t *trama);

/** Largo de la respuesta correcta a una lectura de `cantidad` registros: 5 + 2·cantidad. */
constexpr size_t largoRespuesta(uint16_t cantidad) { return 5 + 2 * static_cast<size_t>(cantidad); }

/**
 * Revisa una respuesta. Si es correcta, `datos` apunta al primer byte de datos y `excepcion` queda en 0.
 * Si es una excepción Modbus (función | 0x80), devuelve Excepcion y deja el código en `excepcion`.
 */
Resultado revisarRespuesta(const uint8_t *buf, size_t n, uint8_t esclavo, uint16_t cantidad,
                           const uint8_t **datos, uint8_t *excepcion);

/** Flotante IEEE 754 en orden ABCD (byte alto primero) desde 4 bytes. */
float flotanteABCD(const uint8_t *b);
/** Entero con signo de 16 bits, byte alto primero. */
int16_t entero16(const uint8_t *b);

/** Relaciones del medidor ya convertidas. Válidas solo si valida == true. */
struct Relaciones {
  int16_t irat = 0;       // crudo 0x0006
  int16_t urat = 0;       // crudo 0x0007
  float ct = 0;           // = IrAt
  float vt = 0;           // = UrAt / 10
  bool valida = false;
};

/** IrAt 1..9999, UrAt 1..9999 y VT×CT <= 2 500 000 (manual, nota 2 de la tabla 3). */
Relaciones validarRelaciones(int16_t irat, int16_t urat);

/** Valores secundarios crudos tal como los da el medidor (flotantes en unidades de la tabla 4). */
struct Crudos {
  float uab, ubc, uca, ua, ub, uc;
  float ia, ib, ic;
  float pt, pa, pb, pc;
  float qt, qa, qb, qc;
  float st, sa, sb, sc;
  float pft, pfa, pfb, pfc;
};

/** Toma los 88 bytes de datos del bloque 0x2000..0x202B. */
void leerBloqueElectrico(const uint8_t *datos, Crudos *c);

// Conversiones (tabla 5 del manual). raw = flotante leído.
inline float voltajeV(float raw, const Relaciones &r) { return raw * r.vt * 0.1f; }
inline float corrienteA(float raw, const Relaciones &r) { return raw * r.ct * 0.001f; }
inline float potenciaKW(float raw, const Relaciones &r) { return raw * r.vt * r.ct * 0.0001f; }  // W·0.1 → kW
inline float reactivaKvar(float raw, const Relaciones &r) { return raw * r.vt * r.ct * 0.0001f; }
inline float aparenteKVA(float raw, const Relaciones &r) { return raw * r.vt * r.ct * 0.0001f; }
inline float factorPotencia(float raw) { return raw * 0.001f; }
inline float frecuenciaHz(float raw) { return raw * 0.01f; }
inline float energiaKWh(float raw, const Relaciones &r) { return raw * r.vt * r.ct; }

/** Una medición publicada. Si ok es false, el valor NO se usa (no se reemplaza por cero). */
struct Valor {
  float v = 0;
  bool ok = false;
};

/** Mediciones ya convertidas al lado primario, con validez por campo. */
struct Mediciones {
  Valor uab, ubc, uca, u_prom;
  Valor ia, ib, ic, i_prom;
  Valor p_kw, q_kvar, s_kva, pf;
  Valor freq_hz;
  Valor energia_kwh;
  int16_t irat = 0, urat = 0;
  bool p_negativa = false;  // aviso de cableado: potencia activa negativa
};

/** ¿Es un número finito dentro de [min, max]? */
bool dentro(float x, float min, float max);

/**
 * Convierte crudos a primario y marca válido cada campo que sea finito y esté en su rango físico. Los promedios
 * se calculan solo si las tres fases son válidas. Rangos: los mismos que acepta iot_recibir_lote.
 */
void convertir(const Crudos &c, const Relaciones &r, Mediciones *m);
void convertirFrecuencia(float raw, Mediciones *m);
void convertirEnergia(float raw, const Relaciones &r, Mediciones *m);

/**
 * Fragmento JSON para la muestra del contrato del ERP (docs/IOT-E1.md), SIN llaves exteriores, para pegarlo dentro
 * del objeto de la muestra: "motor_current_a":..,"motor_voltage_v":..,"motor_power_kw":..,"motor_pf":..,
 * "motor_energy_kwh":..,"pd666":{...}. Un valor no válido se omite (nunca se manda 0 en su lugar). Si `fresco` es
 * false (medidor sin comunicación o lectura vieja) solo va "pd666":{"estado":"sin_comunicacion"}.
 * `estado` es el texto corto del último resultado. Devuelve el largo escrito, o 0 si no cupo en el buffer.
 */
size_t fragmentoTelemetria(const Mediciones &m, bool fresco, const char *estado, char *buf, size_t n);

}  // namespace pd666
