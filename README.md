<img src="Mumblie/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="Mumblie" width="104">

# Mumblie

Walkie-talkie para iPhone con iOS 18 o posterior. El cliente Mumble está escrito en Swift y la interfaz en SwiftUI. Se compila con Xcode 27 sin paquetes externos. Disponible en español, inglés, alemán, francés, italiano, japonés y coreano.

## Conectar y hablar

1. Pulsa el botón naranja o el engranaje. Escribe tu nombre en Mumble, la dirección y el puerto del servidor. Después introduce la contraseña si hace falta. El puerto habitual es 64738.
2. Pulsa **Guardar y conectar**. La pantalla muestra el canal confirmado por el servidor y el número de participantes, incluyéndote. Toca **Canales** para ver quién está o entrar en otro canal. Las flechas recorren la lista.
3. Mantén pulsado **PTT** para transmitir. En el primer uso, concede permiso de micrófono y vuelve a pulsar. Suelta para escuchar. Dos iPhone que usen el mismo servidor y canal deben elegir nombres distintos.
4. Si tu iPhone tiene [botón de Acción](https://support.apple.com/es-es/guide/shortcuts/apdfea15680b/ios), ve a **Ajustes → Botón de Acción → Atajo**, busca **Mumblie** y selecciona **Alternar transmisión**. Con la radio conectada, acciona el botón una vez para hablar y otra para parar. También puedes tocar PTT para cortar la transmisión. Con la radio apagada, el atajo abre la configuración o conecta sin transmitir.

El atajo de iOS se ejecuta una vez por activación. La pulsación continua con detección de la suelta se hace en pantalla. El [botón lateral de bloqueo](https://developer.apple.com/documentation/appintents/hardware-interactions) y el botón de Acción son controles distintos.

La comunicación es semidúplex. La transmisión se corta tras 60 segundos, al perder el foco, al perder el permiso de voz en el canal o al interrumpirse el audio. La pantalla permanece encendida durante la conexión. La radio se desconecta al pasar a segundo plano. La escucha con la pantalla bloqueada requeriría integrar [Push to Talk de Apple](https://developer.apple.com/documentation/pushtotalk) y un servicio de notificaciones compatible con el servidor.

## Servidores públicos en TestFlight 26.12.6

Abre **Ajustes de radio → Servidores públicos**, elige una sala y pulsa **Conectar**. El alias temporal se puede editar. Para hablar con otra persona, elegid la misma sala en el mismo servidor y usad alias distintos.

- [GameMania](https://gamemania.org/en/mumble-en/) ofrece **Talk 1**, **Talk 2** y **Talk 3**.
- [Chapril](https://www.chapril.org/mumble) propone sus salas con nombres de playas. Mumblie incluye **Bol**, **Caprera** y **El Nido**.

La lista está integrada en la app. Abrirla no consulta los servidores. El enlace de cada operador permite leer sus condiciones. Al conectar como invitado, el servidor verá tu IP y el alias elegido. Comprueba quién está en la sala antes de transmitir. La app conserva el servidor personal, evita enviar contraseñas en este modo y comprueba el canal con el servidor antes de habilitar PTT o Morse. Si la sala ya no está disponible, elige otra.

## Morse en TestFlight 26.12.5

Toca **MORSE** en la rejilla del altavoz. La flecha superior devuelve la radio al modo de voz. La velocidad se regula con − y +, de 6 a 20 palabras por minuto (WPM). Un punto dura 1,2 segundos divididos por las WPM. Una raya dura tres puntos. Las pausas son de uno, tres y siete puntos entre señales, letras y palabras, respectivamente, según [UIT-R M.1677](https://www.itu.int/rec/R-REC-M.1677/en).

- **Manual** emite en el canal conectado. Toca brevemente el botón naranja CW para un punto o mantenlo pulsado para una raya. Las dos teclas pequeñas generan señales de duración fija. La pantalla muestra el texto mientras escribes.
- **Escribir** convierte un mensaje a Morse internacional. Admite A–Z, Ñ, cifras y signos habituales. Normaliza las vocales acentuadas y señala los caracteres incompatibles. **Escuchar** reproduce el mensaje solo en el iPhone. **Emitir** envía los tonos al canal y **Detener** corta la emisión. Cada mensaje debe caber en 60 segundos.
- **Recibir** interpreta los tonos de 700 Hz del audio del canal. Usa la velocidad del emisor como referencia. El receptor ajusta la duración estimada y mantiene un contexto independiente por participante. Muestra el último emisor detectado. Otras frecuencias, voces, cortes de audio y ritmos irregulares pueden provocar errores.
- **Práctica** funciona sin conexión. El árbol ilumina el recorrido de cada letra. Empieza a 6 WPM y prueba un punto seguido de una raya para formar A. Las pausas separan letras y palabras automáticamente.

El modo Morse no abre el micrófono. Durante una emisión, el botón de Acción permite detenerla. El audio se codifica en Opus y los demás clientes Mumble pueden oírlo sin instalar Mumblie. No se conserva un historial en disco.

## Conexión y privacidad

- El nombre, el servidor y el puerto se recuerdan en el dispositivo. Las contraseñas se guardan en el llavero local por servidor, puerto y nombre de usuario. Para borrar la contraseña de esa identidad, guarda de nuevo con la contraseña vacía.
- El cliente valida TLS antes de autenticarse. Si cambia un certificado fijado o el servidor presenta uno sin confianza pública, confirma la huella SHA-256 con su administrador antes de aceptarla.
- El micrófono se abre solo al transmitir. Los paquetes se procesan en memoria. La app no guarda grabaciones.
- `Mumblie/Network` implementa un subconjunto del [protocolo de control](https://github.com/mumble-voip/mumble/blob/master/src/Mumble.proto) y del [protocolo de voz](https://github.com/mumble-voip/mumble/blob/master/src/MumbleProtocol.h). Negocia la versión 1.4 para utilizar tramas Opus clásicas con servidores posteriores. La voz viaja por el túnel TCP/TLS de Mumble. No se admiten certificados de usuario, códecs antiguos ni transporte UDP directo.
- `Mumblie/Audio` utiliza AudioQueue, AVAudioConverter y AVAudioEngine. Envía tramas mono de 20 ms a 48 kHz y 32 kbit/s. Cada interlocutor tiene un decodificador independiente.

## Compilación y pruebas

Abre `Mumblie.xcodeproj` y elige el esquema **Mumblie**. Para instalar en tu iPhone selecciona tu equipo de firma y un identificador de app propio en Xcode. El simulador funciona sin perfil de firma.

```sh
xcodebuild -project Mumblie.xcodeproj -scheme Mumblie \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO test
```

Para incluir un servidor predeterminado, puedes pasar `-xcconfig Local.xcconfig` a Xcode con los ajustes `MUMBLIE_HOST`, `MUMBLIE_PORT` y, opcionalmente, `MUMBLIE_PIN` (huella SHA-256 del certificado en hexadecimal). Estos datos quedarán visibles dentro de la app compilada. Las contraseñas se introducen únicamente desde la interfaz.

Las pruebas de integración son opcionales. Usa un simulador dedicado y un servidor Mumble en `127.0.0.1` con certificado autofirmado, sin contraseña, con un canal llamado **Taller** y un segundo cliente **Echo** en el canal inicial que decodifique y retransmita audio Opus. Define `TEST_RUNNER_MUMBLIE_INTEROP_PORT` y `TEST_RUNNER_MUMBLIE_INTEROP_PIN` antes de ejecutar el comando. La huella debe ser hexadecimal SHA-256 en mayúsculas con dos puntos entre bytes. La prueba de interfaz guarda el servidor local en el simulador.

La prueba de audio verifica la recepción de un tono de 750 Hz tras el recorrido de ida y vuelta. Las pruebas del PTT sustituyen la entrada del micrófono por un doble de prueba. En dos teléfonos, comprueba el sonido en ambos sentidos, el corte al soltar, el cambio de canal y el atajo físico con la radio en primer plano.

Para comprobar las sugerencias en un simulador, activa `TEST_RUNNER_MUMBLIE_VERIFY_PUBLIC=1` al ejecutar `RadioTests/testGuestAccessToPublicServersWhenRequested`. Esta prueba contacta con cada operador una vez, usa un alias aleatorio y verifica una entrada sin transmitir audio. Las pruebas ordinarias omiten las conexiones públicas.

## Support

[Get help with Mumblie](https://github.com/TheBeachLab/Mumblie/issues/new) · [Privacy policy in all seven languages](PRIVACY.md)

Mumblie is an independent Mumble client for iPhone. Bring a server address, port and a unique display name. No Mumblie account is required. Ask the server operator about access, passwords or certificate changes. Keep the app open, join the same channel as your group, then hold PTT to talk. Grant microphone permission on the first attempt and press again. If you cannot transmit, check the channel permissions and the microphone setting for Mumblie in iOS.

[Report a problem](https://github.com/TheBeachLab/Mumblie/issues/new) with your iOS and Mumblie versions, steps to reproduce it and what you expected. Issues are public. Omit server addresses, names of other users, passwords and other private information.

- **Español** — [Pide ayuda](https://github.com/TheBeachLab/Mumblie/issues/new) sin incluir datos privados. Indica las versiones de iOS y Mumblie.
- **Deutsch** — [Hilfe anfordern](https://github.com/TheBeachLab/Mumblie/issues/new). Gib die iOS- und Mumblie-Version an und lass private Daten weg.
- **Français** — [Obtenir de l’aide](https://github.com/TheBeachLab/Mumblie/issues/new). Indiquez les versions d’iOS et de Mumblie sans données privées.
- **Italiano** — [Chiedi assistenza](https://github.com/TheBeachLab/Mumblie/issues/new). Indica le versioni di iOS e Mumblie senza dati privati.
- **日本語** — [サポートに問い合わせる](https://github.com/TheBeachLab/Mumblie/issues/new)。個人情報を除き、iOSとMumblieのバージョンをお知らせください。
- **한국어** — [지원 요청](https://github.com/TheBeachLab/Mumblie/issues/new) 시 개인 정보 없이 iOS 및 Mumblie 버전을 알려 주세요.
