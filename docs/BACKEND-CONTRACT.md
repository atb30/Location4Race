# Contrato Location4Race · Track4Race · Traccar

## Identidad

`Location4Race` crea un ID aleatorio de 128 bits y lo muestra como `L4R-` seguido de 32 caracteres hexadecimales en mayúsculas.

El servidor acepta exclusivamente el patrón:

```text
^L4R-[0-9A-F]{32}$
```

No se usa el IMEI físico: iOS y Android no ofrecen un IMEI legible de forma fiable a una aplicación normal. El valor se almacena en el Llavero de iOS y normalmente sobrevive a reinstalaciones.

## Alta administrativa

1. Un administrador copia el ID que muestra el corredor.
2. En Track4Race crea un dispositivo de tipo `location4race` con ese ID y estado `pendiente`.
3. Al autorizarlo, Track4Race crea o enlaza en Traccar un dispositivo cuyo `uniqueId` es exactamente el ID `L4R-…`.
4. El administrador asigna el dispositivo autorizado a un corredor y a un equipo.
5. Sólo los dispositivos `autorizado` y con corredor activo se incluyen en el mapa y listados de Track4Race.

Desautorizar o desactivar un dispositivo lo oculta en Track4Race. Para bloquear el envío también se elimina o desactiva el dispositivo en Traccar.

## Traccar

La app utiliza el protocolo HTTP OsmAnd. Envía `id`, `lat`, `lon`, `timestamp` (milisegundos Unix), `altitude`, `accuracy`, `speed` (nudos) y `bearing` (grados) cuando iOS los conoce; el ID se compara con el `uniqueId` registrado. En marcha se envía cada 2 s; las posiciones sin cobertura se reenvían después, la más reciente primero, por lo que pueden llegar a Traccar fuera de orden.

Para no perder ese ritmo, Traccar no debe filtrar por tiempo o distancia (`filter.enable` desactivado, o sin `filter.minPeriod`/`filter.distance` mayores de 1–2 s / pocos metros). El puerto habitual de ese protocolo es 5055, mientras que 8082 sirve el panel de administración.

La configuración de Traccar debe incluir o conservar este comportamiento:

```xml
<entry key='database.registerUnknown'>false</entry>
```

Con ello, un ID no dado de alta no crea un dispositivo automáticamente ni genera posiciones visibles. Los intentos con IDs desconocidos quedan registrados como advertencias de Traccar.

## Estado aplicado en el VPS de Traccar

El 11 de septiembre de 2026 se verificó en el VPS de Traccar que el servicio está activo en `/opt/traccar`, con OsmAnd en 5055 y el panel en 8082. Se añadió de forma explícita `database.registerUnknown=false` a `/opt/traccar/conf/traccar.xml`, se creó una copia previa de ese archivo en el mismo directorio y se reinició el servicio correctamente. Una petición de prueba con un ID `L4R-…` inexistente recibe HTTP 400 en el puerto 5055.

Para iOS y TestFlight no se debe exponer el HTTP plano de 5055 a Internet. El VPS debe publicar un nombre HTTPS específico, por ejemplo `https://tracking.track4race.com/`, y reenviar internamente las peticiones al puerto local 5055 de Traccar, preservando los parámetros de consulta.

## Datos que consume Track4Race

Cuando el iPhone detecta movimiento, Location4Race añade al informe GPS las lecturas Bluetooth disponibles como atributos numéricos de posición en Traccar: `heartRate` (lpm), `cadence` (rpm) y `power` (W). Cada valor es la **media de las lecturas recibidas desde el informe anterior** (unos 2 s en marcha); si en ese intervalo no llegó ninguna, se envía la última lectura reciente. Los campos sin una lectura reciente se omiten. Parado no se envían. Una integración que muestre estas métricas debe leerlas de `position.attributes`.

### Actividades (histórico por corredora)

Track4Race construye el histórico a partir de las posiciones que ya guarda Traccar; Location4Race no sube archivos aparte.

- **`session`** (atributo numérico): instante de inicio del seguimiento en segundos Unix. Todas las posiciones de una misma salida llevan el mismo valor, también tras cerrar y reabrir la app. Una actividad = dispositivo + `session`; empieza en la primera posición y termina en la última.
- **Orden de llegada:** sin cobertura, la app guarda hasta unas 4 horas de posiciones (también en disco) y al recuperar señal envía primero la más reciente y luego las atrasadas. Pueden llegar minutos u horas tarde y desordenadas: ordenar siempre por `fixTime` y recalcular la actividad cuando entren posiciones antiguas.
- **Duplicados:** si la app se cierra durante el envío, al reabrirla puede repetir algunas posiciones. Considerar duplicadas las de mismo dispositivo y mismo `fixTime`.
- **Al detener**, lo pendiente se sigue enviando; una actividad puede seguir recibiendo posiciones después de su última posición en directo.
- **Cálculos recomendados** (sobre la serie remuestreada a 1 s, rellenando hacia delante cada valor como máximo 5 s): distancia, tiempo en movimiento, desnivel, potencia media, normalizada (media móvil de 30 s, cuarta potencia), IF y TSS con el FTP de la corredora, kJ, pulso medio y máximo, cadencia media (sin ceros), y la mejor potencia media para cada duración de 1 s a 60 min.

La sincronización con Traccar debe unir:

```text
Traccar.device.uniqueId
        =
Track4Race.device.location4raceId
        =
Location4Race ID mostrado al corredor
```

La aplicación móvil no crea corredores, equipos ni dispositivos por sí misma y no guarda credenciales administrativas.

## Sensores gestionados desde Track4Race

La app envía cada 12 s (cada 3 s mientras busca o tiene una orden en curso, y también con cada posición en segundo plano) un `POST https://track4race.com/api/l4r/sensors` con JSON:

```json
{ "device": "L4R-…", "ack": ["id de orden hecha"], "bluetooth": "poweredOn", "scanning": false, "tracking": true,
  "appVersion": "1.2", "discovered": [{ "id": "UUID", "name": "HRM-Dual", "kinds": ["heart"], "rssi": -62 }],
  "paired": [{ "id": "UUID", "name": "Assioma", "kinds": ["power", "cadence"], "connected": true }],
  "telemetry": { "heartRate": 150, "cadence": 90, "power": 240 } }
```

Track4Race solo acepta IDs dados de alta (404 en otro caso) y responde `{ "commands": [{ "id", "action", "sensorIds" }] }` con las órdenes pendientes del administrador: `scan` (búsqueda de 25 s), `stopScan`, `pair`, `pairBest` (el de mejor señal de cada tipo), `forget` y `forgetAll`. La app confirma cada orden en el siguiente informe con `ack`. Las órdenes no confirmadas caducan a los 15 minutos.

iOS solo deja ejecutarlas con la app abierta o en segundo plano (siguiendo la posición) y con el permiso de Bluetooth aceptado.
