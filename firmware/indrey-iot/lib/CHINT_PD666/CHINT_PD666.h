// INDREY IoT · E2 · Lectura del analizador CHINT PD666-2S3 por Modbus RTU (solo lectura).
//
// Corre en su propia tarea de FreeRTOS (núcleo 0 por defecto): el horómetro de GPIO32, la NVS y el envío al ERP
// siguen en el lazo principal sin cambios y nunca esperan al bus RS485. El resto del firmware solo llama a
// instantanea() para copiar la última lectura.
//
// Bus: UART2, RX GPIO16, TX GPIO17, DE/RE GPIO4 (o -1 si el conversor cambia de dirección solo), 9600 8N2,
// dirección 1, función 03H. No hay ninguna función que escriba registros ni que borre la energía.
#pragma once
#ifdef ARDUINO
#include <Arduino.h>
#include <freertos/FreeRTOS.h>
#include <freertos/semphr.h>
#include <freertos/task.h>

#include "pd666_core.h"

struct Pd666Config {
  HardwareSerial *puerto = &Serial2;
  int8_t rx = 16;
  int8_t tx = 17;
  int8_t de_re = 4;               // -1 si el conversor RS485-TTL es de dirección automática
  uint8_t esclavo = 1;
  uint32_t baudios = 9600;
  uint32_t formato = SERIAL_8N2;  // fábrica: n.2 (sin paridad, 2 bits de parada)
  uint16_t plazo_ms = 300;        // espera de respuesta
  uint8_t reintentos = 2;         // por transacción
  uint32_t ciclo_ms = 1000;       // lectura eléctrica
  uint32_t energia_ms = 10000;    // lectura de energía
  uint32_t relaciones_ms = 60000; // relectura de IrAt/UrAt
  uint32_t fresco_ms = 3000;      // una lectura más vieja que esto no se publica
  uint8_t fallas_desconectado = 3;  // ciclos seguidos sin respuesta para declarar «sin comunicación»
  uint32_t espera_desconectado_ms = 5000;
  uint32_t reinicio_puerto_ms = 30000;  // sin comunicación por este tiempo: se reabre el puerto
};

struct Pd666Estado {
  pd666::Mediciones med;        // valores ya convertidos al primario, con validez por campo
  pd666::Relaciones rel;
  bool conectado = false;       // última lectura del bloque eléctrico correcta
  uint32_t leido_ms = 0;        // millis() de la última lectura correcta (0 = nunca)
  pd666::Resultado ultimo = pd666::Resultado::SinRespuesta;
  uint8_t excepcion = 0;        // último código de excepción Modbus, si hubo
  uint32_t lecturas_ok = 0, lecturas_mal = 0, crc_malos = 0, sin_respuesta = 0, excepciones = 0, reaperturas = 0;
};

class ChintPD666 {
 public:
  explicit ChintPD666(const Pd666Config &cfg = Pd666Config()) : cfg_(cfg) {}

  /** Abre el puerto y arranca la tarea. Llamar una vez en setup(), después de iniciar el horómetro. */
  bool iniciar(BaseType_t nucleo = 0, UBaseType_t prioridad = 1, uint32_t pila = 4096);

  /** Copia del último estado (segura entre tareas). */
  Pd666Estado instantanea();

  /** ¿La última lectura correcta es reciente (< fresco_ms)? Si no, no se publican valores. */
  bool fresco(const Pd666Estado &e) const;

  /** Fragmento JSON para la muestra del ERP (ver pd666::fragmentoTelemetria). */
  size_t fragmentoTelemetria(char *buf, size_t n);

  /** Imprime la última lectura en el monitor serie («—» donde no hay dato válido). */
  void imprimir(Print &salida);

 private:
  static void tareaEntrada(void *yo);
  void tarea();
  void abrirPuerto();
  pd666::Resultado leer(uint16_t registro, uint16_t cantidad, uint8_t *resp, const uint8_t **datos, uint8_t *exc);
  pd666::Resultado transaccion(uint16_t registro, uint16_t cantidad, uint8_t *resp, const uint8_t **datos,
                               uint8_t *exc);
  void anotar(pd666::Resultado r, uint8_t exc);

  Pd666Config cfg_;
  Pd666Estado est_;
  SemaphoreHandle_t mutex_ = nullptr;
  TaskHandle_t tarea_ = nullptr;
};
#endif
