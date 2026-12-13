# Location4Race

Cliente iPhone sencillo para enviar ubicación a Traccar y mostrarla en Track4Race.

Requiere iOS 15.0 o posterior.

## Flujo de activación

1. Al abrir la app se muestra un identificador `L4R-…` propio del iPhone.
2. Desde Track4Race, el administrador registra el identificador, lo autoriza y lo asocia a un corredor y a un equipo. Track4Race lo da de alta en Traccar automáticamente.
4. El corredor inicia el seguimiento desde la app. Las posiciones llegan primero a Traccar y Track4Race las usa para el mapa y los listados.

La app no contiene contraseñas administrativas de Traccar ni de Track4Race.

## Identificador persistente

El identificador se guarda en el Llavero del iPhone y normalmente se conserva al eliminar y reinstalar la aplicación. Las compilaciones de desarrollo y TestFlight usan el mismo identificador de app y, por tanto, el mismo espacio del Llavero cuando están firmadas por el mismo equipo de Apple. En una instalación realmente nueva se usa como base el identificador de proveedor (IDFV) que ofrece iOS; el IMEI no está disponible para aplicaciones de terceros.

Apple puede cambiar el IDFV si se eliminan del teléfono todas las apps del mismo proveedor, y puede eliminar el Llavero después de un borrado completo, determinadas restauraciones o cambios de firma/equipo. En esos casos excepcionales se generará otro ID y el administrador tendrá que autorizarlo de nuevo.

## Seguimiento en segundo plano

Con el permiso de ubicación configurado como «Siempre», el seguimiento continúa con la pantalla bloqueada y mientras la app está en segundo plano. Como en cualquier app de ubicación de iOS, si el usuario fuerza el cierre deslizando la app fuera del selector, Apple impide que siga enviando posiciones hasta que se abra de nuevo.

Mientras el seguimiento está activo, la app envía una posición cada 2 segundos en marcha y cada 10 segundos en parada, con velocidad (`speed`, nudos) y rumbo (`bearing`, grados) para que Track4Race pueda mover el icono con fluidez. Si se pierde la cobertura, las posiciones se guardan en cola (unos 30 minutos) y al recuperarla se envía primero la más reciente y después el resto para completar el histórico. Los envíos dependen de que iOS entregue una posición reciente.

En **Sensores Bluetooth** puedes vincular pulsómetros, potenciómetros y sensores de cadencia Bluetooth LE con los perfiles estándar Heart Rate, Cycling Power y Cycling Speed and Cadence. Durante el seguimiento en marcha se envían las lecturas recientes junto con el GPS. Los sensores que solo emiten ANT+ requieren otro receptor.

## Servidor de producción

La app informa a `https://tracking.track4race.com/`, el punto HTTPS público de Track4Race para Traccar. El servidor rechaza identificadores no autorizados; no uses el puerto `8082`, que es solo el panel web de Traccar.

El detalle de integración y autorización está en [docs/BACKEND-CONTRACT.md](docs/BACKEND-CONTRACT.md).

## Compilación y TestFlight

En Mac:

```sh
brew install xcodegen
xcodegen generate
swift test
```

GitHub Actions ejecuta validación en cada cambio. El workflow de TestFlight se ejecuta manualmente o al publicar un tag `location4race-v*`.

Para publicar, configura el entorno protegido `appstore` con estas variables y secretos:

| Tipo | Nombre |
| --- | --- |
| Variable | `APPLE_TEAM_ID` |
| Variable | `APPSTORE_ISSUER_ID` |
| Variable | `APPSTORE_API_KEY_ID` |
| Secreto | `APPSTORE_API_PRIVATE_KEY` |
| Secreto | `APPSTORE_CERTIFICATES_FILE_BASE64` |
| Secreto | `APPSTORE_CERTIFICATES_PASSWORD` |

Nunca añadas esos datos al repositorio.

Antes de ejecutar el workflow debe existir en Apple Developer el identificador `com.track4race.location4race` y un perfil App Store llamado exactamente `AppStore com.track4race.location4race`.

El workflow `Configure Location4Race in Apple` crea o reutiliza ambos recursos. La ficha de la aplicación en App Store Connect debe crearse una sola vez con el nombre `Location4Race`, el identificador `com.track4race.location4race` y el SKU `location4race-ios`.
