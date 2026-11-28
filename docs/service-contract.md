# Contrato del servicio y el Kindle

Esta nota fija el comportamiento entre el servicio local de la Raspberry Pi y
el lanzador de reposo del Kindle. El calendario no consulta internet ni usa un
servicio externo.

## Servicio en la Raspberry Pi

* La web permite editar una lista ordenada de elementos y un único interruptor
  para mostrar calendario/lista o dejar el salvapantallas normal del Kindle.
* SQLite guarda el interruptor y los elementos en almacenamiento persistente de
  Docker Compose.
* La Raspberry Pi produce la imagen. Así el Kindle sólo descarga y presenta un
  PNG; no necesita renderizar texto, manejar fuentes ni conocer la fecha.
* El reloj de la imagen usa `America/Argentina/Buenos_Aires`.

## API del salvapantallas

`GET http://<raspberry-pi>:8080/api/screensaver.png`

| Respuesta | Comportamiento del Kindle |
| --- | --- |
| `200 image/png` | Validar y mostrar la imagen recibida durante ese reposo. |
| `204 No Content` | Mantener el salvapantallas normal del Kindle. |
| Error HTTP, timeout, desconexión o PNG inválido | Mantener el salvapantallas normal del Kindle. |

La composición es apaisada, de 1696×1272: fecha y calendario a la izquierda;
lista sin título a la derecha, con una estrella sólida de cuatro puntas por
elemento. Para el Kindle, el endpoint entrega PNG de 1272×1696 con esa
composición girada 270° en sentido horario, en la orientación nativa ya
establecida para que el botón de encendido quede a la izquierda. Si la lista está
vacía, el `200 image/png` contiene el calendario a pantalla completa con el
diseño original: fecha grande a un lado y grilla mensual al otro. Sólo el
interruptor apagado produce `204`.

## Ciclo y fallback

El cliente experimental del Kindle se inicia y se detiene explícitamente con
KPM. Mientras está iniciado, espera eventos de reposo/despertar de LIPC y
consulta el endpoint una vez por ciclo con un timeout acotado. No hace polling,
no programa alarmas RTC, no se despierta para sincronizar y no conserva una
copia alternativa de la lista. No se inicia al arrancar el Kindle. Sólo después
de recibir y validar un PNG puede pausar temporalmente el renderizador de reposo
normal. En todos los demás casos deja actuar al salvapantallas del sistema.
La suspensión profunda y el consumo con el listener esperando aún deben
validarse en el PW6 antes de usarlo normalmente.

El interruptor web es la fuente única de configuración. Si se apaga mientras el
Kindle ya muestra una imagen, el cambio se aplica en la siguiente consulta del
Kindle, al volver a entrar en reposo. No se promete una notificación inmediata
al Kindle dormido, porque eso requeriría sondeo o despertar de red.
