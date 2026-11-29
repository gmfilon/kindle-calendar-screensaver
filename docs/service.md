# Servicio web para la lista del Kindle

La Raspberry Pi aloja una página para editar los elementos y el único
interruptor que decide si el Kindle usa el calendario con la lista. El proceso
web, el renderer y SQLite corren en un solo contenedor gestionado con Docker
Compose. La base vive en el volumen persistente `calendar-data`; reconstruir o
actualizar el contenedor no borra la lista.

## Preparación en la Raspberry Pi

En esta Raspberry, el checkout desplegado vive en
`/home/hagakure/Projects/Kindle Calendar Screensaver`. El nombre del proyecto
Compose está fijado como `kindle-calendar-screensaver` para que la ruta de la
carpeta no cambie el nombre del contenedor ni el volumen persistente.

1. Instalar Docker Engine y el complemento Docker Compose.
2. Reservar una dirección fija para la Raspberry Pi en el router.
3. Crear `.env` junto a `docker-compose.yml` a partir del ejemplo y editarlo
   con la dirección LAN reservada:

   ```text
   PI_BIND_ADDRESS=192.168.1.9
   ```

   Se puede empezar con `cp .env.example .env`. Cambiar el ejemplo por la
   dirección real. `.env` está ignorado por Git. Sin este archivo, Compose
   enlaza el puerto sólo a `127.0.0.1`, accesible desde la propia Raspberry Pi.
4. Desde la carpeta del proyecto, construir e iniciar:

   ```sh
   docker compose up -d --build
   docker compose ps
   ```

Abrir `http://192.168.1.9:8080` desde un teléfono o computadora conectados a
la misma red Wi-Fi. Sustituir la dirección de ejemplo por la de la Pi.

El servicio no necesita acceso a internet en tiempo de ejecución. La primera
construcción descarga la imagen base y las dependencias de Python. El puerto
publicado se enlaza a la dirección LAN configurada. No crear reglas de
reenvío de puertos hacia internet. No tiene usuario ni contraseña: cualquier
dispositivo de la red que lo alcance puede ver y modificar la lista, así que
usarlo sólo en una Wi-Fi de confianza.

## Uso y comportamiento del Kindle

La web guarda un interruptor `enabled` y hasta diez elementos de texto, en el
orden mostrado. Cada elemento admite hasta 64 caracteres y se marca con la
misma estrella de cuatro puntas; la lista no tiene estados de completado.

El Kindle solicita `GET /api/screensaver.png` una vez al preparar el reposo:

* `204 No Content`: interruptor apagado; debe quedar activo el salvapantallas
  original de Amazon.
* `200 image/png`: interruptor encendido; imagen de calendario y lista, o sólo
  el calendario si la lista está vacía.
* Error, timeout o respuesta inválida: el cliente del Kindle debe dejar el
  salvapantallas original. No se usa una copia antigua de la lista.

La fecha y el calendario usan `America/Argentina/Buenos_Aires`. El diseño se
compone en 1696×1272 apaisado y se rota 270° en sentido horario antes de
codificar la imagen de 1272×1696 píxeles nativos del PW6, con el botón de
encendido a la izquierda al sostenerlo apaisado. El archivo se genera en cada
solicitud, no se guarda en caché.

El Kindle no mantiene una conexión ni consulta el servicio periódicamente. Un
cambio del interruptor se aplicará en la siguiente consulta del Kindle; si ya
está dormido mostrando el calendario, no cambiará la imagen hasta el siguiente
ciclo de reposo. Si la Raspberry Pi o la Wi-Fi no responden cuando el Kindle
consulta, debe aparecer el salvapantallas original.

## Copia de seguridad y actualización

Exportar la configuración desde una computadora conectada a la red:

```sh
curl http://192.168.1.9:8080/api/config > calendar-backup.json
```

El archivo puede contener información personal; guardarlo fuera del repositorio.
Para restaurarlo o cargarlo en otra instancia:

```sh
curl -X PUT -H 'Content-Type: application/json' \
  --data-binary @calendar-backup.json \
  http://192.168.1.9:8080/api/config
```

Para desplegar cambios de código:

```sh
docker compose up -d --build
```

`docker compose down` conserva el volumen. **No usar `docker compose down -v`**
si se quiere conservar la base de datos.
