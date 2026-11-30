// Puente C del transpositor Signalsmith Stretch para el motor de audio de PULSO (iOS).
// API en C pura para poder llamarla desde el hilo de audio de Swift sin pasar por Objective-C.
// Multicanal: cada familia de stems (bajo, voces, teclados…) entra como su propio par de canales,
// igual que la versión web transpone cada stem por separado en lugar de la mezcla completa.
#ifndef PULSO_STRETCH_H
#define PULSO_STRETCH_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PulsoStretch PulsoStretch;

/// Crea un transpositor de `channels` canales (no llamar desde el hilo de audio: reserva memoria)
PulsoStretch *pulso_stretch_create(double sampleRate, int channels);
void pulso_stretch_destroy(PulsoStretch *stretch);

int pulso_stretch_channels(const PulsoStretch *stretch);

/// Latencia total en frames (entrada + salida): la entrada debe ir adelantada esta cantidad
int pulso_stretch_latency(const PulsoStretch *stretch);

/// Tono en semitonos; seguro desde cualquier hilo (se aplica en el siguiente bloque de audio)
void pulso_stretch_set_semitones(PulsoStretch *stretch, float semitones);

/// Reinicia y pre-calcula la salida con `frames` = latencia de entrada previa, para que el siguiente
/// `process` salga alineado sin hueco (hilo de audio). `inputs` tiene `channels` punteros.
void pulso_stretch_output_seek(PulsoStretch *stretch, const float *const *inputs, int frames);

/// Procesa `frames` muestras por canal sin cambiar el tempo (hilo de audio, sin reservas de memoria)
void pulso_stretch_process(PulsoStretch *stretch, const float *const *inputs, float *const *outputs, int frames);

#ifdef __cplusplus
}
#endif

#endif
