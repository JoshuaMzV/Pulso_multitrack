# Estado del producto

Actualizado: 2026-12-02.

## Implementado

- UI JavaScript/HTML/CSS con Show y Edición, temas claro/oscuro y diseño para móvil horizontal.
- Reproducción y mezcla Web Audio, arreglos/secciones, loop y setlists.
- Faders de −60 a +10 dB, retorno a 0 dB con doble clic, ajuste por teclado y sincronización del master entre vistas.
- Onda de Edición basada en picos aproximados del audio cargado, escalada por ganancia y con aviso rojo sobre 0 dBFS. No representa sonoridad LUFS ni normalización automática.
- Perfil al pie de la columna de Edición y acceso compacto para agregar canciones.
- Transposición mediante Signalsmith Stretch conservando tempo; exclusiones de click, guía y batería/percusiones.
- Tonalidad por canción y señalización del tono original; controles de Show y Edición comparten estado.
- Pads continuos actuales sintetizados, selección manual de nota y seguimiento de canción.
- Servidor local con autenticación SQLite, grupos, catálogo, importación ZIP/FLAC y setlists.
- Equipos de alabanza con permisos de setlists en el servidor: cada setlist es del equipo (`scope: "team"`, la ve todo el grupo y solo la editan líder/sublíder) o personal (`scope: "personal"`, solo su dueño). Los miembros ven y descargan las del equipo, crean las suyas y suben canciones para todos; el admin ve y edita todo. Al guardar, el servidor conserva lo que el usuario no puede editar y devuelve `skipped`. En iOS: rol según `leadership_level`, insignias EQUIPO/PERSONAL, "Solo para mí" al crear (líder) y "Guardar como mía" para copiar una del equipo. La web aún no muestra estos indicadores.
- iOS arranca sin setlist (ya no hay setlist de ejemplo integrada): abre solo la última que eligió esa cuenta en el dispositivo, si sigue visible; si no, muestra el selector. Al iniciar o cerrar sesión se descarta la setlist, la canción y el audio de la cuenta anterior. Para agregar canciones hace falta elegir o crear una setlist.
- iOS: "Borrar descargas" en el menú de usuario (cualquier rol) deja el dispositivo en cero: borra canciones descargadas e importadas, caché PCM, temporales y la setlist recordada de cada cuenta. No toca el servidor, la sesión, el tema ni el EQ del master.
- Proyecto Capacitor para Android/iOS. Desarrollo y comprobaciones web en PC.
- iOS nativo (SwiftUI + AVAudioEngine): motor multitrack sample-locked con caché PCM `.caf`, descargas en cola desde el servidor, precarga en segundo plano y transposición en tiempo real con Signalsmith Stretch vendorizado en `ios/App/App/Vendor/signalsmith` (misma librería y preset `cheaper` que la web; tempo conservado; sin límite de tonalidad ni corrección de formantes, que desafinaban y empastaban la mezcla; stems agrupados por familia —bajo, voces, teclados/pads, guitarras, otros— como pares de canales independientes; click, guía y batería excluidos; procesado dentro del callback del deck con la latencia exacta que informa la librería; protección suave contra saturación). Límites acordados: ±1–4 semitonos limpio, ±5–6 con aviso de calidad reducida y loop de sección exacto a nivel de muestra dentro del lector del deck. Cambio de canción con nodo de salida permanente y enrutador de decks en el hilo de audio: "Con pausa" pasa a la siguiente y espera Play; "Al terminar" arranca la siguiente al bloque exacto; "Traslape" la arranca 8 s antes del final mientras la saliente corta click/guía y funde su música (sin traspaso con loop activo; si la siguiente no está lista se comporta como "Con pausa"). EQ paramétrico por stem (4 bandas) y master (6) con el mismo DSP que la web (`dsp/parametric_eq.hpp`) y el mismo formato (`song.mix[stem].eq`); el del master se guarda en el dispositivo. El tono se guarda como `transposeKey`, igual que en la web. Calidad y consumo de CPU de la transposición pendientes de validar de oído en iPad con iOS 16.

## Pendiente o propuesta

- Biblioteca de pads profesionales producidos con VST y muestras propias, incorporada localmente a la app. Familias planteadas: Cálido, Aire y Amplio.
- Se discutieron cuatro notas ancla por familia (C, D#, F#, A), con desplazamientos cercanos y posible prerender de las doce tonalidades. Es una propuesta que requiere pruebas auditivas; no existe un límite universal de semitonos sin artefactos.
- La biblioteca grabada no se implementa en esta reorganización. Los pads actuales siguen usando síntesis.
- Integración profunda del motor C++ con las plataformas móviles, medición de latencia y validación de audio en dispositivos físicos.
- Firma/distribución iOS. Un IPA sin firma producido por CI no equivale a una aplicación instalable mediante el flujo normal de Apple.

## Dirección

Priorizar libertad durante la interpretación: loops, cambios de sección, transiciones a pads y espacio para músicos reales. La latencia inferior a 5 ms es una aspiración, no una medición certificada del producto actual.
