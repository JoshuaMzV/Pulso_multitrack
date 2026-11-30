// Puente C del transpositor Signalsmith Stretch para el motor de audio de PULSO (iOS).
// API en C pura para poder llamarla desde el hilo de audio de Swift sin pasar por Objective-C.
#ifndef PULSO_STRETCH_H
#define PULSO_STRETCH_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PulsoStretch PulsoStretch;

/// Crea un transpositor estéreo (no llamar desde el hilo de audio: reserva memoria)
PulsoStretch *pulso_stretch_create(double sampleRate);
void pulso_stretch_destroy(PulsoStretch *stretch);

/// Latencia total en frames (entrada + salida): la entrada debe ir adelantada esta cantidad
int pulso_stretch_latency(const PulsoStretch *stretch);

/// Tono en semitonos; seguro desde cualquier hilo (se aplica en el siguiente bloque de audio)
void pulso_stretch_set_semitones(PulsoStretch *stretch, float semitones);

/// Conservar el timbre de las voces (formantes) al transponer; seguro desde cualquier hilo
void pulso_stretch_set_preserve_formants(PulsoStretch *stretch, int enabled);

/// Reinicia y pre-calcula la salida con `frames` = latencia de entrada previa, para que el siguiente
/// `process` salga alineado sin hueco (hilo de audio, tras un salto o al activar la transposición)
void pulso_stretch_output_seek(PulsoStretch *stretch, const float *inL, const float *inR, int frames);

/// Procesa `frames` muestras sin cambiar el tempo (hilo de audio, sin reservas de memoria)
void pulso_stretch_process(PulsoStretch *stretch, const float *inL, const float *inR,
                           float *outL, float *outR, int frames);

#ifdef __cplusplus
}
#endif

#endif
